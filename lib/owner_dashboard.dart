import 'dart:async';

import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'app_localizations.dart';
import 'customer_directory.dart';
import 'plate_reader.dart';
import 'owner_excel.dart';
import 'subscription_payments.dart';
import 'pwa_install.dart';
import 'dashboard_common.dart';
import 'panel_motion.dart';
import 'workflow_widgets.dart';
import 'owner_offline_queue.dart';
import 'package:http/http.dart' show ClientException;
import 'package:shared_preferences/shared_preferences.dart';
import 'stage_outbox.dart';
import 'ready_consent.dart';
import 'owner_offline_localizations.dart';

const _initialRequestTimeout = Duration(seconds: 20);
const _locationRequestTimeout = Duration(seconds: 15);

Future<Position> _captureWashPosition(AppLocalizations l10n) async {
  if (!await Geolocator.isLocationServiceEnabled().timeout(
    _locationRequestTimeout,
  )) {
    throw StateError(l10n.text('location_services_disabled'));
  }

  var permission = await Geolocator.checkPermission().timeout(
    _locationRequestTimeout,
  );
  if (permission == LocationPermission.denied) {
    permission = await Geolocator.requestPermission().timeout(
      _locationRequestTimeout,
    );
  }
  if (permission == LocationPermission.denied ||
      permission == LocationPermission.deniedForever) {
    throw StateError(l10n.text('location_access_denied'));
  }
  return Geolocator.getCurrentPosition().timeout(_locationRequestTimeout);
}

/// Whether a ticket that changed since the last refresh should alert the owner.
bool isNewOwnerTicketEvent(
  Map<String, dynamic>? old,
  Map<String, dynamic> ticket,
) {
  final newBooking = old == null && ticket['status'] == 'booked';
  final newInquiry =
      ticket['inquiry_unread'] == true && old?['inquiry_unread'] != true;
  final newReview =
      ticket['review_unread'] == true && old?['review_unread'] != true;
  return newBooking || newInquiry || newReview;
}

/// Page IDs keep permissions independent from the displayed navigation order.
List<int> ownerNavigationTabs({required bool isStaff, required bool allowCash}) =>
    [0, 1, if (!isStaff) 3, if (allowCash) 2];

class OwnerDashboard extends StatefulWidget {
  const OwnerDashboard({
    super.key,
    required this.client,
    required this.user,
    this.isStaff = false,
    this.staffWashId,
  });

  final SupabaseClient client;
  final User user;
  final bool isStaff;
  final String? staffWashId;

  @override
  State<OwnerDashboard> createState() => _OwnerDashboardState();
}

class _OwnerDashboardState extends State<OwnerDashboard> {
  late Future<Map<String, dynamic>?> _washFuture;
  Timer? _clock;
  Timer? _queueClock;
  OwnerOfflineQueue? _offlineQueue;
  StageOutbox? _stages;
  String? _draftWash;
  String get _draftScope => 'otowashio.draft.wash.1.${widget.user.id}';
  String? _queueWashId;
  List<Map<String, dynamic>>? _lastLiveTickets;
  bool _ticketStreamFailed = false;
  int _tab = 0;
  bool _directoryOpened = false;
  List<Map<String, dynamic>>? _previousTickets;
  bool _hasPendingBookingAlert = false;
  final Set<String> _transitioning = {};
  bool _openingAdd = false;
  bool _pollingSubscription = false;
  String? _ticketsStreamWashId;
  Stream<List<Map<String, dynamic>>>? _ticketsStream;

  @override
  void initState() {
    super.initState();
    _washFuture = _loadWash();
    _clock = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) {
        setState(() {});
        unawaited(_pollSubscription());
      }
    });
    _queueClock = Timer.periodic(const Duration(seconds: 12), (_) {
      final queue = _offlineQueue;
      if (_draftWash != null) unawaited(_pollSubscription());
      unawaited(_stages?.sync());
      if (queue != null) {
        if (_ticketStreamFailed && _queueWashId != null) {
          _retryTickets(_queueWashId!);
        }
      }
    });
  }

  @override
  void didUpdateWidget(covariant OwnerDashboard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.user.id != widget.user.id ||
        oldWidget.client != widget.client ||
        oldWidget.isStaff != widget.isStaff ||
        oldWidget.staffWashId != widget.staffWashId) {
      _disposeQueue();
      _lastLiveTickets = null;
      _ticketStreamFailed = false;
      _ticketsStream = null;
      _ticketsStreamWashId = null;
      _previousTickets = null;
      _tab = 0;
      _directoryOpened = false;
      _washFuture = _loadWash();
    }
  }

  void _disposeQueue() {
    _stages?.dispose();
    _stages=null;
    _draftWash=null;
    _offlineQueue?.dispose();
    _offlineQueue = null;
    _queueWashId = null;
  }

  void _queueUpdated() {
    if (mounted) setState(() {});
  }

  void _enableQueue(Map<String, dynamic> wash) {
    final ownerId = widget.user.id;
    final washId = wash['id']?.toString();
    // The private RPC must have freshly verified this account's ownership.
    // No worker/customer dashboard and no metadata-only offline authorization.
    if (widget.isStaff || washId == null || wash['owner_id'] != ownerId ||
        widget.client.auth.currentUser?.id != ownerId) {
      _disposeQueue();
      return;
    }
    if (_offlineQueue != null && _queueWashId == washId) return;
    _disposeQueue();
    _queueWashId = washId;
    final client = widget.client;
    final queue = OwnerOfflineQueue(
      store: PreferencesOwnerQueueStore(ownerId: ownerId, washId: washId),
      remote: SupabaseOwnerQueueRemote(client: client, ownerId: ownerId, washId: washId),
      isCurrent: () => mounted && !widget.isStaff &&
          widget.user.id == ownerId && widget.client == client &&
          client.auth.currentUser?.id == ownerId && _queueWashId == washId,
      onSynced: () {
        if (mounted && _queueWashId == washId) {
          _retryTickets(washId);
        }
      },
    );
    _offlineQueue = queue;
    _stages=StageOutbox(ownerId,washId,queue.isCurrent,(ticket,target) async {
      return await client.rpc('sync_owner_stage',params:{
        'p_wash':washId,'p_ticket':ticket,'p_target':target,
      }).retry(enabled:false).timeout(const Duration(seconds:8)) as String;
    },(){ if(queue.isCurrent()) _retryTickets(washId); });
    _stages!.addListener(_queueUpdated);
    unawaited(_stages!.sync());
    unawaited(_rememberDraftScope(_draftScope,washId));
    queue.addListener(_queueUpdated);
    queue.startAutoSync();
  }

  @override
  void dispose() {
    _clock?.cancel();
    _queueClock?.cancel();
    _disposeQueue();
    super.dispose();
  }

  Future<Map<String, dynamic>?> _loadWash() async {
    final requestedUserId = widget.user.id;
    final requestedClient = widget.client;
    final requestedStaff = widget.isStaff;
    final washId = widget.isStaff ? widget.staffWashId : null;
    if (widget.isStaff && (washId == null || washId.isEmpty)) return null;
    dynamic result;
    try {
      result=await requestedClient.rpc('get_owner_wash_dashboard',params:{'p_wash_id':washId})
          .retry(enabled:false).timeout(_initialRequestTimeout);
    } catch (error) {
      // Only a connection failure can enable the write-only local draft screen.
      if (!requestedStaff && (error is ClientException || error is TimeoutException) &&
          mounted && requestedUserId==widget.user.id && requestedClient==widget.client &&
          requestedClient.auth.currentUser?.id==requestedUserId &&
          requestedClient.auth.currentSession?.isExpired==false && _offlineQueue==null) {
        try {
          final saved=await SharedPreferencesAsync().getString(_draftScope);
          if(mounted && requestedUserId==widget.user.id && requestedClient==widget.client &&
             saved!=null && saved.isNotEmpty) { _draftWash=saved; }
        } catch (_) { /* The ordinary retry page is still usable. */ }
      }
      rethrow;
    }
    final wash = ownerWashDashboardRow(result);
    if (!mounted || requestedUserId != widget.user.id ||
        requestedClient != widget.client || requestedStaff != widget.isStaff ||
        (requestedStaff && washId != widget.staffWashId)) {
      return null;
    }
    _draftWash=null;
    if (!widget.isStaff && (wash==null || !const ['active','trial'].contains(wash['subscription_status']))) {
      unawaited(_rememberDraftScope(_draftScope,null));
    }
    if (wash == null) {
      _disposeQueue();
      return null;
    }
    final trialEndsAt = subscriptionTrialEndsAt(wash['trial_ends_at']);
    if (wash['subscription_status'] == 'trial' && trialEndsAt == null) {
      _disposeQueue();
      return {...wash, 'subscription_status': 'trial_expiry_invalid'};
    }
    if (!widget.isStaff && wash['subscription_status'] == 'trial') {
      if (trialEndsAt != null && !trialEndsAt.isAfter(DateTime.now())) {
        // Expiry is already enforced by the server. Leave availability unchanged
        // so an expired, non-archived wash can request subscription activation.
        _disposeQueue();
        return {...wash, 'subscription_status': 'expired'};
      }
    }
    if (const ['active', 'trial'].contains(wash['subscription_status'])) {
      _enableQueue(wash);
    } else {
      _disposeQueue();
    }
    return wash;
  }

  Future<void> _rememberDraftScope(String key,String? id) async {
    try {
      final prefs=SharedPreferencesAsync();
      if(id==null){await prefs.remove(key);}else{await prefs.setString(key,id);}
    } catch (_) { /* No offline shortcut if storage is unavailable. */ }
  }

  Future<void> _newLocalDraft(String wash) async {
    final client=widget.client;
    final owner=widget.user.id;
    bool current()=>mounted && !widget.isStaff && widget.client==client && owner==widget.user.id &&
        client.auth.currentUser?.id==owner;
    if(!current()||client.auth.currentSession?.isExpired!=false)return;
    final drafts=OwnerOfflineQueue(store:PreferencesOwnerQueueStore(ownerId:owner,washId:wash),
      remote:SupabaseOwnerQueueRemote(client:client,ownerId:owner,washId:wash),isCurrent:current);
    try {
      await Navigator.of(context).push<void>(MaterialPageRoute(builder:(_)=>AddVehicleSheet(
        client:client,wash:{'id':wash},offlineQueue:drafts,canEditPrice:true,onCreated:(){})));
    } finally {drafts.dispose();}
  }

  Future<void> _refreshWash() async {
    setState(() { _washFuture = _loadWash(); });
  }

  Future<void> _pollSubscription() async {
    if (_pollingSubscription || !mounted) return;
    _pollingSubscription = true;
    final previous = _washFuture;
    try {
      final fresh = await _loadWash();
      if (mounted && identical(previous, _washFuture)) {
        setState(() { _washFuture = Future.value(fresh); });
      }
    } catch (_) {
      // Preserve current dashboard during a temporary network failure.
    } finally {
      _pollingSubscription = false;
    }
  }

  Future<void> _openSubscription(Map<String, dynamic> wash) async {
    if (widget.isStaff) return;
    await Navigator.of(context).push<void>(MaterialPageRoute(
      builder: (_) => OwnerSubscriptionPage(client:widget.client, washId:wash['id'].toString()),
    ));
    if (mounted) await _refreshWash();
  }

  Widget? _subscriptionSettings(Map<String, dynamic> wash) =>
      !widget.isStaff
          ? Column(mainAxisSize: MainAxisSize.min, children: [
              SubscriptionStatusTile(client:widget.client, washId:wash['id'].toString(), onOpen:()=>_openSubscription(wash)),
              ListTile(
                leading: const Icon(Icons.link),
                title: Text(context.l10n.text('copy_booking')),
                onTap: () async {
                  final link = washBookingLink(Uri.base, wash['id'].toString());
                  try {
                    await Clipboard.setData(ClipboardData(text: link.toString()));
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text(link.toString())));
                    }
                  } catch (_) {
                    if (mounted) {
                      await showDialog<void>(context:context,builder:(c)=>AlertDialog(
                      title:Text(c.l10n.text('copy_booking')),content:SelectableText(link.toString()),
                      actions:[TextButton(onPressed:()=>Navigator.pop(c),child:Text(c.l10n.text('cancel')))]));
                    }
                  }
                },
              ),
            ])
          : null;

  Stream<List<Map<String, dynamic>>> _createTicketsStream(String washId) =>
      widget.client
          .from('wash_tickets')
          .stream(primaryKey: ['id'])
          .eq('wash_id', washId)
          // The stream only signals that something changed. The rows come
          // from a filtered query, so old records cannot push out active cars.
          .limit(1)
          .asyncMap((_) => _loadLiveTickets(washId));

  Future<List<Map<String, dynamic>>> _loadLiveTickets(String washId) =>
      fetchAllPages((start, end) async {
        final rows = await widget.client
            .from('wash_tickets')
            .select()
            .eq('wash_id', washId)
            .or(
              'status.in.(booked,waiting,washing,ready),'
              'status.in.(picking_up,at_wash,returning),'
              'inquiry_unread.eq.true,review_unread.eq.true',
            )
            .order('created_at', ascending: true)
            .order('id')
            .range(start, end)
            .timeout(_initialRequestTimeout);
        return rows.cast<Map<String, dynamic>>();
      });

  Stream<List<Map<String, dynamic>>> _ticketsStreamFor(String washId) {
    if (_ticketsStreamWashId != washId) {
      _ticketsStreamWashId = washId;
      _ticketsStream = _createTicketsStream(washId);
      _previousTickets = null;
      _lastLiveTickets = null;
    }
    return _ticketsStream!;
  }

  void _retryTickets(String washId) {
    setState(() {
      _ticketsStream = _createTicketsStream(washId);
      _ticketsStreamWashId = washId;
      _previousTickets = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Map<String, dynamic>?>(
      key: ValueKey('${widget.user.id}:${widget.isStaff}:${widget.staffWashId}'),
      future: _washFuture,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          if(_draftWash case final String draft) {
            return Scaffold(appBar:AppBar(title:const Text('OtoWashio')),
              body:SafeArea(child:ListView(padding:const EdgeInsets.all(24),children:[
                Text(context.l10n.offlineText('offline_drafts')),
                FilledButton(onPressed:()=>_newLocalDraft(draft),child:Text(context.l10n.text('add_vehicle'))),
                TextButton(onPressed:_refreshWash,child:Text(context.l10n.text('retry'))),
              ])));
          }
          return _OwnerError(
            error: snapshot.error!,
            onRetry: _refreshWash,
            client: widget.client,
          );
        }
        if (snapshot.connectionState != ConnectionState.done &&
            !snapshot.hasData) {
          return Scaffold(
            appBar: AppBar(
              title: const Text('OtoWashio'),
              actions: [
                AccountSettingsAction(client: widget.client),
              ],
            ),
            body: WashDoodleBackground(
              child: const Center(child: CircularProgressIndicator()),
            ),
          );
        }
        final wash = snapshot.data;
        if (wash == null) {
          return _WashSetupForm(
            client: widget.client,
            ownerId: widget.user.id,
            isStaff: widget.isStaff,
            onCreated: _refreshWash,
          );
        }
        return _buildDashboard(wash);
      },
    );
  }

  Future<void> _showDashboardSettings(Map<String, dynamic> wash) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (sheetContext) => FractionallySizedBox(
        heightFactor: .78,
        child: AccountSettingsPanel(
          client: widget.client,
          onBusinessSettings: widget.isStaff ? null : () => _openSettings(wash),
          businessExtra: widget.isStaff ? null : _subscriptionSettings(wash),
          onSignOut: () async {
            Navigator.of(sheetContext).pop();
            await widget.client.auth.signOut();
          },
        ),
      ),
    );
  }

  Widget _buildDashboard(Map<String, dynamic> wash) {
    final trialEndsAt = subscriptionTrialEndsAt(wash['trial_ends_at']);
    final allowCash = !widget.isStaff || (wash['staff_perms'] is Map && wash['staff_perms']['can_view_cash']==true);
    // Stable page IDs keep the cash and directory permissions independent of
    // the visible destination order. Workers never gain access to the directory.
    final tabs = ownerNavigationTabs(isStaff: widget.isStaff, allowCash: allowCash);
    final activeTab = tabs.contains(_tab) ? _tab : tabs.first;
    final trialDaysLeft = subscriptionDaysRemaining(wash['trial_ends_at']);
    final trialExpired =
        wash['subscription_status'] == 'trial' &&
        trialEndsAt != null &&
        !trialEndsAt.isAfter(DateTime.now());
    final trialExpiryInvalid =
        wash['subscription_status'] == 'trial_expiry_invalid';
    if (wash['subscription_status'] == 'archived' || wash['subscription_status'] == 'expired' ||
        trialExpired ||
        trialExpiryInvalid) {
      return Scaffold(
        appBar: AppBar(
          title: Text(wash['name']?.toString() ?? context.l10n.text('wash')),
          actions: [
            AccountSettingsAction(client: widget.client),
          ],
        ),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text(context.l10n.text(wash['subscription_status']=='archived'?'wash_archived':trialExpiryInvalid ? 'trial_expiry_missing' : 'subscription_frozen'), textAlign: TextAlign.center),
              if (!widget.isStaff && wash['subscription_status']!='archived') ...[
                const SizedBox(height:16),
                FilledButton(onPressed:()=>_openSubscription(wash),child:Text(context.l10n.text('sub_activate'))),
              ],
            ])),
          ),
        ),
      );
    }
    final washId = wash['id'].toString();
    return StreamBuilder<List<Map<String, dynamic>>>(
      key: ValueKey(washId),
      stream: _ticketsStreamFor(washId),
      builder: (context, snapshot) {
        final queue = _offlineQueue;
        if (snapshot.hasError) {
          _ticketStreamFailed = true;
        } else if (snapshot.hasData && snapshot.connectionState == ConnectionState.active) {
          _ticketStreamFailed = false;
          _lastLiveTickets = snapshot.data;
        }
        final liveUnavailable = _ticketStreamFailed || snapshot.hasError ||
            (queue?.connectionUnavailable == true && queue!.items.isNotEmpty);
        final source = snapshot.data ?? _lastLiveTickets ?? const <Map<String, dynamic>>[];
        final stages=_stages;
        final tickets=stages==null?source:source.map(stages.project).toList();
        if (snapshot.hasData && !_ticketStreamFailed && !snapshot.hasError) {
          _observeNotifications(source);
        }
        final unreadCount = tickets
            .where(
              (ticket) =>
                  ticket['inquiry_unread'] == true ||
                  ticket['review_unread'] == true,
            )
            .length;
        final appointmentCount = tickets
            .where(
              (ticket) =>
                  ticket['status'] == 'returning' ||
                  (ticket['is_appointment'] == true &&
                  const ['booked', 'picking_up', 'at_wash'].contains(ticket['status'])),
            )
            .length;
        final washName = wash['name']?.toString().trim() ?? '';
        final rtl = Directionality.of(context) == TextDirection.rtl;
        final typing = MediaQuery.viewInsetsOf(context).bottom > 0;
        final settingsAction = IconButton(
          key: const ValueKey('owner-header-settings'),
          tooltip: context.l10n.text('settings'),
          icon: const Icon(Icons.settings_outlined),
          onPressed: () => _showDashboardSettings(wash),
        );
        return Scaffold(
          appBar: AppBar(
            title: null,
            automaticallyImplyLeading: false,
            leading: rtl ? settingsAction : null,
            bottom: typing ? null : PreferredSize(
              preferredSize: const Size.fromHeight(54),
              child: SizedBox(
                height: 54,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Center(
                    child: WashNameBanner(
                      name: washName.isEmpty ? 'OtoWashio' : washName,
                    ),
                  ),
                ),
              ),
            ),
            actions: [
              IconButton(
                tooltip: context.l10n.text('notifications'),
                onPressed: () => _showNotifications(wash, tickets),
                icon: Badge(
                  isLabelVisible: unreadCount > 0,
                  label: Text(unreadCount.toString()),
                  child: const Icon(Icons.notifications_outlined),
                ),
              ),
              const PwaInstallAction(),
              if (!rtl) settingsAction,
            ],
          ),
          body: WashDoodleBackground(
            child: Column(
              children: [
                if (stages!=null && (stages.count>0 || stages.conflict || stages.error))
                  TextButton.icon(icon:const Icon(Icons.sync),
                    onPressed:()async{
                      if(stages.conflict){
                        final ok=await showDialog<bool>(context:context,builder:(c)=>AlertDialog(
                          content:Text(c.l10n.offlineText('stage_changed')),
                          actions:[TextButton(onPressed:()=>Navigator.pop(c,true),child:Text(c.l10n.text('refresh')))]));
                        if(ok==true)await stages.acknowledgeConflicts();
                      }
                      await stages.sync();
                      if(mounted && _queueWashId==washId)_retryTickets(washId);
                    },label:Text(context.l10n.offlineText(stages.error?'offline_storage_error':stages.conflict?'stage_changed':'stage_saved').replaceAll('{n}','${stages.count}'))),
                if (queue != null && liveUnavailable)
                  MaterialBanner(
                    content: Text(context.l10n.offlineText('offline_live_stale')),
                    actions: [
                      TextButton(onPressed: () => _retryTickets(washId),
                          child: Text(context.l10n.text('refresh'))),
                    ],
                  ),
                if (queue != null && (queue.items.isNotEmpty || queue.storageError))
                  _OfflineQueueBanner(queue: queue),
                if (!typing && wash['subscription_status'] == 'trial' &&
                    trialDaysLeft != null &&
                    trialDaysLeft >= 0 &&
                    trialDaysLeft <= 7)
                  MaterialBanner(
                    backgroundColor: dashboardWaitingBlue,
                    content: Text(
                      context.l10n
                          .text('trial_days_remaining')
                          .replaceAll(
                            '{days}',
                            '$trialDaysLeft',
                          ),
                      style: const TextStyle(color: Colors.white),
                    ),
                    actions: [
                      TextButton(
                        onPressed: widget.isStaff ? _refreshWash : () => _openSubscription(wash),
                        child: Text(
                          context.l10n.text(widget.isStaff ? 'refresh' : 'sub_activate'),
                          style: const TextStyle(color: Colors.white),
                        ),
                      ),
                    ],
                  ),
                if (_hasPendingBookingAlert)
                  MaterialBanner(
                    backgroundColor: dashboardGreen,
                    content: Text(
                      context.l10n.text('new_booking_alert'),
                      style: const TextStyle(color: Colors.white),
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => setState(
                          () => _hasPendingBookingAlert = false,
                        ),
                        child: Text(
                          context.l10n.text('close'),
                          style: const TextStyle(color: Colors.white),
                        ),
                      ),
                    ],
                  ),
                Expanded(
                  child: snapshot.hasError && queue == null
                      ? _OwnerError(
                          error: snapshot.error!,
                          onRetry: () => _retryTickets(washId),
                          client: widget.client,
                        )
                      : PanelMotion(index: tabs.indexOf(activeTab), child: IndexedStack(
                          index: activeTab,
                          children: [
                            ActiveBoard(
                              wash: wash,
                              tickets: tickets,
                              client: widget.client,
                              onAdd: () => _addTicket(wash),
                              onChangeStatus: _advance,
                            ),
                            _AppointmentsTab(
                              wash: wash,
                              tickets: tickets,
                              client: widget.client,
                              onChangeStatus: _advance,
                            ),
                            if (allowCash) CashReportsTab(client: widget.client, wash: wash, canManageCash: !widget.isStaff, visible: activeTab == 2)
                            else const SizedBox.shrink(),
                            if (!widget.isStaff && (_directoryOpened || activeTab == 3))
                              CustomerDirectory(
                                key: ValueKey('owner-directory-$washId'),
                                client: widget.client,
                                washId: washId,
                                embedded: true,
                              )
                            else const SizedBox.shrink(),
                          ],
                        )),
                ),
                if (activeTab == 0 && !typing)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 6, 12, 8),
                    child: SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        key: const ValueKey('active-add-vehicle'),
                        onPressed: () => _addTicket(wash),
                        style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                        icon: const Icon(Icons.add),
                        label: Text(context.l10n.text('add_vehicle')),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          bottomNavigationBar: typing ? null : NavigationBarTheme(
            data: NavigationBarTheme.of(context).copyWith(
              labelTextStyle: const WidgetStatePropertyAll(TextStyle(fontSize:11,fontWeight:FontWeight.w600))),
            child: NavigationBar(
            height: 84,
            selectedIndex: tabs.indexOf(activeTab),
            onDestinationSelected: (index) => setState(() {
              _tab = tabs[index];
              if (_tab == 3) _directoryOpened = true;
            }),
            destinations: [
              NavigationDestination(
                icon: Icon(Icons.view_column_outlined),
                selectedIcon: Icon(Icons.view_column),
                label: context.l10n.text('nav_cars'),
              ),
              NavigationDestination(
                icon: _PulseBadge(
                  count: appointmentCount,
                  child: const Icon(Icons.event_outlined),
                ),
                selectedIcon: _PulseBadge(
                  count: appointmentCount,
                  child: const Icon(Icons.event),
                ),
                label: context.l10n.text('appointments'),
              ),
              if (!widget.isStaff) NavigationDestination(
                icon: const Icon(Icons.people_outline),
                selectedIcon: const Icon(Icons.people),
                label: context.l10n.text('nav_customers'),
              ),
              if (allowCash) NavigationDestination(
                icon: const Icon(Icons.payments_outlined),
                selectedIcon: const Icon(Icons.payments),
                label: context.l10n.text('nav_cash'),
              ),
            ],
          )),
        );
      },
    );
  }

  void _observeNotifications(List<Map<String, dynamic>> tickets) {
    final previous = _previousTickets;
    _previousTickets = tickets
        .map((ticket) => Map<String, dynamic>.from(ticket))
        .toList();
    if (previous == null) return;
    final oldById = {for (final row in previous) row['id'].toString(): row};
    final hasNewBooking = tickets.any((ticket) {
      final isNew = oldById[ticket['id'].toString()] == null;
      return isNew && ticket['status'] == 'booked';
    });
    if (hasNewBooking) _hasPendingBookingAlert = true;
    final hasNewEvent = tickets.any(
      (ticket) => isNewOwnerTicketEvent(oldById[ticket['id'].toString()], ticket),
    );
    if (hasNewEvent) {
      unawaited(HapticFeedback.mediumImpact());
      unawaited(SystemSound.play(SystemSoundType.alert));
    }
  }

  Future<bool> _advance(
    Map<String, dynamic> ticket,
    String nextStatus, {
    String? paymentMethod,
  }) async {
    final manual=ticket['_manual_ready']==true;
    final stages=_stages;
    final local=stages!=null && !manual && paymentMethod==null &&
      ticket['wash_id']==_queueWashId &&
      ((ticket['status']=='waiting' && nextStatus=='washing') ||
       (ticket['status']=='washing' && nextStatus=='ready'));
    if (!local && (_offlineQueue != null && _ticketStreamFailed ||
        ticket['_local_stage']==true || stages?.has(ticket['id'].toString())==true)) {
      _showError(context.l10n.offlineText('offline_transition_requires_connection'));
      return false;
    }
    final id = ticket['id'].toString();
    if (!_transitioning.add(id)) return false;
    try {
      if(local){
        try{await stages.add(id,nextStatus);}catch(_){
          if(mounted)_showError(context.l10n.offlineText('offline_save_failed'));
          return false;
        }
      } else if(manual && nextStatus=='ready'){
        await widget.client.rpc('manual_ready',params:{'p_ticket':id}).retry(enabled:false).timeout(_initialRequestTimeout);
      } else if(nextStatus=='accept_visit'){
        await widget.client.rpc('accept_visit',params:{'p_ticket':ticket['id'],'p_when':ticket['scheduled_time']});
      } else if (const ['picking_up', 'at_wash', 'returning'].contains(nextStatus)) {
        await widget.client
            .from('wash_tickets')
            .update({'status': nextStatus})
            .eq('id', ticket['id'])
            .eq('wash_id', ticket['wash_id'])
            .eq('status', ticket['status'])
            .select('id')
            .single();
      } else {
        await widget.client.rpc(
          'advance_ticket_status',
          params: {
            'p_ticket_id': ticket['id'],
            'p_new_status': nextStatus,
            'p_payment_method': paymentMethod,
          },
        );
      }
      if (mounted) {
        unawaited(HapticFeedback.lightImpact());
        // The card changes stage immediately. Keep the fixed add action reachable.
        // Haptic feedback and the updated row indicate success.
      }
      return true;
    } catch (error) {
      if (mounted) _showError(error);
      return false;
    } finally {
      _transitioning.remove(id);
    }
  }

  void _showError(Object error) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(error.toString())));
  }

  Future<void> _openSettings(Map<String, dynamic> wash) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => WashSettingsSheet(
        client: widget.client,
        wash: wash,
        onSaved: _refreshWash,
        canManagePins: !widget.isStaff,
      ),
    );
  }

  Future<void> _addTicket(Map<String, dynamic> wash) async {
    if (_openingAdd) return;
    _openingAdd = true;
    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          fullscreenDialog: true,
          builder: (context) => AddVehicleSheet(
            client: widget.client,
            wash: wash,
            offlineQueue: _offlineQueue,
            canEditPrice: !widget.isStaff || (wash['staff_perms'] is Map &&
                wash['staff_perms']['can_discount'] == true),
            onCreated: () {
              if (mounted) setState(() {});
            },
          ),
        ),
      );
    } finally {
      _openingAdd = false;
    }
  }

  Future<void> _showNotifications(
    Map<String, dynamic> wash,
    List<Map<String, dynamic>> tickets,
  ) async {
    final notifications = tickets
        .where(
          (ticket) =>
              ticket['inquiry_unread'] == true ||
              ticket['review_unread'] == true,
        )
        .toList();
    if (notifications.isNotEmpty) {
      try {
        await widget.client
            .from('wash_tickets')
            .update({'inquiry_unread': false, 'review_unread': false})
            .eq('wash_id', wash['id'])
            .or('inquiry_unread.eq.true,review_unread.eq.true');
      } catch (error) {
        if (mounted) _showError(error);
        return;
      }
    }
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.l10n.text('customer_activity')),
        content: SizedBox(
          width: 480,
          child: notifications.isEmpty
              ? Text(context.l10n.text('no_unread_activity'))
              : ListView(
                  shrinkWrap: true,
                  children: notifications.map((ticket) {
                    final hasInquiry = ticket['customer_inquiry'] != null;
                    return ListTile(
                      leading: Icon(
                        hasInquiry ? Icons.chat_bubble_outline : Icons.star,
                      ),
                      title: Text(
                        '${ticket['plate_number'] ?? '—'} · '
                        '${ticket['customer_name'] ?? context.l10n.text('customer')}',
                      ),
                      subtitle: Text(
                        hasInquiry
                            ? ticket['customer_inquiry'].toString()
                            : '${ticket['rating'] ?? ''} ★  '
                                  '${ticket['review_note'] ?? ''}',
                      ),
                    );
                  }).toList(),
                ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(context.l10n.text('close')),
          ),
        ],
      ),
    );
  }
}

class WashNameBanner extends StatelessWidget {
  const WashNameBanner({super.key, required this.name});

  final String name;

  static final _arabicCharacters = RegExp(
    r'[\u0600-\u06FF\u0750-\u077F\u08A0-\u08FF]',
  );

  @override
  Widget build(BuildContext context) {
    final fontFamily = _arabicCharacters.hasMatch(name)
        ? 'ReemKufi'
        : 'PlayfairDisplay';
    final direction = Directionality.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final fontSize = _fittingFontSize(
          name,
          fontFamily,
          direction,
          MediaQuery.textScalerOf(context),
          constraints.maxWidth,
          constraints.maxHeight,
        );
        return Text(
          name,
          textAlign: TextAlign.center,
          maxLines: 2,
          style: TextStyle(
            fontFamily: fontFamily,
            fontSize: fontSize,
            fontWeight: FontWeight.w700,
            height: 1.1,
            color: Theme.of(context).colorScheme.primary,
          ),
        );
      },
    );
  }

  double _fittingFontSize(
    String text,
    String fontFamily,
    TextDirection direction,
    TextScaler scaler,
    double maxWidth,
    double maxHeight,
  ) {
    for (var size = 22.0; size >= 10; size -= 0.5) {
      final painter = TextPainter(
        text: TextSpan(
          text: text,
          style: TextStyle(
            fontFamily: fontFamily,
            fontSize: size,
            fontWeight: FontWeight.w700,
            height: 1.1,
          ),
        ),
        textDirection: direction,
        textScaler: scaler,
        maxLines: 2,
      )..layout(maxWidth: maxWidth);
      final fits =
          !painter.didExceedMaxLines &&
          painter.height <= maxHeight &&
          painter.computeLineMetrics().every((line) => line.width <= maxWidth);
      painter.dispose();
      if (fits) return size;
    }
    return 10;
  }
}

class _WashSetupForm extends StatefulWidget {
  const _WashSetupForm({
    required this.client,
    required this.ownerId,
    required this.isStaff,
    required this.onCreated,
  });

  final SupabaseClient client;
  final String ownerId;
  final bool isStaff;
  final VoidCallback onCreated;

  @override
  State<_WashSetupForm> createState() => _WashSetupFormState();
}

class _WashSetupFormState extends State<_WashSetupForm> {
  final _formKey = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _city = TextEditingController();
  final _phone = TextEditingController();
  final _address = TextEditingController();
  bool _saving = false;
  bool _capturingLocation = false;
  double? _latitude;
  double? _longitude;

  @override
  void dispose() {
    _name.dispose();
    _city.dispose();
    _phone.dispose();
    _address.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);
    try {
      await widget.client.from('washes').insert({
        'owner_id': widget.ownerId,
        'name': _name.text.trim(),
        'city': _city.text.trim(),
        'phone': _phone.text.trim(),
        'address': _address.text.trim(),
        'latitude': _latitude,
        'longitude': _longitude,
        'is_open': true,
        'is_busy': false,
      });
      widget.onCreated();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.toString())));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _captureLocation() async {
    setState(() => _capturingLocation = true);
    try {
      final position = await _captureWashPosition(context.l10n);
      if (!mounted) return;
      setState(() {
        _latitude = position.latitude;
        _longitude = position.longitude;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.text('coordinates_captured'))),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.toString())));
      }
    } finally {
      if (mounted) setState(() => _capturingLocation = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.isStaff) {
      return Scaffold(
        appBar: AppBar(
          title: const Text('OtoWashio'),
          actions: [
            AccountSettingsAction(client: widget.client),
          ],
        ),
        body: WashDoodleBackground(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                context.l10n.text('staff_not_linked'),
                textAlign: TextAlign.center,
              ),
            ),
          ),
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: Text(context.l10n.text('setup_wash')),
        actions: [
          AccountSettingsAction(client: widget.client),
        ],
      ),
      body: WashDoodleBackground(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 540),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Form(
                key: _formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Icon(
                      Icons.local_car_wash,
                      size: 52,
                      color: Theme.of(context).colorScheme.secondary,
                    ),
                    const SizedBox(height: 18),
                    TextFormField(
                      controller: _name,
                      decoration: InputDecoration(
                        labelText: context.l10n.text('wash_name'),
                      ),
                      validator: (value) => _required(context, value),
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _city,
                      decoration: InputDecoration(
                        labelText: context.l10n.text('city'),
                      ),
                      validator: (value) => _required(context, value),
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _phone,
                      keyboardType: TextInputType.phone,
                      decoration: InputDecoration(
                        labelText: context.l10n.text('phone'),
                      ),
                      validator: (value) => _required(context, value),
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _address,
                      decoration: InputDecoration(
                        labelText: context.l10n.text('address'),
                      ),
                      validator: (value) => _required(context, value),
                    ),
                    const SizedBox(height: 12),
                    OutlinedButton.icon(
                      onPressed: _capturingLocation ? null : _captureLocation,
                      icon: _capturingLocation
                          ? const SizedBox.square(
                              dimension: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.my_location),
                      label: Text(context.l10n.text('capture_coordinates')),
                    ),
                    if (_latitude != null && _longitude != null)
                      Text(
                        context.l10n
                            .text('location')
                            .replaceAll(
                              '{coordinates}',
                              '${_latitude!.toStringAsFixed(6)}, '
                                  '${_longitude!.toStringAsFixed(6)}',
                            ),
                        textAlign: TextAlign.center,
                      ),
                    const SizedBox(height: 20),
                    FilledButton(
                      onPressed: _saving || _capturingLocation ? null : _create,
                      child: _saving
                          ? const CircularProgressIndicator()
                          : Text(context.l10n.text('create_wash')),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

String? _required(BuildContext context, String? value) =>
    value == null || value.trim().isEmpty
    ? context.l10n.text('required')
    : null;

class ActiveBoard extends StatefulWidget {
  const ActiveBoard({
    super.key,
    required this.wash,
    required this.tickets,
    required this.client,
    required this.onAdd,
    required this.onChangeStatus,
  });

  final Map<String, dynamic> wash;
  final List<Map<String, dynamic>> tickets;
  final SupabaseClient client;
  final VoidCallback onAdd;
  final Future<bool> Function(
    Map<String, dynamic> ticket,
    String status, {
    String? paymentMethod,
  })
  onChangeStatus;

  @override
  State<ActiveBoard> createState() => _ActiveBoardState();
}

class _ActiveBoardState extends State<ActiveBoard> {
  String _query = '';
  String _stage = 'all';
  final Set<String> _openingTicketDetails = {};

  Map<String, dynamic> get wash => widget.wash;
  SupabaseClient get client => widget.client;
  Future<bool> Function(Map<String, dynamic>, String, {String? paymentMethod})
      get onChangeStatus => widget.onChangeStatus;

  Future<bool> _advanceFromBoard(Map<String, dynamic> ticket, String next) async {
    final from = ticket['status']?.toString();
    final shouldFollow = _stage == from;
    final changed = await onChangeStatus(ticket, next);
    if (changed && mounted && shouldFollow && _stage == from &&
        const ['waiting', 'washing', 'ready'].contains(next)) {
      setState(() => _stage = next);
    }
    return changed;
  }

  Future<void> _openTicketDetails(BuildContext context, Map<String, dynamic> ticket) async {
    final id = ticket['id'].toString();
    if (!_openingTicketDetails.add(id)) return;
    try { await _showTicket(context, ticket); }
    finally { _openingTicketDetails.remove(id); }
  }

  @override
  Widget build(BuildContext context) {
    final active = widget.tickets.where((ticket) =>
        const ['waiting', 'washing', 'ready'].contains(ticket['status']) &&
        matchesVehicleSearch(ticket, _query)).toList();
    const stages = ['waiting', 'washing', 'ready'];
    List<Map<String, dynamic>> rowsFor(String status) => status == 'all'
        ? active : active.where((ticket) => ticket['status'] == status).toList();
    String stageLabel(String status) => context.l10n.text(status == 'all' ? 'filter_all' : status);
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
          child: TextField(
            onChanged: (value) => setState(() => _query = value),
            decoration: InputDecoration(prefixIcon: const Icon(Icons.search), hintText: context.l10n.text('search_vehicles')),
          ),
        ),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              if (constraints.maxWidth >= 720) {
                final width = constraints.maxWidth / 3;
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final status in stages)
                      _stageColumn(context, title: stageLabel(status), status: status, width: width, rows: rowsFor(status)),
                  ],
                );
              }
              return Column(
                children: [
                  if (constraints.maxHeight >= 182)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    child: Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: Wrap(
                        spacing: 6,
                        runSpacing: 0,
                        children: [
                          for (final status in const ['all', 'waiting', 'washing', 'ready'])
                            ChoiceChip(
                              key: ValueKey('active-filter-$status'),
                              label: Text('${stageLabel(status)} · ${rowsFor(status).length}'),
                              labelStyle: TextStyle(fontSize: 12, fontWeight: FontWeight.w700,
                                color: status == 'all' ? Theme.of(context).colorScheme.onSurface :
                                  Theme.of(context).brightness==Brightness.light ? ticketStatusColor(status) : ticketStatusForeground(status)),
                              materialTapTargetSize: MaterialTapTargetSize.padded,
                              padding: const EdgeInsets.symmetric(horizontal: 2),
                              labelPadding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              backgroundColor: Theme.of(context).colorScheme.surface,
                              selectedColor: Theme.of(context).colorScheme.primaryContainer,
                              side: BorderSide(color: _stage == status ? dashboardGold : dashboardControlOutline,
                                width: _stage == status ? 1.5 : 1),
                              shape: const StadiumBorder(),
                              showCheckmark: false,
                              selected: _stage == status,
                              onSelected: (_) => setState(() => _stage = status),
                            ),
                        ],
                      ),
                    ),
                  ),
                  Expanded(child: _stageColumn(context, title: stageLabel(_stage), status: _stage,
                    width: constraints.maxWidth, rows: rowsFor(_stage), showHeading: false)),
                ],
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _stageColumn(BuildContext context, {required String title, required String status,
    required double width, required List<Map<String, dynamic>> rows, bool showHeading = true}) {
    return SizedBox(
      width: width,
      child: Column(
        children: [
          if (showHeading)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
              child: Row(children: [
                Expanded(child: FittedBox(fit: BoxFit.scaleDown, alignment: AlignmentDirectional.centerStart,
                  child: Text(title, maxLines: 1, softWrap: false,
                    style: TextStyle(color: ticketStatusForeground(status), fontWeight: FontWeight.w800)))),
                Text('${rows.length}'),
              ]),
            ),
          Expanded(
            child: rows.isEmpty ? Center(child: Text(context.l10n.text('no_matching_vehicles'), textAlign: TextAlign.center))
                : ListView.builder(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                    itemCount: rows.length,
                    itemBuilder: (context, index) {
                      final ticket = rows[index];
                      final ticketStatus = ticket['status'].toString();
                      return _TicketCard(key: ValueKey<String>(ticket['id'].toString()), ticket: ticket, status: ticketStatus,
                        onTap: () => _openTicketDetails(context, ticket),
                        quickAction: ticketStatus == 'waiting' || ticketStatus == 'washing'
                            ? () async { await _advanceFromBoard(ticket, ticketStatus == 'waiting' ? 'washing' : 'ready'); }
                            : null);
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Future<void> _showTicket(
    BuildContext context,
    Map<String, dynamic> ticket,
  ) async {
    final status = ticket['status']?.toString() ?? '';
    final pickup = ticket['pickup_address']?.toString().trim().isNotEmpty == true;
    Future<void> advanceAndClose(BuildContext sheet, String next) async {
      final changed = await _advanceFromBoard(ticket, next);
      if (changed && sheet.mounted) Navigator.pop(sheet);
    }
    Map<String, dynamic>? vehicle;
    DateTime? estimate;
    try {
      final lookup = await client.rpc('lookup_vehicle', params: {
        'p_wash_id': wash['id'], 'p_plate': ticket['plate_number'],
      }).timeout(_initialRequestTimeout);
      vehicle = lookup['vehicle'] as Map<String, dynamic>?;
      if (status == 'washing') estimate = dateTime(lookup['estimated_ready_at']);
    } catch (_) {
      // Vehicle loyalty data is optional; stage handling must still be available.
    }
    if (!context.mounted) return;
    final trackingUri = trackingWhatsAppUri(context.l10n, ticket);
    final trackingUser = client.auth.currentUser?.id;
    final points = int.tryParse('${vehicle?['loyalty_points'] ?? 0}') ?? 0;
    final target = int.tryParse('${wash['loyalty_target'] ?? 0}') ?? 0;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheetContext) => Padding(
        padding: const EdgeInsets.fromLTRB(22, 16, 22, 28),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 42,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.black26,
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
              ),
              const SizedBox(height: 18),
              Text(
                '${ticket['plate_number'] ?? '—'} · ${ticket['car_info'] ?? ''}',
                style: Theme.of(sheetContext).textTheme.titleLarge,
              ),
              const SizedBox(height: 12),
              if ((status=='waiting'||status=='washing') && wash['owner_id']==client.auth.currentUser?.id &&
                  deliveryWhatsAppNumber(ticket['customer_phone'])!=null)
                ReadyConsent(client:client,ticket:ticket),
              if (status == 'ready' && !pickup) ...[
                DeliveryActionButtons(
                  whatsappAvailable: deliveryWhatsAppNumber(ticket['customer_phone']) != null,
                  onDelivery: (sendWhatsApp) => _deliver(sheetContext, this.context, ticket,
                    points >= target && target > 0, sendWhatsApp: sendWhatsApp),
                ),
                const SizedBox(height: 12),
              ],
              _detail(context.l10n.text('service'), ticketServiceLabel(ticket)),
              _detail(context.l10n.text('price'), money(ticket['price'])),
              _detail(context.l10n.text('customer'), ticket['customer_name']),
              _detail(context.l10n.text('phone'), ticket['customer_phone']),
              if (ticket['pickup_address']?.toString().trim().isNotEmpty ==
                  true)
                _detail(
                  context.l10n.text('pickup_address'),
                  ticket['pickup_address'],
                ),
              if (ticket['pickup_lat'] != null && ticket['pickup_lng'] != null)
                _detail(
                  context.l10n.text('pickup_coordinates'),
                  '${ticket['pickup_lat']}, ${ticket['pickup_lng']}',
                ),
              if (ticket['pickup_end_time'] != null)
                _detail(
                  context.l10n.text('pickup_window_end'),
                  shortDate(ticket['pickup_end_time']),
                ),
              _detail(context.l10n.text('notes'), ticket['notes']),
              _detail(context.l10n.text('inquiry'), ticket['customer_inquiry']),
              if (estimate != null && estimate.isAfter(DateTime.now()))
                _detail(context.l10n.text('estimated_ready'), shortDate(estimate)),
              TicketStageTimeline(ticket: ticket),
              if (vehicle != null)
                _detail(
                  context.l10n.text('loyalty_debt'),
                  '$points · ${vehicle['total_debt'] == null ? '—' : money(vehicle['total_debt'])}',
                ),
              const SizedBox(height: 18),
              if (trackingUri != null)
                WorkflowActionButton(
                  outlined: true,
                  action: () async {
                    if (trackingUser != null && client.auth.currentUser?.id == trackingUser) {
                      final opened = await tryOpenTrackingWhatsApp(trackingUri);
                      if (!opened && sheetContext.mounted) {
                        ScaffoldMessenger.of(sheetContext).showSnackBar(SnackBar(content: Text(sheetContext.l10n.text('tracking_saved_retry'))));
                      }
                    }
                  },
                  icon: Icons.chat,
                  label: sheetContext.l10n.text('share_tracking_whatsapp'),
                ),
              if (status == 'waiting')
                WorkflowActionButton(
                  action: () => advanceAndClose(sheetContext, 'washing'),
                  icon: Icons.play_arrow,
                  label: sheetContext.l10n.text('start_wash'),
                ),
              if (status == 'washing') ...[
                WorkflowActionButton(
                  action: () => advanceAndClose(sheetContext, 'ready'),
                  icon: Icons.check,
                  label: sheetContext.l10n.text('ready'),
                ),
                const SizedBox(height: 8),
                WorkflowActionButton(
                  outlined: true,
                  action: () async {
                    final updated = await _advanceFromBoard({...ticket,'_manual_ready':true}, 'ready');
                    if (updated) {
                      if (sheetContext.mounted) Navigator.pop(sheetContext);
                      if (mounted) await _sendReadyMessage(this.context, ticket);
                    }
                  },
                  icon: Icons.chat,
                  label: sheetContext.l10n.text('ready_whatsapp'),
                ),
              ],
              if (status == 'ready' && pickup)
                WorkflowActionButton(
                  action: () => advanceAndClose(sheetContext, 'returning'),
                  icon: Icons.delivery_dining,
                  label: sheetContext.l10n.text('returning'),
                ),

            ],
          ),
        ),
      ),
    );
  }

  Future<void> _deliver(
    BuildContext context,
    BuildContext dashboardContext,
    Map<String, dynamic> ticket,
    bool loyaltyAvailable, {
    required bool sendWhatsApp,
  }) async {
    final phone = deliveryWhatsAppNumber(ticket['customer_phone']);
    if (sendWhatsApp && phone == null) return;
    final method = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(context.l10n.text('choose_payment')),
        children: [
          for (final method in const ['cash', 'card', 'debt'])
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, method),
              child: Text(paymentMethodLabel(context.l10n, method)),
            ),
          if (loyaltyAvailable)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, 'free_loyalty'),
              child: Text(context.l10n.text('free_loyalty_reward')),
            ),
        ],
      ),
    );
    if (method != null && dashboardContext.mounted) {
      final delivered = await onChangeStatus(
        ticket,
        'delivered',
        paymentMethod: method,
      );
      if (delivered) {
        if (context.mounted) Navigator.pop(context);
        if (!sendWhatsApp || phone == null || !dashboardContext.mounted) return;
        await launchWhatsApp(
          dashboardContext,
          phone,
          digitalInvoiceMessage(
            dashboardContext.l10n,
            washName: wash['name']?.toString() ?? 'OtoWashio',
            customerName: ticket['customer_name']?.toString() ?? '',
            plate: ticket['plate_number']?.toString() ?? '—',
            serviceName: ticketServiceLabel(ticket),
            paymentMethod: method,
            date: shortDate(DateTime.now()),
            total: money(ticket['price']),
          ),
        );
      }
    }
  }

  Future<void> _sendReadyMessage(
    BuildContext context,
    Map<String, dynamic> ticket,
  ) async {
    final phone = ticket['customer_phone']?.toString() ?? '';
    final token = ticket['track_token']?.toString() ?? '';
    final link = token.isEmpty
        ? ''
        : Uri.https('moussaismail9845-collab.github.io', '/beniyika/', {'track': token}).toString();
    final custom =
        wash['custom_ready_msg']?.toString() ??
        context.l10n.text('ready_message_template');
    final message = custom
        .replaceAll('{plate}', ticket['plate_number']?.toString() ?? '')
        .replaceAll('{name}', ticket['customer_name']?.toString() ?? '')
        .replaceAll('{link}', link)
        .replaceAll('{debt}', money(ticket['price']));
    await launchWhatsApp(context, phone, message);
  }


}

Widget _detail(String label, Object? value) => Padding(
  padding: const EdgeInsets.symmetric(vertical: 4),
  child: Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      SizedBox(
        width: 110,
        child: Text(label),
      ),
      Expanded(
        child: Text(
          value?.toString().trim().isNotEmpty == true ? value.toString() : '—',
        ),
      ),
    ],
  ),
);

class _TicketCard extends StatelessWidget {
  const _TicketCard({
    super.key, required this.ticket, required this.status,
    required this.onTap, this.quickAction,
  });

  final Map<String, dynamic> ticket;
  final String status;
  final Future<void> Function() onTap;
  final Future<void> Function()? quickAction;

  @override
  Widget build(BuildContext context) {
    final startedAt = switch (status) {
      'washing' => ticket['started_at'],
      'ready' => ticket['ready_at'],
      _ => ticket['created_at'],
    };
    final stageColor = Theme.of(context).brightness == Brightness.light
        ? ticketStatusColor(status)
        : ticketStatusForeground(status);
    final elapsed = elapsedLabel(startedAt, minuteUnit: context.l10n.text('minutes_short'));
    final reducedMotion = MediaQuery.of(context).disableAnimations;
    final pickup = ticket['pickup_address']?.toString().trim().isNotEmpty == true;
    Widget content = InkWell(
      onTap: () => unawaited(onTap()),
      borderRadius: BorderRadius.circular(12),
      child: AnimatedContainer(
        duration: reducedMotion ? Duration.zero : const Duration(milliseconds: 170),
        curve: Curves.easeOut,
        constraints: const BoxConstraints(minHeight: 72),
        margin: const EdgeInsets.only(bottom: 6),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surface,
          border: Border.all(color: stageColor.withValues(alpha: .7)),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(ticket['plate_number']?.toString() ?? '—', textDirection: TextDirection.ltr, maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 16, height: 1.15, color: Theme.of(context).colorScheme.onSurface, fontWeight: FontWeight.w900)),
                  Text(ticket['car_info']?.toString().trim().isNotEmpty == true ? ticket['car_info'].toString() : '—',
                    maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13, height: 1.15, color: Theme.of(context).colorScheme.onSurfaceVariant)),
                  const SizedBox(height: 3),
                  Row(children: [
                    if (ticket['_local_stage']==true)
                      Tooltip(message:context.l10n.offlineText('stage_saved').replaceAll('{n}','1'),
                        child:Icon(Icons.sync,size:16,color:stageColor))
                    else if (status == 'waiting')
                      reducedMotion ? Icon(Icons.access_time, size: 16, color: stageColor) : const BouncingClockWidget()
                    else if (status == 'washing') Icon(Icons.water_drop, size: 16, color: stageColor)
                    else if (status == 'ready') Icon(Icons.check_circle, size: 16, color: stageColor),
                    const SizedBox(width: 4),
                    Expanded(flex: 2, child: FittedBox(
                      fit: BoxFit.scaleDown, alignment: AlignmentDirectional.centerStart,
                      child: Text(context.l10n.text(status), maxLines: 1, softWrap: false,
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: stageColor)),
                    )),
                    const SizedBox(width: 6),
                    Expanded(flex: 2, child: FittedBox(
                      fit: BoxFit.scaleDown, alignment: AlignmentDirectional.centerEnd,
                      child: Text(elapsed, maxLines: 1, softWrap: false,
                        style: TextStyle(fontSize: 12, color: stageColor)),
                    )),
                  ]),
                ],
              ),
            ),
            const SizedBox(width: 8),
            WorkflowActionButton(
              compact: true,
              backgroundColor: ticketStatusColor(status),
              foregroundColor: Colors.white,
              action: quickAction ?? onTap,
              label: context.l10n.text(status == 'waiting' ? 'compact_start'
                  : status == 'washing' ? 'compact_ready'
                  : pickup ? 'compact_return' : 'compact_deliver'),
              icon: status == 'waiting' ? Icons.play_arrow : status == 'washing' ? Icons.check
                  : pickup ? Icons.delivery_dining : Icons.car_rental,
            ),
          ],
        ),
      ),
    );
    if (status == 'washing' && !reducedMotion) {
      content = SoapBubblesOverlay(child: content);
    }
    return content;
  }
}

class _OwnerError extends StatelessWidget {
  const _OwnerError({
    required this.error,
    required this.onRetry,
    required this.client,
  });

  final Object error;
  final VoidCallback onRetry;
  final SupabaseClient client;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('OtoWashio'),
      actions: [
        AccountSettingsAction(client: client),
      ],
    ),
    body: WashDoodleBackground(
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline, color: Colors.red, size: 44),
              const SizedBox(height: 12),
              Text(error.toString(), textAlign: TextAlign.center),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: onRetry,
                icon: const Icon(Icons.refresh),
                label: Text(context.l10n.text('retry')),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

String? deliveryWhatsAppNumber(Object? raw) {
  var text = raw?.toString().trim() ?? '';
  for (var digit = 0; digit < 10; digit++) {
    text = text.replaceAll(String.fromCharCode(0x0660 + digit), '$digit')
        .replaceAll(String.fromCharCode(0x06f0 + digit), '$digit');
  }
  text = text.replaceAll(RegExp(r'[\s().-]'), '');
  if (!RegExp(r'^\+?\d+$').hasMatch(text)) return null;
  if (text.startsWith('+')) { text = text.substring(1); }
  else if (text.startsWith('00')) { text = text.substring(2); }
  else if (RegExp(r'^0[2-5]\d{9}$').hasMatch(text)) { text = '90${text.substring(1)}'; }
  else if (RegExp(r'^[2-5]\d{9}$').hasMatch(text)) { text = '90$text'; }
  return RegExp(r'^[1-9][0-9]{7,14}$').hasMatch(text) ? text : null;
}

class DeliveryActionButtons extends StatefulWidget {
  const DeliveryActionButtons({super.key, required this.whatsappAvailable, required this.onDelivery});
  final bool whatsappAvailable;
  final Future<void> Function(bool sendWhatsApp) onDelivery;
  @override
  State<DeliveryActionButtons> createState() => _DeliveryActionButtonsState();
}
class _DeliveryActionButtonsState extends State<DeliveryActionButtons> {
  bool _running = false;
  Future<void> _run(bool whatsapp) async {
    if (_running || (whatsapp && !widget.whatsappAvailable)) return;
    setState(() => _running = true);
    try { await widget.onDelivery(whatsapp); }
    finally { if (mounted) setState(() => _running = false); }
  }
  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      WorkflowActionButton(action: _running ? null : () => _run(false),
        icon: Icons.check_circle_outline, label: context.l10n.text('delivery_only')),
      const SizedBox(height: 6),
      WorkflowActionButton(outlined: true,
        action: _running || !widget.whatsappAvailable ? null : () => _run(true),
        icon: Icons.chat, label: context.l10n.text('delivery_whatsapp')),
      if (!widget.whatsappAvailable)
        Text(context.l10n.text('valid_phone_required'), style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant, fontSize: 12)),
    ],
  );
}

class _AppointmentsTab extends StatelessWidget {
  const _AppointmentsTab({
    required this.wash,
    required this.tickets,
    required this.client,
    required this.onChangeStatus,
  });

  final Map<String, dynamic> wash;
  final List<Map<String, dynamic>> tickets;
  final SupabaseClient client;
  final Future<bool> Function(
    Map<String, dynamic> ticket,
    String status, {
    String? paymentMethod,
  })
  onChangeStatus;

  @override
  Widget build(BuildContext context) {
    final appointments =
        tickets
            .where(
              (ticket) =>
                  ticket['status'] == 'returning' ||
                  (ticket['is_appointment'] == true &&
                  const ['booked', 'picking_up', 'at_wash'].contains(ticket['status'])),
            )
            .toList()
          ..sort((a, b) {
            final aTime = dateTime(a['scheduled_time']) ?? DateTime(2100);
            final bTime = dateTime(b['scheduled_time']) ?? DateTime(2100);
            return aTime.compareTo(bTime);
          });
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (appointments.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 72),
            child: Center(
              child: Text(context.l10n.text('no_booked_appointments')),
            ),
          ),
        for (final ticket in appointments)
          Card(
            color: dashboardWaitingBlue,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.event_available, color: Colors.white),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          '${ticket['plate_number'] ?? '—'} · '
                          '${ticket['customer_name'] ?? context.l10n.text('customer')}',
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '${shortDate(ticket['scheduled_time'])} · '
                    '${ticketServiceLabel(ticket).isEmpty ? context.l10n.text('wash_service') : ticketServiceLabel(ticket)}',
                    style: const TextStyle(color: Colors.white),
                  ),
                  if (ticket['pickup_end_time'] != null)
                    Text(
                      '${context.l10n.text('pickup_window_end')}: ${shortDate(ticket['pickup_end_time'])}',
                      style: const TextStyle(color: Colors.white),
                    ),
                  if (ticket['pickup_lat'] != null && ticket['pickup_lng'] != null)
                    Text(
                      '${context.l10n.text('pickup_coordinates')}: ${ticket['pickup_lat']}, ${ticket['pickup_lng']}',
                      style: const TextStyle(color: Colors.white),
                    ),
                  const SizedBox(height: 12),
                  Wrap(
                    alignment: WrapAlignment.end,
                    spacing: 8,
                    children: [
                      if(normalizedTrackingPhone(ticket['customer_phone']?.toString()??'') case final phone?) ...[
                        IconButton(onPressed:()=>launchExternal(context,Uri(scheme:'tel',path:'+$phone')),icon:const Icon(Icons.phone,color:Colors.white)),
                        IconButton(onPressed:()=>launchExternal(context,Uri.https('wa.me','/$phone')),icon:const Icon(Icons.chat,color:Colors.white)),
                      ],
                      if(ticket['pickup_lat']!=null && ticket['pickup_lng']!=null)
                        IconButton(onPressed:()=>launchExternal(context,Uri.https('www.google.com','/maps/search/',{'api':'1','query':"${ticket['pickup_lat']},${ticket['pickup_lng']}"})),icon:const Icon(Icons.map,color:Colors.white)),
                      if (ticket['status'] == 'booked') ...[
                        if(ticket['visit_accepted_at']==null)
                          WorkflowActionButton(action:()async{await onChangeStatus(ticket,'accept_visit');},icon:Icons.check,label:context.l10n.text('accept_visit'))
                        else Text(context.l10n.text('confirmed_visit'),style:const TextStyle(color:Colors.white)),
                        WorkflowActionButton(
                          action: () async { await onChangeStatus(
                            ticket,
                            ticket['pickup_address']?.toString().trim().isNotEmpty == true
                                ? 'picking_up'
                                : 'waiting',
                          ); },
                          icon: Icons.directions_car,
                          label: context.l10n.text(
                              ticket['pickup_address']?.toString().trim().isNotEmpty == true
                                  ? 'picking_up' : 'arrived'),

                        ),
                        WorkflowActionButton(
                          outlined: true,
                          action: () async { await onChangeStatus(ticket, 'cancelled'); },
                          icon: Icons.cancel_outlined,
                          label: context.l10n.text('cancel_appointment'),
                        ),
                      ],
                      if (ticket['status'] == 'picking_up')
                        WorkflowActionButton(
                          action: () async { await onChangeStatus(ticket, 'waiting'); },
                          icon: Icons.local_car_wash,
                          label: context.l10n.text('at_wash'),
                        ),
                      if (ticket['status'] == 'at_wash') ...[
                        WorkflowActionButton(
                          action: () async { await onChangeStatus(ticket, 'waiting'); },
                          icon: Icons.play_arrow,
                          label: context.l10n.text('add_to_waiting'),
                        ),
                        WorkflowActionButton(
                          action: () async { await onChangeStatus(ticket, 'returning'); },
                          icon: Icons.delivery_dining,
                          label: context.l10n.text('returning'),
                        ),
                      ],
                      if (ticket['status'] == 'returning')
                        DeliveryActionButtons(
                          whatsappAvailable: deliveryWhatsAppNumber(ticket['customer_phone']) != null,
                          onDelivery: (sendWhatsApp) => _finishPickup(context, ticket, sendWhatsApp: sendWhatsApp),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Future<void> _finishPickup(
    BuildContext context,
    Map<String, dynamic> ticket, {
    required bool sendWhatsApp,
  }) async {
    final phone = deliveryWhatsAppNumber(ticket['customer_phone']);
    if (sendWhatsApp && phone == null) return;
    Map<String, dynamic>? vehicle;
    try {
      final lookup = await client.rpc('lookup_vehicle', params: {
        'p_wash_id': wash['id'], 'p_plate': ticket['plate_number'],
      }).timeout(_initialRequestTimeout);
      vehicle = lookup['vehicle'] as Map<String, dynamic>?;
    } catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(error.toString())),
        );
      }
      return;
    }
    if (!context.mounted) return;
    final points = int.tryParse('${vehicle?['loyalty_points'] ?? 0}') ?? 0;
    final target = int.tryParse('${wash['loyalty_target'] ?? 0}') ?? 0;
    final loyaltyAvailable = target > 0 && points >= target;
    final method = await showDialog<String>(
      context: context,
      builder: (dialogContext) => SimpleDialog(
        title: Text(dialogContext.l10n.text('choose_payment')),
        children: [
          for (final payment in const ['cash', 'card', 'debt'])
            SimpleDialogOption(
              onPressed: () => Navigator.pop(dialogContext, payment),
              child: Text(paymentMethodLabel(dialogContext.l10n, payment)),
            ),
          if (loyaltyAvailable)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(dialogContext, 'free_loyalty'),
              child: Text(dialogContext.l10n.text('free_loyalty_reward')),
            ),
        ],
      ),
    );
    if (method != null && context.mounted) {
      final delivered = await onChangeStatus(
        ticket,
        'delivered',
        paymentMethod: method,
      );
      if (delivered && sendWhatsApp && phone != null && context.mounted) {
        await launchWhatsApp(
          context,
          phone,
          digitalInvoiceMessage(
            context.l10n,
            washName: wash['name']?.toString() ?? 'OtoWashio',
            customerName: ticket['customer_name']?.toString() ?? '',
            plate: ticket['plate_number']?.toString() ?? '—',
            serviceName: ticketServiceLabel(ticket),
            paymentMethod: method,
            date: shortDate(DateTime.now()),
            total: money(ticket['price']),
          ),
        );
      }
    }
  }
}

class _OfflineQueueBanner extends StatelessWidget {
  const _OfflineQueueBanner({required this.queue});
  final OwnerOfflineQueue queue;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final failed = queue.items.where((item) => item.failure != null).length;
    final message = queue.storageError
        ? l10n.offlineText('offline_storage_error')
        : queue.accessUnavailable
            ? l10n.offlineText('offline_access_unavailable')
            : l10n.offlineText('offline_summary')
                .replaceAll('{pending}', '${queue.items.length - failed}')
                .replaceAll('{failed}', '$failed');
    return MaterialBanner(
      leading: Icon(queue.syncing ? Icons.sync : Icons.cloud_off),
      content: Text(message),
      actions: [
        TextButton(
          onPressed: () => showDialog<void>(
            context: context,
            builder: (context) => _OfflineQueueDialog(queue: queue),
          ),
          child: Text(l10n.offlineText('offline_view_pending')),
        ),
      ],
    );
  }
}

class _OfflineQueueDialog extends StatelessWidget {
  const _OfflineQueueDialog({required this.queue});
  final OwnerOfflineQueue queue;

  Future<void> _discard(BuildContext context, OwnerQueuedVehicle vehicle) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.l10n.offlineText('offline_discard_title')),
        content: Text(context.l10n.offlineText('offline_discard_message')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false),
              child: Text(context.l10n.text('cancel'))),
          TextButton(onPressed: () => Navigator.pop(context, true),
              child: Text(context.l10n.offlineText('offline_discard_title'))),
        ],
      ),
    );
    if (confirmed == true) await queue.discardRejected(vehicle);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: queue,
      builder: (context, _) {
        final l10n = context.l10n;
        return AlertDialog(
          title: Text(l10n.offlineText('offline_view_pending')),
          content: SizedBox(
            width: 480,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(l10n.offlineText('offline_privacy_notice')),
                  const SizedBox(height: 8),
                  if (queue.items.isEmpty) Text(l10n.offlineText('offline_no_pending')),
                  for (final item in queue.items) Card(
                    child: Padding(
                      padding: const EdgeInsets.all(10),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(item.plate, style: const TextStyle(fontWeight: FontWeight.bold)),
                          Text(shortDate(item.queuedAt)),
                          Text([
                            if (item.payload['car_info']?.toString().trim().isNotEmpty == true)
                              item.payload['car_info'].toString(),
                            if (item.payload['service_name']?.toString().trim().isNotEmpty == true)
                              item.payload['service_name'].toString(),
                            money(item.payload['price']),
                          ].join(' · ')),
                          Text(l10n.offlineText(switch(item.failure) {
                            QueueFailure.duplicatePlate => 'offline_duplicate_remote',
                            QueueFailure.rejected => 'offline_rejected',
                            null => 'offline_waiting_sync',
                          })),
                          if (item.failure != null) Wrap(
                            children: [
                              TextButton(
                                onPressed: queue.syncing ? null : () async {
                                  try {
                                    await queue.retry(item);
                                  } catch (_) {
                                    if (context.mounted) {
                                      ScaffoldMessenger.of(context).showSnackBar(
                                        SnackBar(content: Text(l10n.offlineText('offline_storage_error'))),
                                      );
                                    }
                                  }
                                },
                                child: Text(l10n.offlineText('offline_retry')),
                              ),
                              TextButton(
                                onPressed: queue.syncing ? null : () async {
                                  try {
                                    await _discard(context, item);
                                  } catch (_) {
                                    if (context.mounted) {
                                      ScaffoldMessenger.of(context).showSnackBar(
                                        SnackBar(content: Text(l10n.offlineText('offline_storage_error'))),
                                      );
                                    }
                                  }
                                },
                                child: Text(l10n.offlineText('offline_discard_title')),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: queue.syncing ? null : queue.sync,
                child: Text(l10n.offlineText('offline_retry'))),
            TextButton(onPressed: () => Navigator.pop(context),
                child: Text(l10n.text('close'))),
          ],
        );
      },
    );
  }
}

class AddVehicleSheet extends StatefulWidget {
  const AddVehicleSheet({
    super.key,
    required this.client,
    required this.wash,
    required this.onCreated,
    this.offlineQueue,
    this.canEditPrice = true,
  });

  final SupabaseClient client;
  final Map<String, dynamic> wash;
  final VoidCallback onCreated;
  final OwnerOfflineQueue? offlineQueue;
  final bool canEditPrice;

  @override
  State<AddVehicleSheet> createState() => _AddVehicleSheetState();
}

class _AddVehicleSheetState extends State<AddVehicleSheet> {
  final _formKey = GlobalKey<FormState>();
  final _plate = TextEditingController();
  final _brandModel = TextEditingController();
  final _serviceName = TextEditingController();
  final _price = TextEditingController();
  final _customerName = TextEditingController();
  final _customerPhone = TextEditingController();
  final _notes = TextEditingController();
  final _plateFocus = FocusNode();
  Timer? _lookupDebounce;
  int _lookupGeneration = 0;
  final _requestId = newClientRequestId();
  final Map<TextEditingController, String> _autoValues = {};
  bool _suggestedSize = false;
  bool _scanning = false, _fromHistory = false;
  List<String> _plates = const [];

  Future<void> _scanPlate() async {
    _lookupDebounce?.cancel();
    final generation = ++_lookupGeneration;
    setState(() => _scanning = true);
    try {
      final file = await ImagePicker().pickImage(
        source: ImageSource.camera, maxWidth: 1800, maxHeight: 1800,
      );
      if (file == null || !mounted || _saving || generation != _lookupGeneration) return;
      final plate = cameraPlateCandidate(await readPlateBytes(await file.readAsBytes()));
      if (!mounted || _saving || generation != _lookupGeneration) return;
      if (plate != null) _choosePlate(plate);
      _plateFocus.requestFocus();
      _showPlateHint();
    } catch (_) {
      if (mounted && !_saving) _showPlateHint();
    } finally {
      if (mounted) setState(() => _scanning = false);
    }
  }

  void _showPlateHint() {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(context.l10n.text('check_plate')), duration: const Duration(seconds: 2)),
    );
  }

  void _choosePlate(String plate) {
    _plate.value = TextEditingValue(text: plate, selection: TextSelection.collapsed(offset: plate.length));
    _plateChanged(plate);
    _lookupPlate(plate);
  }

  void _restoreService() {
    final vehicle = _returningVehicle;
    if (vehicle == null || _duplicate || _serviceName.text.isNotEmpty || _price.text.isNotEmpty) return;
    final service = vehicle['last_service'];
    if (service is! String || _services.where((row) => row['name'] == service).length != 1) return;
    if (_carSize == null && ['sedan','suv','pickup'].contains(vehicle['last_size'])) {
      _carSize = vehicle['last_size'] as String;
      _suggestedSize = true;
    }
    _selectService(service);
    _autoValues[_serviceName] = service;
    _autoValues[_price] = _price.text;
    _fromHistory = true;
  }

  List<Map<String, dynamic>> _services = [];
  String? _carSize;
  bool _loading = true;
  bool _saving = false;
  bool _duplicate = false, _lookupFailed = false;
  Map<String, dynamic>? _returningVehicle;

  @override
  void initState() {
    super.initState();
    // Owner form is immediately usable offline; package choices are optional.
    _loading = widget.offlineQueue == null;
    _loadChoices();
  }

  @override
  void dispose() {
    _plate.dispose();
    _brandModel.dispose();
    _serviceName.dispose();
    _price.dispose();
    _customerName.dispose();
    _customerPhone.dispose();
    _notes.dispose();
    _lookupDebounce?.cancel();
    _plateFocus.dispose();
    super.dispose();
  }

  Future<void> _loadChoices() async {
    try {
      final services = await widget.client
          .from('wash_services')
          .select()
          .eq('wash_id', widget.wash['id'])
          .timeout(_initialRequestTimeout);
      if (!mounted) return;
      setState(() {
        final names = <String>{};
        final ambiguous = <String>{};
        for (final row in services) {
          if (!names.add(row['name'].toString())) ambiguous.add(row['name'].toString());
        }
        _services = services.where((row) => !ambiguous.contains(row['name'])).toList();
        _restoreService();
        _loading = false;
      });
    } catch (error) {
      if (mounted) {
        setState(() => _loading = false);
        if (widget.offlineQueue == null) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text(error.toString())));
        }
      }
    }
  }

  void _plateChanged(String value) {
    final upper = value.toUpperCase();
    if (upper != value) {
      _plate.value = _plate.value.copyWith(
        text: upper, selection: TextSelection.collapsed(offset: upper.length),
      );
    }
    _lookupGeneration++;
    _lookupDebounce?.cancel();
    setState(() {
      _lookupFailed = false;
      _duplicate = false;
      _returningVehicle = null;
      _fromHistory = false;
      _plates = const [];
      for (final entry in _autoValues.entries) {
        if (entry.key.text == entry.value) entry.key.clear();
      }
      _autoValues.clear();
      if (_suggestedSize) {
        _carSize = null;
        _suggestedSize = false;
      }
    });
    if (plateKey(upper).length >= 2) {
      _lookupDebounce = Timer(const Duration(milliseconds: 180),
          () => _lookupPlate(upper));
    }
  }

  void _suggestSize(String value) {
    if (_carSize!=null && !_suggestedSize) return;
    final guess = suggestedCarSize(value);
    if (guess == null && _suggestedSize) {
      setState(() { _carSize = null; _suggestedSize = false; });
      _selectService(_serviceName.text.isEmpty ? null : _serviceName.text);
      return;
    }
    if (guess != null && _carSize != guess) {
      setState(() {
        _carSize = guess;
        _suggestedSize = true;
      });
      _selectService(_serviceName.text.isEmpty ? null : _serviceName.text);
    }
  }

  Future<void> _lookupPlate(String value) async {
    _lookupDebounce?.cancel();
    final plate = value.trim().toUpperCase();
    if (plate.isEmpty || _saving) return;
    final request = ++_lookupGeneration;
    final before = {
      _brandModel: _brandModel.text,
      _customerName: _customerName.text,
      _customerPhone: _customerPhone.text,
    };
    try {
      final lookup=await widget.client.rpc('lookup_vehicle',params:{
        'p_wash_id':widget.wash['id'],'p_plate':plate,
      }).timeout(_initialRequestTimeout) as Map;
      final vehicle=lookup['vehicle'] as Map<String,dynamic>?;
      if (!mounted || request != _lookupGeneration || _saving ||
          _plate.text.trim().toUpperCase() != plate) {
        return;
      }
      setState(() {
        _lookupFailed = false;
        _duplicate = lookup['active']==true;
        _returningVehicle = vehicle;
        _plates = vehicle == null && !_duplicate
            ? (lookup['suggestions'] as List? ?? const []).whereType<String>().take(4).toList()
            : const [];
        _restoreService();
        if (vehicle != null) {
          final brand = vehicle['car_brand']?.toString().trim() ?? '';
          final model = vehicle['car_model']?.toString().trim() ?? '';
          final info = model.isEmpty || brand.endsWith(model) ? brand : '$brand $model'.trim();
          final values = {
            _brandModel: info,
            _customerName: vehicle['customer_name']?.toString() ?? '',
            _customerPhone: vehicle['customer_phone']?.toString() ?? '',
          };
          for (final entry in values.entries) {
            if (entry.key.text == before[entry.key] &&
                (entry.key.text.isEmpty || _autoValues[entry.key] == entry.key.text)) {
              entry.key.text = entry.value;
              _autoValues[entry.key] = entry.value;
            }
          }
        }
      });
      if (_carSize == null && _brandModel.text.isNotEmpty) _suggestSize(_brandModel.text);
    } catch (_) {
      if (mounted && request==_lookupGeneration) setState(() => _lookupFailed=true);
    }
  }

  void _selectService(String? name) {
    if (name == null) return;
    _serviceName.text = name;
    final service = _services.where((row) => row['name'] == name).firstOrNull;
    if (service != null) {
      _price.text = servicePriceForVehicleSize(service, _carSize).toStringAsFixed(2);
      if (_fromHistory) _autoValues[_price] = _price.text;
    }
  }

  Future<Map<String, dynamic>?> _savedTrackingTicket(String? expectedUser) async {
    final client = widget.client;
    if (!mounted || expectedUser == null || client.auth.currentUser?.id != expectedUser) return null;
    try {
      final row = await client.from('wash_tickets').select('id,track_token,customer_phone')
          .eq('wash_id', widget.wash['id']).eq('client_request_id', _requestId)
          .maybeSingle().timeout(const Duration(seconds: 5));
      if (!mounted || client.auth.currentUser?.id != expectedUser) return null;
      return row;
    } catch (_) { return null; }
  }

  Future<void> _finishRegistration({required bool queued, required bool shareTracking,
    required String? expectedUser, Map<String, dynamic>? saved}) async {
    if (!mounted) return;
    final client = widget.client;
    if (expectedUser != null && client.auth.currentUser?.id != expectedUser) return;
    final l10n = context.l10n;
    final messenger = ScaffoldMessenger.of(context);
    widget.onCreated();
    unawaited(HapticFeedback.lightImpact());
    var message = queued && saved == null ? l10n.offlineText('offline_saved_locally') : l10n.text('saved_successfully');
    SnackBarAction? action;
    if (shareTracking) {
      final uri = saved == null ? null : trackingWhatsAppUri(l10n, saved);
      if (uri == null || expectedUser == null) {
        message = l10n.text(queued && saved == null ? 'tracking_after_sync' : 'tracking_saved_unavailable');
      } else if (client.auth.currentUser?.id == expectedUser) {
        final opened = await tryOpenTrackingWhatsApp(uri);
        if (!mounted || client.auth.currentUser?.id != expectedUser) return;
        if (!opened) {
          message = l10n.text('tracking_saved_retry');
          action = SnackBarAction(label: l10n.text('share_tracking_whatsapp'), onPressed: () async {
            if (client.auth.currentUser?.id == expectedUser) await tryOpenTrackingWhatsApp(uri);
          });
        }
      }
    }
    if (!mounted) return;
    messenger.showSnackBar(SnackBar(content: Text(message), action: action));
    Navigator.pop(context);
  }

  Future<void> _save({bool shareTracking = false}) async {
    if (_saving || !_formKey.currentState!.validate() || _duplicate) return;
    final l10n = context.l10n;
    if (shareTracking && normalizedTrackingPhone(_customerPhone.text) == null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l10n.text('tracking_phone_needed'))));
      return;
    }
    if (parseServiceAmount(_price.text)==0) {
      final ok=await showDialog<bool>(context:context,builder:(c)=>AlertDialog(
        title: Text(l10n.text('zero_confirm')),actions:[
        TextButton(onPressed:()=>Navigator.pop(c),child:Text(l10n.text('cancel'))),
        FilledButton(onPressed:()=>Navigator.pop(c,true),child:Text(l10n.text('save')))]));
      if (!mounted || ok!=true || _saving) return;
    }
    final expectedUser = widget.client.auth.currentUser?.id;
    _lookupDebounce?.cancel();
    setState(() => _saving = true);
    try {
      final plate = _returningVehicle?['plate_number']?.toString() ?? plateKey(_plate.text);
      final payload = <String, dynamic>{
        'client_request_id': _requestId,
        'wash_id': widget.wash['id'],
        'customer_id': null,
        'customer_name': _customerName.text.trim().isEmpty
            ? null
            : _customerName.text.trim(),
        'customer_phone': _customerPhone.text.trim().isEmpty
            ? null
            : _customerPhone.text.trim(),
        'plate_number': plate,
        'car_info': _brandModel.text.trim().isEmpty
            ? null
            : _brandModel.text.trim(),
        'car_size': _carSize,
        'service_name': _serviceName.text.trim().isEmpty
            ? null
            : _serviceName.text.trim(),
        'price': parseServiceAmount(_price.text)!,
        'notes': _notes.text.trim().isEmpty ? null : _notes.text.trim(),
        'status': 'waiting',
        'is_appointment': false,
      };
      final queue = widget.offlineQueue;
      if (queue != null) {
        final now = DateTime.now().toUtc();
        payload['created_at'] = now.toIso8601String();
        await queue.enqueue(OwnerQueuedVehicle(payload: payload, queuedAt: now));
        Map<String, dynamic>? saved;
        if (shareTracking) {
          await queue.waitForRequestSync(_requestId);
          if (!queue.connectionUnavailable && !queue.accessUnavailable) {
            saved = await _savedTrackingTicket(expectedUser);
          }
        }
        await _finishRegistration(queued: true, shareTracking: shareTracking, expectedUser: expectedUser, saved: saved);
        return;
      }
      final exists = await widget.client
          .from('wash_tickets')
          .select('id')
          .eq('wash_id', widget.wash['id'])
          .eq('plate_number', plate)
          .inFilter('status', ['waiting', 'washing', 'ready'])
          .limit(1).timeout(_initialRequestTimeout);
      if (!mounted) return;
      if (exists.isNotEmpty) {
        setState(() => _duplicate = true);
        throw StateError(l10n.text('plate_already_active'));
      }
      await widget.client.from('wash_tickets').insert(payload)
          .timeout(_initialRequestTimeout);
      final saved = shareTracking ? await _savedTrackingTicket(expectedUser) : null;
      await _finishRegistration(queued: false, shareTracking: shareTracking, expectedUser: expectedUser, saved: saved);
    } catch (error) {
      if (widget.offlineQueue != null) {
        if (mounted) {
          if (error is OwnerQueueDuplicate) {
            setState(() => _duplicate = true);
          }
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(l10n.offlineText(error is OwnerQueueDuplicate
                ? 'offline_duplicate_local' : 'offline_save_failed'))),
          );
        }
        return;
      }
      try {
        final saved = await widget.client.from('wash_tickets').select(shareTracking ? 'id,track_token,customer_phone' : 'id')
            .eq('wash_id', widget.wash['id'])
            .eq('client_request_id', _requestId).maybeSingle().timeout(_initialRequestTimeout);
        if (mounted && saved != null) {
          await _finishRegistration(queued: false, shareTracking: shareTracking, expectedUser: expectedUser, saved: saved);
          return;
        }
      } catch (_) {}
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.toString())));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(automaticallyImplyLeading: !_saving, title: Text(context.l10n.text('add_vehicle'))),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : SafeArea(
              child: Column(
                children: [
                  Expanded(
                    child: IgnorePointer(
                      ignoring: _saving,
                      child: SingleChildScrollView(
                      padding: const EdgeInsets.all(16),
                      child: Form(
                        key: _formKey,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                    if (widget.offlineQueue != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: Text(context.l10n.offlineText('offline_privacy_notice')),
                      ),
                    TextFormField(
                      key: const ValueKey('owner_walkin_plate'),
                      controller: _plate,
                      textDirection: TextDirection.ltr,
                      focusNode: _plateFocus, autofocus: true,
                      textCapitalization: TextCapitalization.characters,
                      decoration: InputDecoration(
                        suffixIcon: !cameraPlateSupported ? null : _scanning
                            ? const Padding(padding: EdgeInsets.all(12), child: CircularProgressIndicator(strokeWidth: 2))
                            : IconButton(tooltip: context.l10n.text('scan_plate'),
                                icon: const Icon(Icons.camera_alt_outlined), onPressed: _scanPlate),
                        labelText: '${context.l10n.text('plate_number')} *',
                        errorText: _duplicate
                            ? context.l10n.text('plate_already_active')
                            : null,
                      ),
                      onChanged: _plateChanged,
                      onFieldSubmitted: _lookupPlate,
                      textInputAction: TextInputAction.next,
                      validator: (value) => _required(context, plateKey(value ?? '')),
                    ),
                    if (_plates.isNotEmpty)
                      SingleChildScrollView(scrollDirection: Axis.horizontal, child: Row(children: [
                        for (final plate in _plates)
                          Padding(padding: const EdgeInsetsDirectional.only(end: 6),
                            child: ActionChip(label: Text(plate, textDirection: TextDirection.ltr),
                              onPressed: () => _choosePlate(plate))),
                      ])),
                    if (_fromHistory)
                      Text("${context.l10n.text('last_service')} · ${_serviceName.text} · ${money(parseServiceAmount(_price.text))}",
                        style: Theme.of(context).textTheme.bodyMedium),
                    if (_lookupFailed) TextButton.icon(onPressed:()=>_lookupPlate(_plate.text),icon:const Icon(Icons.refresh),label:Text(context.l10n.text('plate_retry'))),
                    if (_returningVehicle != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text(
                          context.l10n
                              .text('returning_customer')
                              .replaceAll(
                                '{points}',
                                '${_returningVehicle!['loyalty_points'] ?? 0}',
                              )
                              .replaceAll(
                                '{debt}',
                                _returningVehicle!['total_debt'] == null ? '—' : money(_returningVehicle!['total_debt']),
                              ),
                          style: TextStyle(color: Theme.of(context).colorScheme.secondary),
                        ),
                      ),
                    const SizedBox(height: 12),
                    if (_services.length == 1 && _serviceName.text.isEmpty &&
                        _price.text.isEmpty && _carSize == null && !_duplicate)
                      Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(_services.single['name'].toString(), maxLines: 2, overflow: TextOverflow.ellipsis),
                        Wrap(spacing: 6, children: [
                          for (final size in ['sedan','suv','pickup'])
                            ActionChip(
                              key: ValueKey('intake-quick-$size'),
                              label: Text('${context.l10n.text(size)} · ${money(servicePriceForVehicleSize(_services.single, size))}'),
                              onPressed: () => setState(() {
                                _carSize = size;
                                _suggestedSize = false;
                                _selectService(_services.single['name'].toString());
                              }),
                            ),
                        ]),
                      ]),
                    VehicleIdentityField(controller: _brandModel, onSelected: _suggestSize),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      isExpanded: true,
                      key: ValueKey(_carSize),
                      initialValue: _carSize,
                      decoration: InputDecoration(
                        labelText: '${context.l10n.text('car_size')} *',
                        helperText: _suggestedSize ? context.l10n.text('size_suggested') : null,
                      ),
                      items: [
                        DropdownMenuItem(
                          value: 'sedan',
                          child: Text(context.l10n.text('sedan')),
                        ),
                        DropdownMenuItem(
                          value: 'suv',
                          child: Text(context.l10n.text('suv')),
                        ),
                        DropdownMenuItem(
                          value: 'pickup',
                          child: Text(context.l10n.text('pickup')),
                        ),
                      ],
                      onChanged: (value) {
                        setState(() {
                          _carSize = value;
                          _suggestedSize = false;
                        });
                        _selectService(
                          _serviceName.text.isEmpty ? null : _serviceName.text,
                        );
                      },
                      validator: (value) =>
                          value == null ? context.l10n.text('required') : null,
                    ),
                    const SizedBox(height: 12),
                    LayoutBuilder(builder: (context, bounds) {
                      final stacked = bounds.maxWidth < 380 || MediaQuery.textScalerOf(context).scale(14) > 17;
                      final width = stacked ? bounds.maxWidth : (bounds.maxWidth - 10) / 2;
                      return Wrap(spacing: 10, runSpacing: 10, children: [
                        SizedBox(width: width,
                          child: widget.offlineQueue != null &&
                              (_services.isEmpty ||
                               (_serviceName.text.isNotEmpty &&
                                !_services.any((row) => row['name'] == _serviceName.text)))
                              ? TextFormField(
                                  key: const ValueKey('owner_walkin_service'),
                                  controller: _serviceName,
                                  decoration: InputDecoration(
                                    labelText: context.l10n.text('service_package'),
                                    helperText: context.l10n.offlineText('offline_manual_service'),
                                  ),
                                )
                              : DropdownButtonFormField<String>(
                      isExpanded: true,
                            key: ValueKey('package-${_serviceName.text}'),
                            initialValue:
                                _services.any(
                                  (service) =>
                                      service['name'] == _serviceName.text,
                                )
                                ? _serviceName.text
                                : null,
                            decoration: InputDecoration(
                              labelText: context.l10n.text('service_package'),
                            ),
                            items: _services
                                .map(
                                  (service) => DropdownMenuItem<String>(
                                    value: service['name'].toString(),
                                    child: Text(
                                      service['name'].toString(),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                )
                                .toList(),
                            onChanged: (name) => setState(() {
                              _fromHistory = false;
                              _autoValues.remove(_serviceName);
                              _autoValues.remove(_price);
                              _selectService(name);
                            }),
                          ),
                        ),
                        SizedBox(width: width,
                          child: TextFormField(
                            key: const ValueKey('owner_walkin_price'),
                            controller: _price,
                            readOnly: !widget.canEditPrice,
                            onChanged: (_) {
                              setState(() => _fromHistory = false);
                              _autoValues.remove(_price);
                            },
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            decoration: InputDecoration(
                              labelText: context.l10n.text('price'),
                            ),
                            validator: (value) {
                              final amount = parseServiceAmount(value);
                              return amount != null && amount >= 0 && amount<=9999999999.99 &&
                                  (amount*100-(amount*100).round()).abs()<0.00001
                                  ? null : context.l10n.offlineText('offline_invalid_price');
                            },
                          ),
                        ),
                      ]);
                    }),
                    const SizedBox(height: 12),
                    LayoutBuilder(builder: (context, constraints) {
                      final name = TextFormField(key: const ValueKey('owner_walkin_customer_name'), controller: _customerName,
                        decoration: InputDecoration(labelText: context.l10n.text('customer')));
                      final phone = TextFormField(key: const ValueKey('owner_walkin_customer_phone'), controller: _customerPhone,
                        textDirection: TextDirection.ltr,
                        keyboardType: TextInputType.phone,
                        decoration: InputDecoration(labelText: context.l10n.text('phone')));
                      final narrow = !constraints.maxWidth.isFinite || constraints.maxWidth < 260 || MediaQuery.textScalerOf(context).scale(14) > 21;
                      return narrow
                          ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [name, const SizedBox(height: 8), phone])
                          : Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: name), const SizedBox(width: 8), Expanded(child: phone)]);
                    }),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _notes,
                      minLines: 2,
                      maxLines: 4,
                      decoration: InputDecoration(
                        labelText: context.l10n.text('notes_optional'),
                      ),
                    ),
                          ],
                        ),
                      ),
                    ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        FilledButton.icon(
                          onPressed: _saving || _duplicate ? null : () => _save(),
                          icon: _saving ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.check_circle_outline),
                          label: Text(context.l10n.text('add_only')),
                        ),
                        const SizedBox(height: 4),
                        ValueListenableBuilder<TextEditingValue>(
                          valueListenable: _customerPhone,
                          builder: (context, value, _) {
                            final valid = normalizedTrackingPhone(value.text) != null;
                            return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                              OutlinedButton.icon(onPressed: _saving || _duplicate || !valid ? null : () => _save(shareTracking: true),
                                icon: const Icon(Icons.chat), label: Text(context.l10n.text('add_and_tracking_whatsapp'))),
                              if (!valid) Text(context.l10n.text('tracking_phone_needed'), textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodySmall),
                            ]);
                          },
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}


class WashSettingsSheet extends StatefulWidget {
  const WashSettingsSheet({
    super.key,
    required this.client,
    required this.wash,
    required this.onSaved,
    this.canManagePins = true,
  });

  final SupabaseClient client;
  final Map<String, dynamic> wash;
  final VoidCallback onSaved;
  final bool canManagePins;

  @override
  State<WashSettingsSheet> createState() => _WashSettingsSheetState();
}

class _WashSettingsSheetState extends State<WashSettingsSheet> {
  late final _name = TextEditingController(
    text: widget.wash['name']?.toString(),
  );
  late final _phone = TextEditingController(
    text: widget.wash['phone']?.toString(),
  );
  late final _city = TextEditingController(
    text: widget.wash['city']?.toString(),
  );
  late final _address = TextEditingController(
    text: widget.wash['address']?.toString(),
  );
  final _hours=TextEditingController(),_capacity=TextEditingController(),_duration=TextEditingController();
  late final _ownerPin = TextEditingController();
  late final _staffPin = TextEditingController();
  bool _pinsLoading = false;
  Object? _pinsLoadError;
  late final Map<String, dynamic> _staffPermissions = _readStaffPermissions(
    widget.wash['staff_perms'],
  );
  late final _readyMsg = TextEditingController(
    text: widget.wash['custom_ready_msg']?.toString(),
  );
  late final _debtMsg = TextEditingController(
    text: widget.wash['custom_debt_msg']?.toString(),
  );
  late final _loyaltyTarget = TextEditingController(
    text: widget.wash['loyalty_target']?.toString(),
  );
  late final _loyaltyOffer = TextEditingController(
    text: widget.wash['loyalty_offer']?.toString(),
  );
  bool _saving = false;
  bool _capturingLocation = false;
  bool _open = true;
  bool _busy = false;
  String? _logoUrl;
  String? _savedLogoUrl;
  Uint8List? _pendingLogoBytes;
  String? _pendingLogoExtension;
  double? _latitude;
  double? _longitude;

  @override
  void initState() {
    super.initState();
    _open = widget.wash['is_open'] == true;
    _busy = widget.wash['is_busy'] == true;
    _logoUrl = widget.wash['logo_url']?.toString();
    _savedLogoUrl = _logoUrl;
    _latitude = widget.wash['latitude'] == null
        ? null
        : asDouble(widget.wash['latitude']);
    _longitude = widget.wash['longitude'] == null
        ? null
        : asDouble(widget.wash['longitude']);
    if (widget.canManagePins) {
      _pinsLoading = true;
      unawaited(_loadPins());
    }
  }

  Future<void> _loadPins() async {
    try {
      final result = await widget.client
          .rpc('get_wash_pins', params: {'p_wash_id': widget.wash['id']})
          .timeout(_initialRequestTimeout);
      if (result is! List || result.isEmpty || result.first is! Map) {
        throw StateError('Wash PINs were not returned.');
      }
      final schedule=await widget.client.from('washes').select(ownerScheduleSelectColumns)
        .eq('id',widget.wash['id']).single().timeout(_initialRequestTimeout);
      if(!mounted)return;
      _hours.text=schedule['working_hours']?.toString()??'';
      _capacity.text=schedule['slot_capacity']?.toString()??'';
      _duration.text=schedule['slot_minutes']?.toString()??'';
      final row = Map<String, dynamic>.from(result.first as Map);
      if (!mounted) return;
      setState(() {
        _ownerPin.text = row['owner_pin']?.toString() ?? '';
        _staffPin.text = row['staff_pin']?.toString() ?? '';
        _pinsLoading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _pinsLoading = false;
        _pinsLoadError = error;
      });
    }
  }

  @override
  void dispose() {
    for (final controller in [
      _name,
      _phone,
      _city,
      _address,
      _hours,_capacity,_duration,
      _ownerPin,
      _staffPin,
      _readyMsg,
      _debtMsg,
      _loyaltyTarget,
      _loyaltyOffer,
    ]) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (widget.canManagePins &&
        (_pinsLoading || _pinsLoadError != null)) {
      return;
    }
    final l10n = context.l10n;
    setState(() => _saving = true);
    if(widget.canManagePins && (_duration.text.trim().isNotEmpty || _capacity.text.trim().isNotEmpty)){
      final d=int.tryParse(_duration.text.trim())??0,c=int.tryParse(_capacity.text.trim())??0;
      final h=_hours.text.trim();
      if(d<5||d>480||c<1||c>100||!RegExp(r'^([01]\d|2[0-3]):[0-5]\d-([01]\d|2[0-3]):[0-5]\d$').hasMatch(h)||
        int.parse(h.substring(6,8))*60+int.parse(h.substring(9))-int.parse(h.substring(0,2))*60-int.parse(h.substring(3,5))<d){
        setState(()=>_saving=false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text("${l10n.text('hours')} 09:00-18:00 · ${l10n.text('slot_minutes')} 5–480 · ${l10n.text('capacity')} 1–100")));
        return;
      }
    }
    String? uploadedLogoPath;
    var databaseUpdated = false;
    final oldLogoUrl = _savedLogoUrl;
    try {
      String? newLogoUrl;
      final logoBytes = _pendingLogoBytes;
      if (logoBytes != null) {
        final extension = _pendingLogoExtension ?? 'jpg';
        uploadedLogoPath =
            '${widget.wash['id']}/${DateTime.now().millisecondsSinceEpoch}.$extension';
        await widget.client.storage
            .from('wash-logos')
            .uploadBinary(
              uploadedLogoPath,
              logoBytes,
              fileOptions: FileOptions(
                upsert: true,
                contentType: 'image/$extension',
              ),
            );
        newLogoUrl = widget.client.storage
            .from('wash-logos')
            .getPublicUrl(uploadedLogoPath);
      }
      final changes = <String, dynamic>{
        'name': _name.text.trim(),
        'phone': _phone.text.trim(),
        'city': _city.text.trim(),
        'address': _address.text.trim(),
        'latitude': _latitude,
        'longitude': _longitude,
        'is_open': _open,
        'is_busy': _busy,
        'staff_perms': _staffPermissions,
        'custom_ready_msg': _readyMsg.text,
        'custom_debt_msg': _debtMsg.text,
        'loyalty_target': int.tryParse(_loyaltyTarget.text),
        'loyalty_offer': _loyaltyOffer.text.trim(),
      };
      if (newLogoUrl != null) changes['logo_url'] = newLogoUrl;
      if(widget.canManagePins) { changes.addAll({'working_hours':_hours.text.trim(),
        'slot_minutes':int.tryParse(_duration.text.trim()),'slot_capacity':int.tryParse(_capacity.text.trim())}); }
      if(widget.canManagePins){
        await widget.client.rpc('save_wash_profile',params:{
          'p_wash_id':widget.wash['id'],'p_fields':changes,
          'p_owner_pin':_ownerPin.text.trim(),'p_staff_pin':_staffPin.text.trim(),
        });
      } else {
        changes.remove('staff_perms');
        await widget.client.from('washes').update(changes).eq('id',widget.wash['id']).select('id').single();
      }
      databaseUpdated = true;
      if (newLogoUrl != null && mounted) {
        setState(() {
          _logoUrl = newLogoUrl;
          _savedLogoUrl = newLogoUrl;
          _pendingLogoBytes = null;
          _pendingLogoExtension = null;
        });
      }
      widget.onSaved();
      var saveMessage = l10n.text('settings_saved');
      if (uploadedLogoPath != null) {
        final oldLogoPath = publicStorageObjectPath(oldLogoUrl, 'wash-logos');
        if (oldLogoPath != null && oldLogoPath != uploadedLogoPath) {
          try {
            await widget.client.storage.from('wash-logos').remove([
              oldLogoPath,
            ]);
          } catch (error) {
            if (mounted) {
              saveMessage = l10n
                  .text('old_logo_delete_failed')
                  .replaceAll('{error}', error.toString());
            } else {
              debugPrint('Previous wash logo could not be removed: $error');
            }
          }
        }
      }
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(saveMessage)));
      }
    } catch (error) {
      var message = error.toString();
      if (!databaseUpdated && uploadedLogoPath != null && error is PostgrestException) {
        try {
          await widget.client.storage.from('wash-logos').remove([
            uploadedLogoPath,
          ]);
        } catch (cleanupError) {
          final cleanupMessage = mounted
              ? l10n
                    .text('logo_cleanup_failed')
                    .replaceAll('{error}', cleanupError.toString())
              : 'New logo cleanup failed: $cleanupError';
          message = '$message\n$cleanupMessage';
          debugPrint(cleanupMessage);
        }
      }
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(message)));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _captureAndSaveLocation() async {
    setState(() => _capturingLocation = true);
    try {
      final position = await _captureWashPosition(context.l10n);
      await widget.client
          .from('washes')
          .update({
            'latitude': position.latitude,
            'longitude': position.longitude,
          })
          .eq('id', widget.wash['id'])
          .timeout(_initialRequestTimeout);
      if (!mounted) return;
      setState(() {
        _latitude = position.latitude;
        _longitude = position.longitude;
      });
      widget.onSaved();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.text('coordinates_saved'))),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.toString())));
      }
    } finally {
      if (mounted) setState(() => _capturingLocation = false);
    }
  }

  Future<void> _uploadLogo() async {
    try {
      final file = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 512,
        maxHeight: 512,
        imageQuality: 80,
      );
      if (file == null) return;
      final Uint8List bytes = await file.readAsBytes();
      final extension = file.name.contains('.')
          ? file.name.split('.').last.toLowerCase()
          : 'jpg';
      if (!mounted) return;
      setState(() {
        _pendingLogoBytes = bytes;
        _pendingLogoExtension = extension;
      });
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.toString())));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(
        20,
        12,
        20,
        20 + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * .88,
        child: Column(
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    context.l10n.text('wash_settings'),
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                IconButton(
                  onPressed: _uploadLogo,
                  tooltip: context.l10n.text('upload_logo'),
                  icon: const Icon(Icons.add_a_photo_outlined),
                ),
              ],
            ),
            _pendingLogoBytes == null
                ? WashLogo(url: _logoUrl, size: 72)
                : ClipRRect(
                    borderRadius: BorderRadius.circular(72 * .24),
                    child: Image.memory(
                      _pendingLogoBytes!,
                      width: 72,
                      height: 54,
                      fit: BoxFit.cover,
                    ),
                  ),
            const SizedBox(height: 12),
            Expanded(
              child: ListView(
                children: [
                  _settingField(_name, context.l10n.text('wash_name')),
                  _settingField(
                    _phone,
                    context.l10n.text('wash_phone'),
                    keyboard: TextInputType.phone,
                  ),
                  _settingField(_city, context.l10n.text('city')),
                  _settingField(_address, context.l10n.text('address')),
                  if(widget.canManagePins&&!_pinsLoading&&_pinsLoadError==null)...[
                    Text(context.l10n.text('schedule_hint')),
                    const SizedBox(height:12),
                    _settingField(_hours,context.l10n.text('hours'),hint:'09:00-18:00'),
                    _settingField(_duration,context.l10n.text('slot_minutes'),keyboard:TextInputType.number),
                    _settingField(_capacity,context.l10n.text('capacity'),keyboard:TextInputType.number),
                  ],
                  if (widget.canManagePins && _pinsLoading)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 12),
                      child: Center(child: CircularProgressIndicator()),
                    )
                  else if (widget.canManagePins && _pinsLoadError != null)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(context.l10n.text('operation_error')),
                      trailing: TextButton(
                        onPressed: () {
                          setState(() {
                            _pinsLoading = true;
                            _pinsLoadError = null;
                          });
                          unawaited(_loadPins());
                        },
                        child: Text(context.l10n.text('retry')),
                      ),
                    )
                  else if (widget.canManagePins) ...[
                    _settingField(
                      _ownerPin,
                      context.l10n.text('owner_pin'),
                      obscureText: true,
                    ),
                    _settingField(
                      _staffPin,
                      context.l10n.text('staff_pin'),
                      obscureText: true,
                    ),
                  ],
                  OutlinedButton.icon(
                    onPressed: _capturingLocation || _saving
                        ? null
                        : _captureAndSaveLocation,
                    icon: _capturingLocation
                        ? const SizedBox.square(
                            dimension: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.my_location),
                    label: Text(context.l10n.text('save_coordinates')),
                  ),
                  if (_latitude != null && _longitude != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Text(
                        context.l10n
                            .text('location')
                            .replaceAll(
                              '{coordinates}',
                              '${_latitude!.toStringAsFixed(6)}, '
                                  '${_longitude!.toStringAsFixed(6)}',
                            ),
                      ),
                    ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(context.l10n.text('open')),
                    value: _open,
                    onChanged: (value) => setState(() => _open = value),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(context.l10n.text('busy')),
                    value: _busy,
                    onChanged: (value) => setState(() => _busy = value),
                  ),
                  ExpansionTile(
                    key: const ValueKey('staff-permissions'),
                    initiallyExpanded: false,
                    tilePadding: EdgeInsets.zero,
                    childrenPadding: EdgeInsets.zero,
                    title: Text(
                      context.l10n.text('staff_permissions'),
                      style: Theme.of(context).textTheme.titleSmall,
                    ),
                    children: [
                      if (_staffPermissions.isEmpty)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: Text(context.l10n.text('staff_permissions_empty')),
                        ),
                      ..._staffPermissions.entries.map(
                        (permission) => SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(_staffPermissionLabel(context, permission.key)),
                          value: permission.value == true,
                          onChanged: (value) => setState(
                            () => _staffPermissions[permission.key] = value,
                          ),
                        ),
                      ),
                    ],
                  ),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        flex: 1,
                        child: _settingField(
                          _loyaltyTarget,
                          context.l10n.text('required_washes'),
                          keyboard: TextInputType.number,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        flex: 2,
                        child: _settingField(
                          _loyaltyOffer,
                          context.l10n.text('reward_description'),
                        ),
                      ),
                    ],
                  ),
                  _settingField(
                    _readyMsg,
                    context.l10n.text('ready_whatsapp_template'),
                    hint: context.l10n.text('whatsapp_template_hint'),
                    maxLines: 3,
                  ),
                  _settingField(
                    _debtMsg,
                    context.l10n.text('debt_whatsapp_template'),
                    hint: context.l10n.text('whatsapp_template_hint'),
                    maxLines: 3,
                  ),
                  ServicePackageEditor(
                    client: widget.client,
                    washId: widget.wash['id'],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            FilledButton(
              onPressed: _saving ||
                      _capturingLocation ||
                      (widget.canManagePins &&
                          (_pinsLoading || _pinsLoadError != null))
                  ? null
                  : _save,
              child: _saving
                  ? const CircularProgressIndicator()
                  : Text(context.l10n.text('save_settings')),
            ),
          ],
        ),
      ),
    );
  }
}

Map<String, dynamic> _readStaffPermissions(Object? value) {
  if (value == null) return {};
  if (value is Map) return Map<String, dynamic>.from(value);
  throw const FormatException('staff_perms must be a JSON object.');
}

String _staffPermissionLabel(BuildContext context, String key) {
  return switch (key) {
    'can_delete' => context.l10n.text('staff_permission_can_delete'),
    'can_discount' => context.l10n.text('staff_permission_can_discount'),
    'can_view_cash' => context.l10n.text('staff_permission_can_view_cash'),
    _ => key.replaceAll('_', ' '),
  };
}

Widget _settingField(
  TextEditingController controller,
  String label, {
  String? hint,
  int maxLines = 1,
  TextInputType? keyboard,
  bool obscureText = false,
}) => Padding(
  padding: const EdgeInsets.only(bottom: 10),
  child: TextField(
    controller: controller,
    maxLines: maxLines,
    keyboardType: keyboard,
    obscureText: obscureText,
    decoration: InputDecoration(labelText: label, hintText: hint),
  ),
);

double? parseServiceAmount(String? raw) {
  var text = (raw ?? '').trim().replaceAll(',', '.').replaceAll('٫', '.');
  for (var digit = 0; digit < 10; digit++) {
    text = text.replaceAll(String.fromCharCode(0x0660 + digit), '$digit')
        .replaceAll(String.fromCharCode(0x06f0 + digit), '$digit');
  }
  final value = double.tryParse(text);
  return value != null && value.isFinite && value >= 0 ? value : null;
}

class _ServicePricingDialog extends StatefulWidget {
  const _ServicePricingDialog({required this.washId, required this.service});

  final Object washId;
  final Map<String, dynamic>? service;

  @override
  State<_ServicePricingDialog> createState() => _ServicePricingDialogState();
}

class _ServicePricingDialogState extends State<_ServicePricingDialog> {
  final _formKey = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.service?['name']?.toString());
  late final _sedan = TextEditingController(text: (widget.service?['price_sedan'] ?? widget.service?['price'])?.toString());
  late final _suv = TextEditingController(text: (widget.service?['price_suv'] ?? widget.service?['price'])?.toString());
  late final _pickup = TextEditingController(text: (widget.service?['price_pickup'] ?? widget.service?['price'])?.toString());
  late final _fee = TextEditingController(text: widget.service?['pickup_delivery_fee']?.toString() ?? '0');
  late final _discount = TextEditingController(text: widget.service?['discount_percent']?.toString() ?? '0');

  @override
  void dispose() {
    for (final controller in [_name, _sedan, _suv, _pickup, _fee, _discount]) {
      controller.dispose();
    }
    super.dispose();
  }

  void _submit() {
    if (!_formKey.currentState!.validate()) return;
    final sedanPrice = parseServiceAmount(_sedan.text)!;
    final discountPercent = parseServiceAmount(_discount.text)!;
    final service = widget.service;
    Navigator.pop(context, <String, dynamic>{
      'wash_id': widget.washId,
      'name': _name.text.trim(),
      'price': sedanPrice,
      'price_sedan': sedanPrice,
      'price_suv': parseServiceAmount(_suv.text)!,
      'price_pickup': parseServiceAmount(_pickup.text)!,
      'pickup_delivery_fee': parseServiceAmount(_fee.text)!,
      if (service == null || service.containsKey('discount_percent') || discountPercent > 0)
        'discount_percent': discountPercent,
    });
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(context.l10n.text(widget.service == null ? 'add_wash_service' : 'edit_wash_service')),
    content: SingleChildScrollView(
      child: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextFormField(
              controller: _name,
              decoration: InputDecoration(labelText: context.l10n.text('service_name')),
              validator: (value) => value == null || value.trim().isEmpty
                  ? context.l10n.text('service_name_required') : null,
            ),
            for (final entry in [
              (context.l10n.text('sedan'), _sedan),
              (context.l10n.text('suv'), _suv),
              (context.l10n.text('pickup'), _pickup),
              (context.l10n.text('pickup_delivery_fee'), _fee),
            ])
              TextFormField(
                controller: entry.$2,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(labelText: entry.$1),
                validator: (value) => parseServiceAmount(value) == null
                    ? context.l10n.text('service_price_invalid') : null,
              ),
            TextFormField(
              controller: _discount,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(labelText: context.l10n.text('discount_percentage')),
              validator: (value) {
                final percent = parseServiceAmount(value);
                if (percent == null || percent > 100 ||
                    (percent * 100 - (percent * 100).roundToDouble()).abs() > 1e-8) {
                  return context.l10n.text('discount_percentage_invalid');
                }
                return null;
              },
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text(context.l10n.text('cancel'))),
      FilledButton(onPressed: _submit, child: Text(context.l10n.text('save'))),
    ],
  );
}

class ServicePackageEditor extends StatefulWidget {
  const ServicePackageEditor({
    super.key,
    required this.client,
    required this.washId,
  });

  final SupabaseClient client;
  final Object washId;

  @override
  State<ServicePackageEditor> createState() => _ServicePackageEditorState();
}

class _ServicePackageEditorState extends State<ServicePackageEditor> {
  late Future<List<Map<String, dynamic>>> _services = _load();

  Future<List<Map<String, dynamic>>> _load() async {
    final rows = await widget.client
        .from('wash_services')
        .select()
        .eq('wash_id', widget.washId)
        .timeout(_initialRequestTimeout);
    return rows;
  }

  Future<void> _edit([Map<String, dynamic>? service]) async {
    final data = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => _ServicePricingDialog(washId: widget.washId, service: service),
    );
    if (!mounted || data == null) return;
    try {
      if (service == null) {
        await widget.client.from('wash_services').insert(data);
      } else {
        await widget.client.from('wash_services').update(data).eq('id', service['id']);
      }
      if (mounted) setState(() { _services = _load(); });
    } catch (error) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.toString())));
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      OutlinedButton(
        key: const ValueKey('add-service-heading'),
        onPressed: () => _edit(),
        style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
        child: Row(
          children: [
            Expanded(child: Text(context.l10n.text('services_package_prices'))),
            const SizedBox(width: 8),
            const Icon(Icons.add),
          ],
        ),
      ),
      ExpansionTile(
        tilePadding: EdgeInsets.zero,
        title: Text(context.l10n.text('existing_services')),
        children: [
      FutureBuilder<List<Map<String, dynamic>>>(
        future: _services,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return ListTile(
              title: Text(snapshot.error.toString()),
              trailing: IconButton(
                onPressed: () => setState(() { _services = _load(); }),
                icon: const Icon(Icons.refresh),
              ),
            );
          }
          if (!snapshot.hasData) {
            return const Padding(
              padding: EdgeInsets.all(10),
              child: CircularProgressIndicator(),
            );
          }
          return Column(
            children: [
              for (final service in snapshot.data!)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    service['name']?.toString() ?? context.l10n.text('service'),
                  ),
                  subtitle: Text(
                    [
                      '${context.l10n.text('sedan')} ${money(service['price_sedan'] ?? service['price'])} · '
                          '${context.l10n.text('suv')} ${money(service['price_suv'] ?? service['price'])} · '
                          '${context.l10n.text('pickup')} ${money(service['price_pickup'] ?? service['price'])}',
                      if (asDouble(service['discount_percent']) > 0)
                        context.l10n
                            .text('discount_offer')
                            .replaceAll(
                              '{percent}',
                              percentageText(service['discount_percent']),
                            ),
                    ].join('\n'),
                  ),
                  trailing: IconButton(
                    onPressed: () => _edit(service),
                    icon: const Icon(Icons.edit_outlined),
                  ),
                ),
            ],
          );
        },
      ),
        ],
      ),
    ],
  );
}

// Match the server's Turkish business day regardless of browser location.
const _turkeyOffset = Duration(hours: 3);
DateTime _reportDayStart(DateTime date) {
  final d = date.toUtc().add(_turkeyOffset);
  return DateTime.utc(d.year,d.month,d.day).subtract(_turkeyOffset);
}
DateTime _reportMonthStart(DateTime date) {
  final d = date.toUtc().add(_turkeyOffset);
  return DateTime.utc(d.year,d.month).subtract(_turkeyOffset);
}
DateTime _nextReportDay(DateTime start) => start.add(const Duration(days:1));
DateTime _nextReportMonth(DateTime start) {
  final d = start.toUtc().add(_turkeyOffset);
  return DateTime.utc(d.year,d.month+1).subtract(_turkeyOffset);
}

class CashReportSummary {
  const CashReportSummary({
    required this.sales,
    required this.cash,
    required this.card,
    required this.collected,
    required this.unpaidDebt,
    required this.expenses,
    required this.carsCount,
  });

  final double sales;
  final double cash;
  final double card;
  final double collected;
  final double unpaidDebt;
  final double expenses;
  final int carsCount;

  double get net => ((collected * 100).round() - (expenses * 100).round()) / 100;

  factory CashReportSummary.fromRows({
    required List<Map<String, dynamic>> tickets,
    required List<Map<String, dynamic>> expenses,
    required DateTime start,
    required DateTime end,
  }) {
    bool inRange(Object? value) {
      final date = dateTime(value);
      return date != null && !date.isBefore(start) && date.isBefore(end);
    }

    var sales = 0, cash = 0, card = 0, unpaidDebt = 0;
    var carsCount = 0;
    for (final ticket in tickets) {
      final price = (asDouble(ticket['price']) * 100).round();
      final completed = ticket['completed_at'] ?? ticket['created_at'];
      final settlement = dateTime(ticket['debt_collected_at']);
      if (inRange(completed)) {
        if (ticket['payment_method'] != 'free_loyalty') sales += price;
        carsCount++;
        if ((ticket['payment_method'] == 'debt' && ticket['payment_status'] != 'paid') || (settlement != null && !settlement.isBefore(end))) {
          unpaidDebt += price;
        }
      }
      if (!inRange(settlement ?? completed) || ticket['payment_status'] == 'unpaid') continue;
      if (ticket['payment_method'] == 'cash') cash += price;
      if (ticket['payment_method'] == 'card') card += price;
    }

    final totalExpenses = expenses
        .where((row) => inRange(row['created_at']))
        .fold(0, (sum, row) => sum + (asDouble(row['amount'])*100).round());
    return CashReportSummary(
      sales: sales / 100,
      cash: cash / 100,
      card: card / 100,
      collected: (cash + card) / 100,
      unpaidDebt: unpaidDebt / 100,
      expenses: totalExpenses / 100,
      carsCount: carsCount,
    );
  }
}

class CashReportsTab extends StatefulWidget {
  const CashReportsTab({super.key, required this.client, required this.wash, required this.canManageCash, required this.visible});

  final SupabaseClient client;
  final Map<String, dynamic> wash;
  final bool canManageCash;
  final bool visible;

  @override
  State<CashReportsTab> createState() => _CashReportsTabState();
}

class _CashReportsTabState extends State<CashReportsTab> {
  int _tab = 0;
  bool _exporting = false;
  Future<void> _export() async {
    final client = widget.client;
    final account = client.auth.currentUser?.id;
    final washId = widget.wash['id'];
    bool current() => mounted && widget.canManageCash && widget.visible &&
        widget.wash['id'] == washId && widget.wash['owner_id'] == account &&
        client.auth.currentUser?.id == account;
    if (account == null || !current() || _exporting) return;
    final l10n = context.l10n;
    final confirm = await showDialog<bool>(context:context,builder:(dialog)=>AlertDialog(
      scrollable:true, title:const Text('Excel'), content:Text(l10n.text('excel_private')),
      actions:[
        TextButton(onPressed:()=>Navigator.pop(dialog), child:Text(l10n.text('cancel'))),
        FilledButton.icon(onPressed:()=>Navigator.pop(dialog,true),icon:const Icon(Icons.download),label:const Text('Excel')),
      ],
    ));
    if (confirm != true || !current()) return;
    setState(()=>_exporting=true);
    try {
      final vehicles=await fetchAllPages((start,end) async {
        if (!current()) throw StateError('Account changed');
        return await client.from('vehicles')
          .select('plate_number,customer_name,customer_phone,car_brand,car_model,total_debt')
          .eq('wash_id',washId).order('id').range(start,end).timeout(_initialRequestTimeout);
      });
      if (!current()) return;
      final tickets = await _loadTickets();
      if (!current()) return;
      final costs = await _loadExpenses();
      if (current()) downloadExcel(ownerWorkbook(l10n,vehicles,tickets,costs));
    } catch (_) {
      if (mounted && current()) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(l10n.text('sub_action_failed'))));
      }
    } finally {
      if (mounted) setState(()=>_exporting=false);
    }
  }
  bool _isClosing = false;
  bool? _closingDayColumnAvailable;
  late Future<List<Map<String, dynamic>>> _tickets = _loadTickets();
  late Future<List<Map<String, dynamic>>> _expenses = _loadExpenses();

  Future<List<Map<String, dynamic>>> _loadTickets() =>
      fetchAllPages((start, end) async {
        final rows = await widget.client
            .from('wash_tickets')
            .select()
            .eq('wash_id', widget.wash['id'])
            .eq('status', 'delivered')
            .order('completed_at', ascending: false)
            .order('id')
            .range(start, end)
            .timeout(_initialRequestTimeout);
        return rows.cast<Map<String, dynamic>>();
      });

  Future<List<Map<String, dynamic>>> _loadExpenses() =>
      !widget.canManageCash ? Future.value([]) : fetchAllPages((start, end) async {
        final rows = await widget.client
            .from('expenses')
            .select()
            .eq('wash_id', widget.wash['id'])
            .order('created_at', ascending: false)
            .order('id')
            .range(start, end)
            .timeout(_initialRequestTimeout);
        return rows.cast<Map<String, dynamic>>();
      });

  Future<void> _refresh() async {
    setState(() {
      _tickets = _loadTickets();
      _expenses = _loadExpenses();
    });
  }

  @override
  void didUpdateWidget(covariant CashReportsTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.visible && (!oldWidget.visible || oldWidget.wash['id'] != widget.wash['id'] || oldWidget.canManageCash != widget.canManageCash)) {
      _tickets = _loadTickets();
      _expenses = _loadExpenses();
    }
  }

  @override
  Widget build(BuildContext context) => !widget.visible ? const SizedBox.shrink() : Column(children: [
    Material(color: Theme.of(context).colorScheme.surface, child: Row(children: [
      _cashTab(context.l10n.text('cash_overview'), Icons.dashboard_outlined, 0),
      if (widget.canManageCash) _cashTab(context.l10n.text('expenses'), Icons.receipt_long_outlined, 1),
      _cashTab(context.l10n.text('unpaid_debts'), Icons.account_balance_wallet_outlined, 2),
    ])),
    Expanded(child: PanelMotion(index: _tab, child: IndexedStack(index: _tab, children: [_washedCars(), _expensesView(), _debtsView()]))),
    if (widget.canManageCash) _closeDayBar(),
  ]);

  Widget _cashTab(String title, IconData icon, int index) => Expanded(child: InkWell(
    key: ValueKey('cash-tab-$index'),
    onTap: () => setState(() => _tab = index),
    child: Container(
      padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 4),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: _tab == index ? Theme.of(context).colorScheme.primary : Colors.transparent, width: 2))),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: 20, color: _tab == index ? Theme.of(context).colorScheme.primary : Theme.of(context).colorScheme.onSurfaceVariant),
        const SizedBox(height: 4),
        Text(title, maxLines: 2, textAlign: TextAlign.center, overflow: TextOverflow.ellipsis, style: TextStyle(color: _tab == index ? Theme.of(context).colorScheme.primary : Theme.of(context).colorScheme.onSurfaceVariant, fontSize: 12, fontWeight: FontWeight.w700)),
      ]),
    ),
  ));

  Widget _closeDayBar() => FutureBuilder<List<Map<String, dynamic>>>(
    future: _tickets,
    builder: (context, tickets) => FutureBuilder<List<Map<String, dynamic>>>(
      future: _expenses,
      builder: (context, expenses) {
        final ready = tickets.connectionState == ConnectionState.done && tickets.hasData && !tickets.hasError && expenses.connectionState == ConnectionState.done && expenses.hasData && !expenses.hasError;
        return Material(color: Theme.of(context).colorScheme.surface, child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
          child: SizedBox(width: double.infinity, child: FilledButton.icon(
            onPressed: ready && !_isClosing ? () => _closeDay() : null,
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
            icon: _isClosing ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.lock_clock),
            label: Text(context.l10n.text('close_day')),
          )),
        ));
      },
    ),
  );

  Widget _washedCars() => FutureBuilder<List<Map<String, dynamic>>>(
    future: _tickets,
    builder: (context, snapshot) {
      if (snapshot.hasError) return _dataError(snapshot.error!, _refresh);
      if (!snapshot.hasData) {
        return const Center(child: CircularProgressIndicator());
      }
      return FutureBuilder<List<Map<String, dynamic>>>(
        future: _expenses,
        builder: (context, expenseSnapshot) {
          if (expenseSnapshot.hasError) {
            return _dataError(expenseSnapshot.error!, _refresh);
          }
          if (!expenseSnapshot.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          return _washedCarsContent(
            context,
            snapshot.data!,
            expenseSnapshot.data!,
          );
        },
      );
    },
  );

  Widget _washedCarsContent(
    BuildContext context,
    List<Map<String, dynamic>> rows,
    List<Map<String, dynamic>> expenses,
  ) {
    final now = DateTime.now();
    final todayStart = _reportDayStart(now);
    final todayEnd = _nextReportDay(todayStart);
    final monthStart = _reportMonthStart(now);
    final monthEnd = _nextReportMonth(monthStart);
    final today = CashReportSummary.fromRows(
      tickets: rows,
      expenses: expenses,
      start: todayStart,
      end: todayEnd,
    );
    final weekStart = todayStart.subtract(Duration(days: todayStart.add(_turkeyOffset).weekday - 1));
    final week = CashReportSummary.fromRows(
      tickets: rows, expenses: expenses, start: weekStart,
      end: weekStart.add(const Duration(days: 7)),
    );
    final month = CashReportSummary.fromRows(
      tickets: rows,
      expenses: expenses,
      start: monthStart,
      end: monthEnd,
    );
    return RefreshIndicator(
      onRefresh: _refresh,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _todayCashCard(context, today),
          StagePerformanceCard(tickets: rows.where((ticket) {
            final end = dateTime(ticket['completed_at']);
            return end != null && !end.isBefore(todayStart) && end.isBefore(todayEnd);
          }).toList()),
          _summaryCard(context, context.l10n.text('this_week'), week),
          _summaryCard(context, context.l10n.text('this_month'), month),
          if (supportsExcel && widget.canManageCash)
            OutlinedButton.icon(
              onPressed: _exporting ? null : _export,
              icon: _exporting ? const SizedBox.square(dimension:18, child:CircularProgressIndicator(strokeWidth:2))
                  : const Icon(Icons.download),
              label: const Text('Excel (.xlsx)'),
            ),
          const SizedBox(height: 14),
          Text(context.l10n.text('washed_cars'), style: Theme.of(context).textTheme.titleMedium),
          for (final ticket in rows)
            ExpansionTile(
              leading: const Icon(Icons.local_car_wash_outlined),
              title: Text('${ticket['plate_number'] ?? '—'} · ${ticketServiceLabel(ticket)}'),
              subtitle: Text(
                '${shortDate(ticket['completed_at'] ?? ticket['created_at'])} · '
                '${paymentMethodLabel(context.l10n, ticket['payment_method'])} · ${money(ticket['price'])}',
              ),
              children: [
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: TicketStageTimeline(ticket: ticket),
                ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _expensesView() => FutureBuilder<List<Map<String, dynamic>>>(
    future: _expenses,
    builder: (context, snapshot) {
      if (snapshot.hasError) return _dataError(snapshot.error!, _refresh);
      if (!snapshot.hasData) {
        return const Center(child: CircularProgressIndicator());
      }
      final expenses = snapshot.data!;
      return Column(
        children: [
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: FilledButton.icon(
                onPressed: widget.canManageCash ? _addExpense : null,
                icon: const Icon(Icons.add),
                label: Text(context.l10n.text('add_expense')),
              ),
            ),
          ),
          Expanded(
            child: ListView(
              children: [
                for (final expense in expenses)
                  ListTile(
                    leading: const Icon(Icons.receipt_long_outlined),
                    title: Text(
                      expense['title']?.toString() ??
                          context.l10n.text('expense'),
                    ),
                    subtitle: Text(shortDate(expense['created_at'])),
                    trailing: Text(money(expense['amount'])),
                  ),
              ],
            ),
          ),
        ],
      );
    },
  );

  Widget _debtsView() => FutureBuilder<List<Map<String, dynamic>>>(
    future: _tickets,
    builder: (context, snapshot) {
      if (snapshot.hasError) return _dataError(snapshot.error!, _refresh);
      if (!snapshot.hasData) {
        return const Center(child: CircularProgressIndicator());
      }
      final debts = snapshot.data!
          .where((row) => row['payment_method'] == 'debt' && row['payment_status'] != 'paid')
          .toList();
      return ListView(
        padding: const EdgeInsets.all(12),
        children: [
          if (debts.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 64),
              child: Center(child: Text(context.l10n.text('no_unpaid_debts'))),
            ),
          for (final ticket in debts)
            Card(
              color: dashboardDebtRed,
              child: ListTile(
                textColor: Colors.white,
                iconColor: Colors.white,
                title: Text(
                  '${ticket['plate_number'] ?? '—'} · '
                  '${ticket['customer_name'] ?? context.l10n.text('customer')}',
                ),
                subtitle: Text(
                  '${context.l10n.text('visit_date').replaceAll('{date}', shortDate(ticket['completed_at'] ?? ticket['created_at']))}\n${ticketServiceLabel(ticket)}',
                ),
                isThreeLine: true,
                trailing: PopupMenuButton<String>(
                  tooltip: context.l10n.text('debt_actions'),
                  onSelected: (action) {
                    if (action == 'settle') _settleDebt(ticket);
                    if (action == 'whatsapp') _sendDebtReminder(ticket);
                  },
                  itemBuilder: (context) => [
                    if (widget.canManageCash) PopupMenuItem(
                      value: 'settle',
                      child: Text(context.l10n.text('settle_debt')),
                    ),
                    PopupMenuItem(
                      value: 'whatsapp',
                      child: Text(context.l10n.text('whatsapp_reminder')),
                    ),
                  ],
                ),
                leading: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      money(ticket['price']),
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const Icon(Icons.account_balance_wallet_outlined, size: 16),
                  ],
                ),
              ),
            ),
        ],
      );
    },
  );

  Widget _todayCashCard(BuildContext context, CashReportSummary summary) => Card(
    child: Padding(padding: const EdgeInsets.all(12), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(context.l10n.text('today'), style: Theme.of(context).textTheme.titleMedium),
      Text(context.l10n.text('cars_count').replaceAll('{count}', '${summary.carsCount}'), style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
      const SizedBox(height: 10),
      LayoutBuilder(builder: (context, constraints) {
        final width = constraints.maxWidth < 220 ? constraints.maxWidth : (constraints.maxWidth - 8) / 2;
        return Wrap(spacing: 8, runSpacing: 8, children: [
          _cashMetric(context, width, 'total_sales', summary.sales),
          _cashMetric(context, width, 'collected', summary.collected),
          if (widget.canManageCash) _cashMetric(context, width, 'total_expenses', summary.expenses, onTap: () => setState(() => _tab = 1)),
          _cashMetric(context, width, 'unpaid_debt', summary.unpaidDebt, onTap: () => setState(() => _tab = 2)),
          if (widget.canManageCash) _cashMetric(context, constraints.maxWidth, 'net', summary.net, emphasize: true),
        ]);
      }),
      if (widget.canManageCash) ...[
        const SizedBox(height: 10),
        OutlinedButton.icon(onPressed: _addExpense, icon: const Icon(Icons.add), label: Text(context.l10n.text('add_expense'))),
      ],
    ])),
  );

  Widget _cashMetric(BuildContext context, double width, String label, double value, {VoidCallback? onTap, bool emphasize = false}) => SizedBox(
    width: width,
    child: Material(color: Theme.of(context).colorScheme.surface, borderRadius: BorderRadius.circular(12), child: InkWell(onTap: onTap, borderRadius: BorderRadius.circular(12), child: Container(
      padding: const EdgeInsets.all(10), decoration: BoxDecoration(borderRadius: BorderRadius.circular(12), border: Border.all(color: emphasize ? Theme.of(context).colorScheme.primary : Theme.of(context).colorScheme.outlineVariant)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [Expanded(child: Text(context.l10n.text(label), style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant, fontSize: 12))), if (onTap != null) const Icon(Icons.chevron_right, size: 18)]),
        const SizedBox(height: 5),
        FittedBox(fit: BoxFit.scaleDown, alignment: AlignmentDirectional.centerStart, child: Text(money(value), style: TextStyle(fontSize: emphasize ? 24 : 18, fontWeight: FontWeight.w800, color: emphasize ? (value < 0 ? Theme.of(context).colorScheme.error : Theme.of(context).colorScheme.primary) : null))),
      ]),
    ))),
  );

  Widget _summaryCard(
    BuildContext context,
    String title,
    CashReportSummary summary,
  ) => SizedBox(
    width: double.infinity,
    child: Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
            Text(
              context.l10n
                  .text('cars_count')
                  .replaceAll('{count}', '${summary.carsCount}'),
            ),
            const Divider(),
            ..._summaryRows(context, summary),
          ],
        ),
      ),
    ),
  );

  List<Widget> _summaryRows(BuildContext context, CashReportSummary summary) =>
      [
        _summaryLine(context, 'total_sales', summary.sales),
        _summaryLine(context, 'collected', summary.collected),
        _summaryLine(context, 'unpaid_debt', summary.unpaidDebt),
        if (widget.canManageCash) _summaryLine(context, 'total_expenses', summary.expenses),
        if (widget.canManageCash) _summaryLine(context, 'net', summary.net, emphasize: true),
      ];

  Widget _summaryLine(
    BuildContext context,
    String label,
    double value, {
    bool emphasize = false,
  }) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(
      children: [
        Expanded(
          child: Text(
            context.l10n.text(label),
            style: TextStyle(
              fontWeight: emphasize ? FontWeight.w700 : FontWeight.normal,
            ),
          ),
        ),
        Text(
          money(value),
          style: TextStyle(
            color: emphasize && value < 0
                ? Theme.of(context).colorScheme.error
                : null,
            fontWeight: emphasize ? FontWeight.w700 : FontWeight.normal,
          ),
        ),
      ],
    ),
  );

  Widget _dataError(Object error, VoidCallback retry) => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(error.toString(), textAlign: TextAlign.center),
        TextButton(onPressed: retry, child: Text(context.l10n.text('retry'))),
      ],
    ),
  );

  void _showAmountError() => ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content:Text(context.l10n.text('expense_invalid'))));

  Future<void> _addExpense() async {
    if (!widget.canManageCash) return;
    final title = TextEditingController();
    final amount = TextEditingController();
    final result = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable:true, title: Text(context.l10n.text('add_expense')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: title,
              decoration: InputDecoration(
                labelText: context.l10n.text('title'),
              ),
            ),
            TextField(
              controller: amount,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: InputDecoration(
                labelText: context.l10n.text('amount'),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(context.l10n.text('cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(context.l10n.text('save')),
          ),
        ],
      ),
    );
    if (result == true && mounted) {
      final value = parseServiceAmount(amount.text);
      if (title.text.trim().isEmpty || value == null || value<=0 || value>9999999999.99 ||
          (value*100-(value*100).round()).abs()>0.00001) {
        _showAmountError();
        return;
      }
      try {
        await widget.client.from('expenses').insert({
          'wash_id': widget.wash['id'],
          'title': title.text.trim(),
          'amount': value,
        });
        await _refresh();
      } catch (error) {
        if (mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text(error.toString())));
        }
      }
    }
    title.dispose();
    amount.dispose();
  }

  Future<void> _closeDay() async {
    if (!widget.canManageCash || _isClosing) return;
    setState(() => _isClosing = true);
    try {
      final now = DateTime.now();
      final alreadyClosed = await _hasClosingFor(now);
      if (!mounted) return;
      if (alreadyClosed) {
        _showClosingExists();
        return;
      }
      final dayStart = _reportDayStart(now);
      final dayEnd = _nextReportDay(dayStart);
      final expenses = await _loadExpenses();
      final currentTickets = await _loadTickets();
      final summary = CashReportSummary.fromRows(
        tickets: currentTickets,
        expenses: expenses,
        start: dayStart,
        end: dayEnd,
      );
      if (!mounted) return;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(context.l10n.text('daily_closing')),
          scrollable:true,
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                context.l10n
                    .text('cars_count')
                    .replaceAll('{count}', '${summary.carsCount}'),
              ),
              const Divider(),
              ..._summaryRows(context, summary),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(context.l10n.text('cancel')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(context.l10n.text('close_day')),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      if (await _hasClosingFor(now)) {
        _showClosingExists();
        return;
      }
      final closing = <String, dynamic>{
        'wash_id': widget.wash['id'],
        'closed_at': now.toUtc().toIso8601String(),
        'total_cash': double.parse(summary.cash.toStringAsFixed(2)),
        'total_card': double.parse(summary.card.toStringAsFixed(2)),
        'total_debt': double.parse(summary.unpaidDebt.toStringAsFixed(2)),
        'total_expenses': double.parse(summary.expenses.toStringAsFixed(2)),
        'cars_count': summary.carsCount,
      };
      if (_closingDayColumnAvailable == true) {
        closing['closing_day'] = _closingDay(now);
      }
      await widget.client.from('daily_closings').insert(closing);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.l10n.text('daily_closing_saved'))),
        );
      }
    } catch (error) {
      if (mounted) {
        if (error is PostgrestException && error.message=='CASH_CHANGED') {
          await _refresh();
          if(mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(context.l10n.text('cash_changed'))));
          return;
        }
        if (error is PostgrestException &&
            error.code == '23505' &&
            error.message.contains('daily_closings_one_per_wash_day')) {
          _showClosingExists();
          return;
        }
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              context.l10n
                  .text('daily_closing_failed')
                  .replaceAll('{error}', error.toString()),
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isClosing = false);
    }
  }

  Future<bool> _hasClosingFor(DateTime date) async {
    if (_closingDayColumnAvailable != false) {
      try {
        final existingByDay = await widget.client
            .from('daily_closings')
            .select('closing_day')
            .eq('wash_id', widget.wash['id'])
            .eq('closing_day', _closingDay(date))
            .limit(1)
            .maybeSingle();
        _closingDayColumnAvailable = true;
        if (existingByDay != null) return true;
      } on PostgrestException catch (error) {
        if (error.code != '42703' && error.code != 'PGRST204') rethrow;
        _closingDayColumnAvailable = false;
      }
    }
    final start = _reportDayStart(date);
    final end = _nextReportDay(start);
    final existing = await widget.client
        .from('daily_closings')
        .select('closed_at')
        .eq('wash_id', widget.wash['id'])
        .gte('closed_at', start.toUtc().toIso8601String())
        .lt('closed_at', end.toUtc().toIso8601String())
        .limit(1)
        .maybeSingle();
    return existing != null;
  }

  String _closingDay(DateTime date) =>
      date.toUtc().add(_turkeyOffset).toIso8601String().substring(0,10);

  void _showClosingExists() {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.text('daily_closing_exists'))),
      );
    }
  }

  Future<void> _settleDebt(Map<String, dynamic> ticket) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.l10n.text('settle_debt')),
        content: Text(
          context.l10n
              .text('confirm_settle_debt')
              .replaceAll('{amount}', money(ticket['price']))
              .replaceAll('{plate}', ticket['plate_number']?.toString() ?? ''),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(context.l10n.text('cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(context.l10n.text('settle')),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    try {
      await widget.client
          .from('wash_tickets')
          .update({'payment_method': 'cash', 'payment_status': 'paid'})
          .eq('id', ticket['id']).eq('wash_id',widget.wash['id'])
          .eq('payment_method','debt').eq('payment_status','unpaid')
          .select('id').single();
      if (mounted) await _refresh();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.toString())));
      }
    }
  }

  Future<void> _sendDebtReminder(Map<String, dynamic> ticket) async {
    final phone = ticket['customer_phone']?.toString() ?? '';
    final token = ticket['track_token']?.toString() ?? '';
    final link = token.isEmpty
        ? ''
        : Uri.base.replace(queryParameters: {'track': token}).toString();
    final template =
        widget.wash['custom_debt_msg']?.toString() ??
        context.l10n.text('debt_message_template');
    final message = template
        .replaceAll('{plate}', ticket['plate_number']?.toString() ?? '')
        .replaceAll('{name}', ticket['customer_name']?.toString() ?? '')
        .replaceAll('{link}', link)
        .replaceAll('{debt}', money(ticket['price']));
    await launchWhatsApp(context, phone, message);
  }
}

class _PulseBadge extends StatefulWidget {
  const _PulseBadge({required this.count, required this.child});

  final int count;
  final Widget child;

  @override
  State<_PulseBadge> createState() => _PulseBadgeState();
}

class _PulseBadgeState extends State<_PulseBadge>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 850),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.count == 0) return widget.child;
    if (MediaQuery.of(context).disableAnimations) {
      return Badge(label: Text(widget.count.toString()), child: widget.child);
    }
    return AnimatedBuilder(
      animation: _pulse,
      builder: (context, child) =>
          Transform.scale(scale: 1 + _pulse.value * .12, child: child),
      child: Badge(
        backgroundColor: Colors.red,
        label: Text(widget.count.toString()),
        child: widget.child,
      ),
    );
  }
}
