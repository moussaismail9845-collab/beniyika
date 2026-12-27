import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:geolocator/geolocator.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'app_localizations.dart';
import 'app_language.dart';
import 'browser_connectivity.dart';
import 'dashboard_common.dart';
import 'owner_offline_store.dart';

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

class _OwnerDashboardState extends State<OwnerDashboard>
    with WidgetsBindingObserver {
  final _offlineStore = OwnerOfflineStore();
  late Future<Map<String, dynamic>?> _washFuture;
  late final StreamSubscription<bool> _networkSubscription;
  Timer? _clock;
  int _tab = 0;
  List<Map<String, dynamic>>? _previousTickets;
  String? _ticketsStreamWashId;
  Stream<List<Map<String, dynamic>>>? _ticketsStream;
  OwnerOfflineSnapshot? _offlineSnapshot;
  List<OwnerOfflineAction> _offlineActions = [];
  bool _offlineActionsLoaded = false;
  bool _isOnline = browserIsOnline;
  bool _offlineMode = false;
  bool _isSyncing = false;
  String? _offlineError;
  String? _lastCachedTickets;
  Future<void> _queueWrite = Future<void>.value();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _networkSubscription = browserOnlineChanges.listen(
      _handleNetworkChange,
      onError: (Object error, StackTrace stackTrace) {
        debugPrint('Browser connectivity listener failed: $error');
        debugPrintStack(stackTrace: stackTrace);
        if (mounted) {
          setState(() => _offlineError = error.toString());
        }
      },
    );
    _washFuture = _initializeOwner();
    _clock = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_networkSubscription.cancel());
    _clock?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _handleNetworkChange(browserIsOnline, force: true);
    }
  }

  Future<Map<String, dynamic>?> _initializeOwner() async {
    if (!widget.isStaff && kIsWeb) {
      final verifiedWashId = await _offlineStore.loadVerifiedWashId(
        widget.user.id,
      );
      if (verifiedWashId != null) {
        _offlineActions = await _offlineStore.loadActions(
          widget.user.id,
          verifiedWashId,
        );
      }
      try {
        _offlineSnapshot = await _offlineStore.loadVerifiedSnapshot(
          widget.user.id,
        );
      } catch (error, stackTrace) {
        debugPrint('Could not read cached owner data: $error');
        debugPrintStack(stackTrace: stackTrace);
        if (!_isOnline) {
          throw _OfflineAccessUnavailable(_offlineActions.length);
        }
      }
      _offlineActionsLoaded = true;
      if (!_isOnline) {
        final cached = _offlineSnapshot;
        if (cached == null) {
          throw _OfflineAccessUnavailable(_offlineActions.length);
        }
        _offlineMode = true;
        return cached.wash;
      }
    } else {
      _offlineActionsLoaded = true;
    }

    return _loadWashOrCache();
  }

  Future<Map<String, dynamic>?> _fetchWash() {
    final query = widget.client.from('washes').select();
    if (widget.isStaff) {
      final washId = widget.staffWashId;
      if (washId == null || washId.isEmpty) return Future.value(null);
      return query
          .eq('id', washId)
          .maybeSingle()
          .timeout(_initialRequestTimeout);
    }
    return query
        .eq('owner_id', widget.user.id)
        .maybeSingle()
        .timeout(_initialRequestTimeout);
  }

  Future<void> _refreshWash() async {
    setState(() => _washFuture = _loadWashOrCache());
  }

  Future<Map<String, dynamic>?> _loadWashOrCache() async {
    try {
      final wash = await _fetchWash();
      if (wash != null && !widget.isStaff && kIsWeb) {
        final previous = _offlineSnapshot;
        final sameWash = previous?.washId == wash['id']?.toString();
        final snapshot = OwnerOfflineSnapshot(
          wash: wash,
          tickets: sameWash ? previous!.tickets : const [],
          vehicles: sameWash ? previous!.vehicles : const [],
          services: sameWash ? previous!.services : const [],
          cachedAt: DateTime.now(),
        );
        _offlineSnapshot = snapshot;
        try {
          await _offlineStore.saveVerifiedSnapshot(widget.user.id, snapshot);
          _offlineActions = await _offlineStore.loadActions(
            widget.user.id,
            snapshot.washId,
          );
          _offlineActionsLoaded = true;
          _offlineError = null;
          await _cacheOwnerCatalog(snapshot);
        } catch (error, stackTrace) {
          debugPrint('Could not persist owner offline data: $error');
          debugPrintStack(stackTrace: stackTrace);
          _offlineError = error.toString();
        }
      }
      _offlineMode = false;
      if (_offlineActions.every((action) => action.lastError == null)) {
        _offlineError = null;
      }
      if (_offlineActions.isNotEmpty) unawaited(_syncOfflineActions());
      return wash;
    } catch (error) {
      final cached = _offlineSnapshot;
      if (!widget.isStaff &&
          kIsWeb &&
          cached != null &&
          _isConnectivityFailure(error)) {
        _offlineMode = true;
        _isOnline = false;
        _offlineError = error.toString();
        return cached.wash;
      }
      rethrow;
    }
  }

  void _handleNetworkChange(bool online, {bool force = false}) {
    if (!mounted || !kIsWeb || (!force && _isOnline == online)) return;
    setState(() {
      _isOnline = online;
      if (!online && _offlineSnapshot != null && !widget.isStaff) {
        _offlineMode = true;
      }
    });
    if (!online) return;
    unawaited(_resumeOnline());
  }

  Future<void> _resumeOnline() async {
    if (!widget.isStaff) await _syncOfflineActions();
    if (!mounted || !_isOnline) return;
    setState(() {
      _offlineMode = false;
      _ticketsStream = null;
      _ticketsStreamWashId = null;
      _previousTickets = null;
      _lastCachedTickets = null;
      _washFuture = _loadWashOrCache();
    });
  }

  Future<void> _cacheTickets(List<Map<String, dynamic>> tickets) async {
    final snapshot = _offlineSnapshot;
    if (snapshot == null || widget.isStaff || !kIsWeb) return;
    final signature = jsonEncode(tickets);
    if (signature == _lastCachedTickets) return;
    final updated = snapshot.copyWith(tickets: tickets);
    _offlineSnapshot = updated;
    try {
      await _offlineStore.saveVerifiedSnapshot(widget.user.id, updated);
      _lastCachedTickets = signature;
    } catch (error, stackTrace) {
      debugPrint('Could not cache owner tickets: $error');
      debugPrintStack(stackTrace: stackTrace);
      if (mounted) setState(() => _offlineError = error.toString());
    }
  }

  Future<void> _cacheSyncedTicket(Map<String, dynamic> ticket) async {
    final snapshot = _offlineSnapshot;
    if (snapshot == null) return;
    final ticketId = ticket['id']?.toString();
    if (ticketId == null || ticketId.isEmpty) {
      throw const FormatException('Synced ticket did not contain an ID.');
    }
    final tickets = [
      for (final row in snapshot.tickets)
        if (row['id']?.toString() != ticketId) row,
      ticket,
    ];
    final updated = snapshot.copyWith(tickets: tickets);
    await _offlineStore.saveVerifiedSnapshot(widget.user.id, updated);
    _offlineSnapshot = updated;
  }

  Future<void> _cacheOwnerCatalog(OwnerOfflineSnapshot snapshot) async {
    final results = await Future.wait([
      widget.client
          .from('vehicles')
          .select()
          .eq('wash_id', snapshot.washId)
          .timeout(_initialRequestTimeout),
      widget.client
          .from('wash_services')
          .select()
          .eq('wash_id', snapshot.washId)
          .timeout(_initialRequestTimeout),
    ]);
    final updated = snapshot.copyWith(
      vehicles: (results[0] as List).cast<Map<String, dynamic>>(),
      services: (results[1] as List).cast<Map<String, dynamic>>(),
    );
    _offlineSnapshot = updated;
    await _offlineStore.saveVerifiedSnapshot(widget.user.id, updated);
  }

  bool _isConnectivityFailure(Object error) {
    if (!kIsWeb || !browserIsOnline) return true;
    if (error is TimeoutException) return true;
    final message = error.toString().toLowerCase();
    return message.contains('failed to fetch') ||
        message.contains('networkerror') ||
        message.contains('xmlhttprequest') ||
        message.contains('socketexception') ||
        message.contains('connection refused') ||
        message.contains('connection reset');
  }

  Stream<List<Map<String, dynamic>>> _createTicketsStream(String washId) =>
      widget.client
          .from('wash_tickets')
          .stream(primaryKey: ['id'])
          .eq('wash_id', washId);

  Stream<List<Map<String, dynamic>>> _ticketsStreamFor(String washId) {
    if (_ticketsStreamWashId != washId) {
      _ticketsStreamWashId = washId;
      _ticketsStream = _createTicketsStream(washId);
      _previousTickets = null;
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
      future: _washFuture,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          final error = snapshot.error;
          final message = switch (error) {
            final _OfflineAccessUnavailable unavailable
                when unavailable.pendingCount > 0 =>
              '${context.l10n.text('offline_unavailable')}\n'
                  '${context.l10n.text('offline_sync_pending').replaceAll('{count}', '${unavailable.pendingCount}')}.',
            _OfflineAccessUnavailable() => context.l10n.text(
              'offline_unavailable',
            ),
            _ => error!,
          };
          return _OwnerError(
            error: message,
            onRetry: _refreshWash,
            client: widget.client,
          );
        }
        if (snapshot.connectionState != ConnectionState.done &&
            !snapshot.hasData) {
          return Scaffold(
            appBar: AppBar(
              title: const Text('Beni Yıka'),
              actions: [
                IconButton(
                  tooltip: context.l10n.text('sign_out'),
                  onPressed: widget.client.auth.signOut,
                  icon: const Icon(Icons.logout),
                ),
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

  Widget _buildDashboard(Map<String, dynamic> wash) {
    final washId = wash['id'].toString();
    return StreamBuilder<List<Map<String, dynamic>>>(
      stream: _offlineMode ? null : _ticketsStreamFor(washId),
      initialData: _offlineSnapshot?.tickets,
      builder: (context, snapshot) {
        final serverTickets = _offlineMode
            ? _offlineSnapshot?.tickets ?? snapshot.data ?? const []
            : snapshot.data ?? _offlineSnapshot?.tickets ?? const [];
        if (snapshot.hasData &&
            !snapshot.hasError &&
            snapshot.connectionState == ConnectionState.active &&
            !_offlineMode) {
          _observeNotifications(serverTickets);
          unawaited(_cacheTickets(serverTickets));
        }
        final tickets = _withOfflineActions(serverTickets);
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
                  ticket['status'] == 'booked' &&
                  ticket['is_appointment'] == true,
            )
            .length;
        final washName = wash['name']?.toString().trim() ?? '';
        return Scaffold(
          appBar: AppBar(
            title: null,
            bottom: PreferredSize(
              preferredSize: const Size.fromHeight(72),
              child: SizedBox(
                height: 72,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Center(
                    child: WashNameBanner(
                      name: washName.isEmpty ? 'Beni Yıka' : washName,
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
              IconButton(
                tooltip: context.l10n.text('wash_settings'),
                onPressed: () => _openSettings(wash),
                icon: const Icon(Icons.settings_outlined),
              ),
              const LanguageSwitcher(),
              IconButton(
                tooltip: context.l10n.text('sign_out'),
                onPressed: widget.client.auth.signOut,
                icon: const Icon(Icons.logout),
              ),
            ],
          ),
          body: WashDoodleBackground(
            child: Column(
              children: [
                _offlineStatusBanner(
                  context,
                  streamError: snapshot.hasError ? snapshot.error : null,
                ),
                Expanded(
                  child: snapshot.hasError && _offlineSnapshot == null
                      ? _OwnerError(
                          error: snapshot.error!,
                          onRetry: () => _retryTickets(washId),
                          client: widget.client,
                        )
                      : IndexedStack(
                          index: _tab,
                          children: [
                            _ActiveBoard(
                              wash: wash,
                              tickets: tickets,
                              client: widget.client,
                              offlineMode: _offlineMode,
                              cachedVehicles:
                                  _offlineSnapshot?.vehicles ?? const [],
                              onAdd: () => _addTicket(wash, tickets),
                              onChangeStatus: _advance,
                            ),
                            _AppointmentsTab(
                              wash: wash,
                              tickets: tickets,
                              onChangeStatus: _advance,
                            ),
                            _CashReportsTab(client: widget.client, wash: wash),
                          ],
                        ),
                ),
              ],
            ),
          ),
          floatingActionButton: _tab == 0
              ? FloatingActionButton.extended(
                  onPressed: () => _addTicket(wash, tickets),
                  icon: const Icon(Icons.add),
                  label: Text(context.l10n.text('add_vehicle')),
                )
              : null,
          bottomNavigationBar: NavigationBar(
            selectedIndex: _tab,
            onDestinationSelected: (index) => setState(() => _tab = index),
            destinations: [
              NavigationDestination(
                icon: Icon(Icons.view_column_outlined),
                selectedIcon: Icon(Icons.view_column),
                label: context.l10n.text('active_vehicles'),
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
              NavigationDestination(
                icon: Icon(Icons.payments_outlined),
                selectedIcon: Icon(Icons.payments),
                label: context.l10n.text('cash_reports'),
              ),
            ],
          ),
        );
      },
    );
  }

  List<Map<String, dynamic>> _withOfflineActions(
    List<Map<String, dynamic>> tickets,
  ) {
    final projected = {
      for (final ticket in tickets) ticket['id'].toString(): ticket,
    };
    for (final action in _offlineActions) {
      if (action.isCreate) {
        final localTicket = Map<String, dynamic>.from(action.payload)
          ..putIfAbsent('created_at', () => action.createdAt.toIso8601String())
          ..['_offlineSyncPending'] = true
          ..['_offlineSyncBlocked'] = action.blocked;
        projected[action.ticketId] = localTicket;
        continue;
      }
      final ticket = projected[action.ticketId];
      if (ticket == null) continue;
      projected[action.ticketId] = {
        ...ticket,
        if (action.toStatus != null) 'status': action.toStatus,
        if (action.paymentMethod != null)
          'payment_method': action.paymentMethod,
        '_offlineSyncPending': true,
        '_offlineSyncBlocked': action.blocked,
      };
    }
    return projected.values.toList();
  }

  Widget _offlineStatusBanner(BuildContext context, {Object? streamError}) {
    final blockedAction = _offlineActions
        .where((action) => action.blocked)
        .firstOrNull;
    final pendingCount = _offlineActions.length;
    if (!_offlineMode &&
        pendingCount == 0 &&
        _offlineError == null &&
        streamError == null &&
        !_isSyncing) {
      return const SizedBox.shrink();
    }
    final color = blockedAction != null
        ? const Color(0xFFFFE4E4)
        : _offlineMode
        ? const Color(0xFFFFF3CD)
        : const Color(0xFFE7F1FF);
    final title = blockedAction != null
        ? context.l10n
              .text('offline_sync_stopped')
              .replaceAll('{plate}', _ticketPlate(blockedAction.ticketId))
        : _offlineMode
        ? context.l10n.text('offline_mode')
        : pendingCount > 0
        ? context.l10n
              .text('offline_sync_pending')
              .replaceAll('{count}', '$pendingCount')
        : _offlineError != null
        ? context.l10n.text('offline_storage_warning')
        : context.l10n.text('offline_live_updates_paused');
    final detail =
        blockedAction?.lastError ?? _offlineError ?? streamError?.toString();
    return Container(
      width: double.infinity,
      color: color,
      padding: const EdgeInsetsDirectional.fromSTEB(14, 8, 8, 8),
      child: Row(
        children: [
          Icon(
            blockedAction != null
                ? Icons.sync_problem
                : _offlineMode
                ? Icons.cloud_off
                : Icons.cloud_sync,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                if (detail != null)
                  Text(detail, maxLines: 2, overflow: TextOverflow.ellipsis),
                if (_offlineMode && _offlineSnapshot != null)
                  Text(
                    context.l10n
                        .text('offline_data_saved_at')
                        .replaceAll(
                          '{time}',
                          shortDate(_offlineSnapshot!.cachedAt),
                        ),
                  ),
              ],
            ),
          ),
          if (pendingCount > 0 && _isOnline && !_isSyncing)
            TextButton(
              onPressed: _retryOfflineActions,
              child: Text(context.l10n.text('offline_retry_sync')),
            ),
          if (_isSyncing)
            const Padding(
              padding: EdgeInsets.all(8),
              child: SizedBox.square(
                dimension: 18,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            ),
        ],
      ),
    );
  }

  String _ticketPlate(String ticketId) =>
      _offlineActions
          .where((action) => action.ticketId == ticketId && action.isCreate)
          .map(
            (action) => action.payload['plate_number']?.toString() ?? ticketId,
          )
          .firstOrNull ??
      _offlineSnapshot?.tickets
          .where((ticket) => ticket['id']?.toString() == ticketId)
          .map((ticket) => ticket['plate_number']?.toString() ?? ticketId)
          .firstOrNull ??
      ticketId;

  Future<void> _retryOfflineActions() async {
    if (!_isOnline || !_offlineActionsLoaded) return;
    try {
      final updated = <OwnerOfflineAction>[];
      for (final action in _offlineActions) {
        if (action.blocked) {
          final retryable = action.copyWith(blocked: false, clearError: true);
          await _offlineStore.updateAction(
            widget.user.id,
            _offlineSnapshot!.washId,
            retryable,
          );
          updated.add(retryable);
        } else {
          updated.add(action);
        }
      }
      setState(() {
        _offlineActions = updated;
        _offlineError = null;
      });
      await _syncOfflineActions();
    } catch (error, stackTrace) {
      debugPrint('Could not retry owner offline actions: $error');
      debugPrintStack(stackTrace: stackTrace);
      if (mounted) setState(() => _offlineError = error.toString());
    }
  }

  Future<void> _syncOfflineActions() async {
    final snapshot = _offlineSnapshot;
    if (!kIsWeb ||
        widget.isStaff ||
        !_isOnline ||
        !_offlineActionsLoaded ||
        _isSyncing ||
        snapshot == null) {
      return;
    }
    _isSyncing = true;
    var retryNewActions = false;
    if (mounted) setState(() {});
    try {
      final actions = await _offlineStore.loadActions(
        widget.user.id,
        snapshot.washId,
      );
      if (mounted) setState(() => _offlineActions = actions);
      for (final action in actions) {
        if (action.blocked) {
          _offlineError = action.lastError;
          break;
        }
        try {
          final syncedTicket = await _syncOfflineAction(action);
          if (syncedTicket != null) await _cacheSyncedTicket(syncedTicket);
          await _offlineStore.removeAction(
            widget.user.id,
            snapshot.washId,
            action.id,
          );
          if (mounted) {
            setState(() {
              _offlineActions.removeWhere((row) => row.id == action.id);
              _offlineError = null;
            });
          }
        } catch (error, stackTrace) {
          final isTransient = _isConnectivityFailure(error);
          final failedAction = action.copyWith(
            lastError: error.toString(),
            blocked: !isTransient,
          );
          try {
            await _offlineStore.updateAction(
              widget.user.id,
              snapshot.washId,
              failedAction,
            );
          } catch (storageError, storageStackTrace) {
            debugPrint('Could not persist sync failure: $storageError');
            debugPrintStack(stackTrace: storageStackTrace);
          }
          debugPrint('Owner offline action ${action.id} failed: $error');
          debugPrintStack(stackTrace: stackTrace);
          if (mounted) {
            setState(() {
              _offlineActions = [
                for (final row in _offlineActions)
                  if (row.id == action.id) failedAction else row,
              ];
              _offlineError = error.toString();
              if (isTransient) {
                _isOnline = false;
                _offlineMode = true;
              }
            });
          }
          break;
        }
      }
      retryNewActions =
          actions.every((action) => !action.blocked) &&
          _offlineActions.any((action) => !action.blocked);
    } catch (error, stackTrace) {
      debugPrint('Could not load owner offline queue: $error');
      debugPrintStack(stackTrace: stackTrace);
      if (mounted) setState(() => _offlineError = error.toString());
    } finally {
      _isSyncing = false;
      if (mounted) setState(() {});
      if (retryNewActions && _isOnline && _offlineActions.isNotEmpty) {
        unawaited(Future<void>.delayed(Duration.zero, _syncOfflineActions));
      }
    }
  }

  Future<Map<String, dynamic>?> _syncOfflineAction(
    OwnerOfflineAction action,
  ) async {
    if (action.isCreate) {
      final saved = await widget.client
          .from('wash_tickets')
          .select()
          .eq('id', action.ticketId)
          .maybeSingle()
          .timeout(_initialRequestTimeout);
      if (saved != null) {
        for (final entry in action.payload.entries) {
          if (!_sameValue(saved[entry.key], entry.value)) {
            throw _OfflineConflict(
              'Ticket ${action.ticketId} already exists with different data.',
            );
          }
        }
        return saved;
      }
      final duplicate = await widget.client
          .from('wash_tickets')
          .select('id')
          .eq('wash_id', action.payload['wash_id'])
          .eq('plate_number', action.payload['plate_number'])
          .inFilter('status', ['waiting', 'washing', 'ready'])
          .neq('id', action.ticketId)
          .limit(1)
          .timeout(_initialRequestTimeout);
      if (duplicate.isNotEmpty) {
        throw _OfflineConflict(
          'An active ticket already exists for ${action.payload['plate_number']}.',
        );
      }
      await widget.client
          .from('wash_tickets')
          .insert(action.payload)
          .timeout(_initialRequestTimeout);
      return await widget.client
          .from('wash_tickets')
          .select()
          .eq('id', action.ticketId)
          .maybeSingle()
          .timeout(_initialRequestTimeout);
    }

    final fromStatus = action.fromStatus;
    final toStatus = action.toStatus;
    if (fromStatus == null || toStatus == null) {
      throw StateError('A queued stage action is incomplete.');
    }
    final current = await widget.client
        .from('wash_tickets')
        .select()
        .eq('id', action.ticketId)
        .maybeSingle()
        .timeout(_initialRequestTimeout);
    if (current == null) {
      throw _OfflineConflict('Ticket ${action.ticketId} no longer exists.');
    }
    final currentStatus = current['status']?.toString();
    final alreadyApplied =
        currentStatus == toStatus &&
        (action.paymentMethod == null ||
            current['payment_method'] == action.paymentMethod);
    if (alreadyApplied) return current;
    if (currentStatus != fromStatus) {
      throw _OfflineConflict(
        'Ticket ${action.ticketId} changed from $fromStatus to '
        '${currentStatus ?? 'unknown'} on the server.',
      );
    }
    await widget.client
        .rpc(
          'advance_ticket_status',
          params: {
            'p_ticket_id': action.ticketId,
            'p_new_status': toStatus,
            'p_payment_method': action.paymentMethod,
          },
        )
        .timeout(_initialRequestTimeout);
    final updated = await widget.client
        .from('wash_tickets')
        .select()
        .eq('id', action.ticketId)
        .maybeSingle()
        .timeout(_initialRequestTimeout);
    if (updated?['status'] != toStatus ||
        (action.paymentMethod != null &&
            updated?['payment_method'] != action.paymentMethod)) {
      throw _OfflineConflict(
        'The server did not confirm stage $toStatus for ${action.ticketId}.',
      );
    }
    return updated;
  }

  bool _sameValue(Object? actual, Object? expected) {
    if (actual is num && expected is num) {
      return actual.toDouble() == expected.toDouble();
    }
    return actual == expected;
  }

  Future<void> _enqueueOfflineAction(OwnerOfflineAction action) {
    final snapshot = _offlineSnapshot;
    if (!kIsWeb ||
        widget.isStaff ||
        snapshot == null ||
        !_offlineActionsLoaded) {
      throw StateError('Owner offline storage is not ready.');
    }
    final operation = _queueWrite.then((_) async {
      final persistedActions = await _offlineStore.loadActions(
        widget.user.id,
        snapshot.washId,
      );
      final lastCreated = persistedActions.isEmpty
          ? null
          : persistedActions.last.createdAt;
      final now = DateTime.now();
      final orderedAt = lastCreated != null && !now.isAfter(lastCreated)
          ? lastCreated.add(const Duration(microseconds: 1))
          : now;
      await _offlineStore.enqueue(
        widget.user.id,
        snapshot.washId,
        action.copyWith(createdAt: orderedAt),
      );
      _offlineActions = await _offlineStore.loadActions(
        widget.user.id,
        snapshot.washId,
      );
    });
    _queueWrite = operation.then<void>(
      (_) {},
      onError: (Object error, StackTrace stackTrace) {
        debugPrint('Could not persist owner offline action: $error');
        debugPrintStack(stackTrace: stackTrace);
      },
    );
    return operation.then((_) {
      if (mounted) setState(() {});
      if (_isOnline) unawaited(_syncOfflineActions());
    });
  }

  Future<void> _queueNewTicket(Map<String, dynamic> payload) async {
    final ticketId = payload['id']?.toString();
    if (ticketId == null || ticketId.isEmpty) {
      throw ArgumentError('A queued ticket requires a client-generated ID.');
    }
    await _enqueueOfflineAction(
      OwnerOfflineAction(
        id: createClientUuid(),
        ticketId: ticketId,
        createdAt: DateTime.now(),
        type: 'create_ticket',
        payload: payload,
      ),
    );
  }

  void _observeNotifications(List<Map<String, dynamic>> tickets) {
    final previous = _previousTickets;
    _previousTickets = tickets
        .map((ticket) => Map<String, dynamic>.from(ticket))
        .toList();
    if (previous == null) return;
    final oldById = {for (final row in previous) row['id'].toString(): row};
    final hasNewEvent = tickets.any((ticket) {
      final old = oldById[ticket['id'].toString()];
      return old == null && ticket['status'] == 'booked' ||
          old != null &&
              (ticket['inquiry_unread'] == true &&
                      old['inquiry_unread'] != true ||
                  ticket['review_unread'] == true &&
                      old['review_unread'] != true);
    });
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
    try {
      if (kIsWeb && !widget.isStaff) {
        final ticketId = ticket['id']?.toString();
        final currentStatus = ticket['status']?.toString();
        if (ticketId == null ||
            ticketId.isEmpty ||
            currentStatus == null ||
            currentStatus.isEmpty) {
          throw StateError('Ticket ID or current stage is missing.');
        }
        await _enqueueOfflineAction(
          OwnerOfflineAction(
            id: createClientUuid(),
            ticketId: ticketId,
            createdAt: DateTime.now(),
            type: 'advance_status',
            payload: const {},
            fromStatus: currentStatus,
            toStatus: nextStatus,
            paymentMethod: paymentMethod,
          ),
        );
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
      if (mounted) Navigator.of(context).maybePop();
      return true;
    } catch (error) {
      if (mounted) _showError(error);
      return false;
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
      ),
    );
  }

  Future<void> _addTicket(
    Map<String, dynamic> wash,
    List<Map<String, dynamic>> tickets,
  ) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => AddVehicleSheet(
        client: widget.client,
        wash: wash,
        ownerId: widget.user.id,
        cachedTickets: tickets,
        cachedVehicles: _offlineSnapshot?.vehicles ?? const [],
        offlineSnapshot: _offlineSnapshot,
        offlineStore: _offlineStore,
        offlineMode: _offlineMode,
        onQueueTicket: _queueNewTicket,
      ),
    );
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
            color: dashboardGold,
          ),
        );
      },
    );
  }

  double _fittingFontSize(
    String text,
    String fontFamily,
    TextDirection direction,
    double maxWidth,
    double maxHeight,
  ) {
    for (var size = 28.0; size >= 10; size -= 0.5) {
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
          title: const Text('Beni Yıka'),
          actions: [
            IconButton(
              tooltip: context.l10n.text('sign_out'),
              onPressed: widget.client.auth.signOut,
              icon: const Icon(Icons.logout),
            ),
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
          const LanguageSwitcher(),
          IconButton(
            tooltip: context.l10n.text('sign_out'),
            onPressed: widget.client.auth.signOut,
            icon: const Icon(Icons.logout),
          ),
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
                    const Icon(
                      Icons.local_car_wash,
                      size: 52,
                      color: dashboardBlue,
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

class _ActiveBoard extends StatelessWidget {
  const _ActiveBoard({
    required this.wash,
    required this.tickets,
    required this.client,
    required this.offlineMode,
    required this.cachedVehicles,
    required this.onAdd,
    required this.onChangeStatus,
  });

  final Map<String, dynamic> wash;
  final List<Map<String, dynamic>> tickets;
  final SupabaseClient client;
  final bool offlineMode;
  final List<Map<String, dynamic>> cachedVehicles;
  final VoidCallback onAdd;
  final Future<bool> Function(
    Map<String, dynamic> ticket,
    String status, {
    String? paymentMethod,
  })
  onChangeStatus;

  @override
  Widget build(BuildContext context) {
    final active = tickets
        .where(
          (ticket) =>
              const ['waiting', 'washing', 'ready'].contains(ticket['status']),
        )
        .toList();
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth / 3;
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _stageColumn(
              context,
              title: context.l10n.text('waiting'),
              status: 'waiting',
              color: dashboardWaitingBlue,
              width: width,
              rows: active.where((row) => row['status'] == 'waiting').toList(),
            ),
            _stageColumn(
              context,
              title: context.l10n.text('washing'),
              status: 'washing',
              color: dashboardWashingPurple,
              width: width,
              rows: active.where((row) => row['status'] == 'washing').toList(),
            ),
            _stageColumn(
              context,
              title: context.l10n.text('ready'),
              status: 'ready',
              color: dashboardReadyGreen,
              width: width,
              rows: active.where((row) => row['status'] == 'ready').toList(),
            ),
          ],
        );
      },
    );
  }

  Widget _stageColumn(
    BuildContext context, {
    required String title,
    required String status,
    required Color color,
    required double width,
    required List<Map<String, dynamic>> rows,
  }) {
    return SizedBox(
      width: width,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
            child: Row(
              children: [
                Expanded(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      title,
                      maxLines: 1,
                      softWrap: false,
                      style: TextStyle(
                        color: color,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ),
                Text('${rows.length}'),
              ],
            ),
          ),
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.fromLTRB(6, 0, 6, 12),
              itemCount: rows.length,
              itemBuilder: (context, index) {
                final ticket = rows[index];
                return _TicketCard(
                  ticket: ticket,
                  status: status,
                  onTap: () => _showTicket(context, ticket),
                );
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
    final Map<String, dynamic>? vehicle;
    if (offlineMode) {
      vehicle = cachedVehicles
          .where((row) => row['plate_number'] == ticket['plate_number'])
          .firstOrNull;
    } else {
      vehicle = await client
          .from('vehicles')
          .select()
          .eq('wash_id', wash['id'])
          .eq('plate_number', ticket['plate_number'] ?? '')
          .maybeSingle();
    }
    if (!context.mounted) return;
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
              _detail(context.l10n.text('service'), ticket['service_name']),
              _detail(context.l10n.text('price'), money(ticket['price'])),
              _detail(context.l10n.text('customer'), ticket['customer_name']),
              _detail(context.l10n.text('phone'), ticket['customer_phone']),
              _detail(context.l10n.text('notes'), ticket['notes']),
              _detail(context.l10n.text('inquiry'), ticket['customer_inquiry']),
              _detail(
                context.l10n.text('stage_time'),
                elapsedLabel(
                  _stageStartedAt(ticket),
                  minuteUnit: context.l10n.text('minutes_short'),
                ),
              ),
              if (vehicle != null)
                _detail(
                  context.l10n.text('loyalty_debt'),
                  '$points points · '
                  '${money(vehicle['total_debt'])}',
                ),
              const SizedBox(height: 18),
              if (status == 'waiting')
                FilledButton.icon(
                  onPressed: () => onChangeStatus(ticket, 'washing'),
                  icon: const Icon(Icons.play_arrow),
                  label: Text(sheetContext.l10n.text('start_wash')),
                ),
              if (status == 'washing') ...[
                FilledButton.icon(
                  onPressed: () => onChangeStatus(ticket, 'ready'),
                  icon: const Icon(Icons.check),
                  label: Text(sheetContext.l10n.text('ready')),
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: () async {
                    final updated = await onChangeStatus(ticket, 'ready');
                    if (updated && context.mounted) {
                      await _sendReadyMessage(context, ticket);
                    }
                  },
                  icon: const Icon(Icons.chat),
                  label: Text(sheetContext.l10n.text('ready_whatsapp')),
                ),
              ],
              if (status == 'ready')
                FilledButton.icon(
                  onPressed: () => _deliver(
                    sheetContext,
                    ticket,
                    points >= target && target > 0,
                  ),
                  icon: const Icon(Icons.car_rental),
                  label: Text(sheetContext.l10n.text('deliver_car')),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _deliver(
    BuildContext context,
    Map<String, dynamic> ticket,
    bool loyaltyAvailable,
  ) async {
    final method = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(context.l10n.text('choose_payment')),
        children: [
          for (final method in const ['cash', 'card', 'debt'])
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, method),
              child: Text(method.toUpperCase()),
            ),
          if (loyaltyAvailable)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, 'free_loyalty'),
              child: Text(context.l10n.text('free_loyalty_reward')),
            ),
        ],
      ),
    );
    if (method != null && context.mounted) {
      await onChangeStatus(ticket, 'delivered', paymentMethod: method);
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
        : Uri.base.replace(queryParameters: {'track': token}).toString();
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

  Object? _stageStartedAt(Map<String, dynamic> ticket) {
    return switch (ticket['status']) {
      'washing' => ticket['started_at'] ?? ticket['created_at'],
      'ready' => ticket['ready_at'] ?? ticket['created_at'],
      _ => ticket['created_at'],
    };
  }
}

Widget _detail(String label, Object? value) => Padding(
  padding: const EdgeInsets.symmetric(vertical: 4),
  child: Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      SizedBox(
        width: 110,
        child: Text(label, style: const TextStyle(color: dashboardMuted)),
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
    required this.ticket,
    required this.status,
    required this.onTap,
  });

  final Map<String, dynamic> ticket;
  final String status;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    Widget content = InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.all(9),
        decoration: BoxDecoration(
          color: ticketStatusColor(status),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              ticket['plate_number']?.toString() ?? '—',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w900,
              ),
            ),
            if (ticket['_offlineSyncPending'] == true)
              Padding(
                padding: const EdgeInsets.only(top: 3),
                child: Row(
                  children: [
                    Icon(
                      ticket['_offlineSyncBlocked'] == true
                          ? Icons.sync_problem
                          : Icons.cloud_upload_outlined,
                      size: 14,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      context.l10n.text(
                        ticket['_offlineSyncBlocked'] == true
                            ? 'offline_sync_stopped_short'
                            : 'offline_sync_pending_short',
                      ),
                      style: const TextStyle(fontSize: 11),
                    ),
                  ],
                ),
              ),
            Text(
              ticket['car_info']?.toString().trim().isNotEmpty == true
                  ? ticket['car_info'].toString()
                  : '—',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 14, color: Colors.white),
            ),
            Row(
              children: [
                if (status == 'waiting') const BouncingClockWidget(),
                if (status == 'washing')
                  const Icon(Icons.water_drop, size: 16, color: Colors.white),
                if (status == 'ready')
                  const Icon(Icons.check_circle, size: 16, color: Colors.white),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    '${context.l10n.text(status)}: '
                    '${elapsedLabel(status == 'washing'
                        ? ticket['started_at']
                        : status == 'ready'
                        ? ticket['ready_at']
                        : ticket['created_at'], minuteUnit: context.l10n.text('minutes_short'))}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12, color: Colors.white),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
    if (status == 'washing') content = SoapBubblesOverlay(child: content);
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
      title: const Text('Beni Yıka'),
      actions: [
        IconButton(
          tooltip: context.l10n.text('sign_out'),
          onPressed: client.auth.signOut,
          icon: const Icon(Icons.logout),
        ),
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

class _AppointmentsTab extends StatelessWidget {
  const _AppointmentsTab({
    required this.wash,
    required this.tickets,
    required this.onChangeStatus,
  });

  final Map<String, dynamic> wash;
  final List<Map<String, dynamic>> tickets;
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
                  ticket['status'] == 'booked' &&
                  ticket['is_appointment'] == true,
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
                    '${ticket['service_name'] ?? context.l10n.text('wash_service')}',
                    style: const TextStyle(color: Colors.white),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    alignment: WrapAlignment.end,
                    spacing: 8,
                    children: [
                      FilledButton.icon(
                        onPressed: () => onChangeStatus(ticket, 'waiting'),
                        style: FilledButton.styleFrom(
                          backgroundColor: dashboardGold,
                          foregroundColor: dashboardNavy,
                        ),
                        icon: const Icon(Icons.directions_car),
                        label: Text(context.l10n.text('arrived')),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => onChangeStatus(ticket, 'cancelled'),
                        style: OutlinedButton.styleFrom(
                          backgroundColor: Colors.white,
                          foregroundColor: dashboardNavy,
                        ),
                        icon: const Icon(Icons.cancel_outlined),
                        label: Text(context.l10n.text('cancel_appointment')),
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
}

class AddVehicleSheet extends StatefulWidget {
  const AddVehicleSheet({
    super.key,
    required this.client,
    required this.wash,
    required this.ownerId,
    required this.cachedTickets,
    required this.cachedVehicles,
    required this.offlineSnapshot,
    required this.offlineStore,
    required this.offlineMode,
    required this.onQueueTicket,
  });

  final SupabaseClient client;
  final Map<String, dynamic> wash;
  final String ownerId;
  final List<Map<String, dynamic>> cachedTickets;
  final List<Map<String, dynamic>> cachedVehicles;
  final OwnerOfflineSnapshot? offlineSnapshot;
  final OwnerOfflineStore offlineStore;
  final bool offlineMode;
  final Future<void> Function(Map<String, dynamic> ticket) onQueueTicket;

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
  List<Map<String, dynamic>> _services = [];
  List<Map<String, dynamic>> _vehicles = [];
  List<String> _carOptions = [];
  String? _carSize;
  bool _loading = true;
  bool _saving = false;
  bool _duplicate = false;
  Map<String, dynamic>? _returningVehicle;

  @override
  void initState() {
    super.initState();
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
    _plateFocus.dispose();
    super.dispose();
  }

  Future<void> _loadChoices() async {
    if (widget.offlineMode || !browserIsOnline) {
      final snapshot = widget.offlineSnapshot;
      if (snapshot == null) {
        if (mounted) {
          setState(() => _loading = false);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(context.l10n.text('offline_unavailable'))),
          );
        }
        return;
      }
      if (mounted) {
        setState(() {
          _services = snapshot.services;
          _vehicles = snapshot.vehicles;
          _carOptions = _vehicleBrands(snapshot.vehicles);
          _loading = false;
        });
      }
      return;
    }
    try {
      final results = await Future.wait([
        widget.client
            .from('wash_services')
            .select()
            .eq('wash_id', widget.wash['id'])
            .timeout(_initialRequestTimeout),
        widget.client
            .from('vehicles')
            .select()
            .eq('wash_id', widget.wash['id'])
            .timeout(_initialRequestTimeout),
      ]);
      final services = (results[0] as List).cast<Map<String, dynamic>>();
      final vehicles = (results[1] as List).cast<Map<String, dynamic>>();
      if (!mounted) return;
      setState(() {
        _services = services;
        _vehicles = vehicles;
        _carOptions = _vehicleBrands(vehicles);
        _loading = false;
      });
      final snapshot = widget.offlineSnapshot;
      if (snapshot != null) {
        await widget.offlineStore.saveVerifiedSnapshot(
          widget.ownerId,
          snapshot.copyWith(services: services, vehicles: vehicles),
        );
      }
    } catch (error) {
      final snapshot = widget.offlineSnapshot;
      if (_isConnectivityFailure(error) && snapshot != null && mounted) {
        setState(() {
          _services = snapshot.services;
          _vehicles = snapshot.vehicles;
          _carOptions = _vehicleBrands(snapshot.vehicles);
          _loading = false;
        });
        return;
      }
      if (mounted) {
        setState(() => _loading = false);
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.toString())));
      }
    }
  }

  Future<void> _lookupPlate(String value) async {
    final plate = value.trim().toUpperCase();
    if (plate.isEmpty) return;
    _plate.value = _plate.value.copyWith(
      text: plate,
      selection: TextSelection.collapsed(offset: plate.length),
    );
    if (widget.offlineMode || !browserIsOnline) {
      _applyLocalPlateLookup(plate);
      return;
    }
    try {
      final active = await widget.client
          .from('wash_tickets')
          .select('id')
          .eq('wash_id', widget.wash['id'])
          .eq('plate_number', plate)
          .inFilter('status', ['waiting', 'washing', 'ready'])
          .limit(1);
      final vehicle = await widget.client
          .from('vehicles')
          .select()
          .eq('wash_id', widget.wash['id'])
          .eq('plate_number', plate)
          .maybeSingle();
      if (!mounted) return;
      setState(() {
        _duplicate = active.isNotEmpty;
        _returningVehicle = vehicle;
        if (vehicle != null) {
          _brandModel.text = vehicle['car_brand']?.toString() ?? '';
          _customerName.text = vehicle['customer_name']?.toString() ?? '';
          _customerPhone.text = vehicle['customer_phone']?.toString() ?? '';
        }
      });
    } catch (error) {
      if (_isConnectivityFailure(error)) {
        _applyLocalPlateLookup(plate);
        return;
      }
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.toString())));
      }
    }
  }

  void _applyLocalPlateLookup(String plate) {
    final activeStatuses = {'waiting', 'washing', 'ready'};
    final duplicate = widget.cachedTickets.any(
      (ticket) =>
          ticket['plate_number']?.toString().trim().toUpperCase() == plate &&
          activeStatuses.contains(ticket['status']),
    );
    final vehicle = _vehicles
        .where(
          (row) =>
              row['plate_number']?.toString().trim().toUpperCase() == plate,
        )
        .firstOrNull;
    if (!mounted) return;
    setState(() {
      _duplicate = duplicate;
      _returningVehicle = vehicle;
      if (vehicle != null) {
        _brandModel.text = vehicle['car_brand']?.toString() ?? '';
        _customerName.text = vehicle['customer_name']?.toString() ?? '';
        _customerPhone.text = vehicle['customer_phone']?.toString() ?? '';
      }
    });
  }

  bool _isConnectivityFailure(Object error) {
    if (!browserIsOnline) return true;
    if (error is TimeoutException) return true;
    final message = error.toString().toLowerCase();
    return message.contains('failed to fetch') ||
        message.contains('networkerror') ||
        message.contains('xmlhttprequest');
  }

  List<String> _vehicleBrands(List<Map<String, dynamic>> vehicles) => vehicles
      .map((row) => row['car_brand']?.toString().trim() ?? '')
      .where((value) => value.isNotEmpty)
      .toSet()
      .toList();

  void _selectService(String? name) {
    if (name == null) return;
    _serviceName.text = name;
    final service = _services.where((row) => row['name'] == name).firstOrNull;
    if (service != null) {
      final bySize = switch (_carSize) {
        'sedan' => service['price_sedan'],
        'suv' => service['price_suv'],
        'pickup' => service['price_pickup'],
        _ => null,
      };
      _price.text = (bySize ?? service['price'] ?? '').toString();
    }
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate() || _duplicate) return;
    final l10n = context.l10n;
    setState(() => _saving = true);
    try {
      final plate = _plate.text.trim().toUpperCase();
      final localDuplicate = widget.cachedTickets.any(
        (ticket) =>
            ticket['plate_number']?.toString().trim().toUpperCase() == plate &&
            const ['waiting', 'washing', 'ready'].contains(ticket['status']),
      );
      if (localDuplicate) {
        setState(() => _duplicate = true);
        throw StateError(l10n.text('plate_already_active'));
      }
      await widget.onQueueTicket({
        'id': createClientUuid(),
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
        'price': asDouble(_price.text),
        'notes': _notes.text.trim().isEmpty ? null : _notes.text.trim(),
        'status': 'waiting',
        'is_appointment': false,
      });
      if (!mounted) return;
      Navigator.pop(context);
    } catch (error) {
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
    final bottom = MediaQuery.viewInsetsOf(context).bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 18, 20, 20 + bottom),
      child: _loading
          ? const SizedBox(
              height: 250,
              child: Center(child: CircularProgressIndicator()),
            )
          : SingleChildScrollView(
              child: Form(
                key: _formKey,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      context.l10n.text('add_vehicle'),
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    const SizedBox(height: 14),
                    TextFormField(
                      controller: _plate,
                      focusNode: _plateFocus,
                      textCapitalization: TextCapitalization.characters,
                      decoration: InputDecoration(
                        labelText: '${context.l10n.text('plate_number')} *',
                        errorText: _duplicate
                            ? context.l10n.text('plate_already_active')
                            : null,
                      ),
                      onChanged: (value) {
                        final upper = value.toUpperCase();
                        if (upper != value) {
                          _plate.value = _plate.value.copyWith(
                            text: upper,
                            selection: TextSelection.collapsed(
                              offset: upper.length,
                            ),
                          );
                        }
                        setState(() => _duplicate = false);
                      },
                      onEditingComplete: () => _lookupPlate(_plate.text),
                      onFieldSubmitted: _lookupPlate,
                      validator: (value) => _required(context, value),
                    ),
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
                                money(_returningVehicle!['total_debt']),
                              ),
                          style: const TextStyle(color: dashboardBlue),
                        ),
                      ),
                    const SizedBox(height: 12),
                    Autocomplete<String>(
                      optionsViewOpenDirection: OptionsViewOpenDirection.up,
                      optionsBuilder: (value) {
                        if (value.text.isEmpty) {
                          return const Iterable<String>.empty();
                        }
                        return _carOptions.where(
                          (option) => option.toLowerCase().contains(
                            value.text.toLowerCase(),
                          ),
                        );
                      },
                      onSelected: (value) => _brandModel.text = value,
                      fieldViewBuilder:
                          (context, controller, focusNode, onSubmitted) =>
                              TextFormField(
                                controller: controller,
                                focusNode: focusNode,
                                decoration: InputDecoration(
                                  labelText: context.l10n.text(
                                    'car_brand_model',
                                  ),
                                ),
                                onChanged: (value) => _brandModel.text = value,
                              ),
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      initialValue: _carSize,
                      decoration: InputDecoration(
                        labelText: '${context.l10n.text('car_size')} *',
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
                        setState(() => _carSize = value);
                        _selectService(
                          _serviceName.text.isEmpty ? null : _serviceName.text,
                        );
                      },
                      validator: (value) =>
                          value == null ? context.l10n.text('required') : null,
                    ),
                    const SizedBox(height: 12),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: DropdownButtonFormField<String>(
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
                            onChanged: _selectService,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: TextFormField(
                            controller: _price,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            decoration: InputDecoration(
                              labelText: context.l10n.text('price'),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _customerName,
                      decoration: InputDecoration(
                        labelText: context.l10n.text('customer_name_optional'),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _customerPhone,
                      keyboardType: TextInputType.phone,
                      decoration: InputDecoration(
                        labelText: context.l10n.text('customer_phone_optional'),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextFormField(
                      controller: _notes,
                      minLines: 2,
                      maxLines: 4,
                      decoration: InputDecoration(
                        labelText: context.l10n.text('notes_optional'),
                      ),
                    ),
                    const SizedBox(height: 18),
                    FilledButton(
                      onPressed: _saving || _duplicate ? null : _save,
                      child: _saving
                          ? const CircularProgressIndicator()
                          : Text(context.l10n.text('add_to_waiting')),
                    ),
                  ],
                ),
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
  });

  final SupabaseClient client;
  final Map<String, dynamic> wash;
  final VoidCallback onSaved;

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
  late final _ownerPin = TextEditingController(
    text: widget.wash['owner_pin']?.toString(),
  );
  late final _staffPin = TextEditingController(
    text: widget.wash['staff_pin']?.toString(),
  );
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
  double? _latitude;
  double? _longitude;

  @override
  void initState() {
    super.initState();
    _open = widget.wash['is_open'] == true;
    _busy = widget.wash['is_busy'] == true;
    _logoUrl = widget.wash['logo_url']?.toString();
    _latitude = widget.wash['latitude'] == null
        ? null
        : asDouble(widget.wash['latitude']);
    _longitude = widget.wash['longitude'] == null
        ? null
        : asDouble(widget.wash['longitude']);
  }

  @override
  void dispose() {
    for (final controller in [
      _name,
      _phone,
      _city,
      _address,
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
    setState(() => _saving = true);
    try {
      await widget.client
          .from('washes')
          .update({
            'name': _name.text.trim(),
            'phone': _phone.text.trim(),
            'city': _city.text.trim(),
            'address': _address.text.trim(),
            'latitude': _latitude,
            'longitude': _longitude,
            'is_open': _open,
            'is_busy': _busy,
            'owner_pin': _ownerPin.text.trim().isEmpty
                ? null
                : _ownerPin.text.trim(),
            'staff_pin': _staffPin.text.trim().isEmpty
                ? null
                : _staffPin.text.trim(),
            'staff_perms': _staffPermissions,
            'custom_ready_msg': _readyMsg.text,
            'custom_debt_msg': _debtMsg.text,
            'loyalty_target': int.tryParse(_loyaltyTarget.text),
            'loyalty_offer': _loyaltyOffer.text.trim(),
            if (_logoUrl != null) 'logo_url': _logoUrl,
          })
          .eq('id', widget.wash['id']);
      widget.onSaved();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.l10n.text('settings_saved'))),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.toString())));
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
        maxWidth: 2400,
        maxHeight: 2400,
        imageQuality: 92,
      );
      if (file == null) return;
      final Uint8List bytes = await file.readAsBytes();
      final extension = file.name.contains('.')
          ? file.name.split('.').last.toLowerCase()
          : 'jpg';
      final path =
          '${widget.wash['id']}/${DateTime.now().millisecondsSinceEpoch}.$extension';
      await widget.client.storage
          .from('wash-logos')
          .uploadBinary(
            path,
            bytes,
            fileOptions: FileOptions(
              upsert: true,
              contentType: 'image/$extension',
            ),
          );
      setState(() {
        _logoUrl = widget.client.storage.from('wash-logos').getPublicUrl(path);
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
            WashLogo(url: _logoUrl, size: 72),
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
                  Text(
                    context.l10n.text('staff_permissions'),
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  if (_staffPermissions.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Text(context.l10n.text('staff_permissions_empty')),
                    ),
                  ..._staffPermissions.entries.map(
                    (permission) => SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        _staffPermissionLabel(context, permission.key),
                      ),
                      value: permission.value == true,
                      onChanged: (value) => setState(
                        () => _staffPermissions[permission.key] = value,
                      ),
                    ),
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
              onPressed: _saving || _capturingLocation ? null : _save,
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
    _ => key.replaceAll('_', ' '),
  };
}

Widget _settingField(
  TextEditingController controller,
  String label, {
  String? hint,
  int maxLines = 1,
  TextInputType? keyboard,
}) => Padding(
  padding: const EdgeInsets.only(bottom: 10),
  child: TextField(
    controller: controller,
    maxLines: maxLines,
    keyboardType: keyboard,
    decoration: InputDecoration(labelText: label, hintText: hint),
  ),
);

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
    final name = TextEditingController(text: service?['name']?.toString());
    final base = TextEditingController(text: service?['price']?.toString());
    final sedan = TextEditingController(
      text: service?['price_sedan']?.toString(),
    );
    final suv = TextEditingController(text: service?['price_suv']?.toString());
    final pickup = TextEditingController(
      text: service?['price_pickup']?.toString(),
    );
    final fee = TextEditingController(
      text: service?['pickup_delivery_fee']?.toString(),
    );
    final save = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          context.l10n.text(
            service == null ? 'add_wash_service' : 'edit_wash_service',
          ),
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: name,
                decoration: InputDecoration(
                  labelText: context.l10n.text('service_name'),
                ),
              ),
              for (final entry in [
                (context.l10n.text('base_price'), base),
                (context.l10n.text('sedan'), sedan),
                (context.l10n.text('suv'), suv),
                (context.l10n.text('pickup'), pickup),
                (context.l10n.text('pickup_delivery_fee'), fee),
              ])
                TextField(
                  controller: entry.$2,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: InputDecoration(labelText: entry.$1),
                ),
            ],
          ),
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
    if (save == true && name.text.trim().isNotEmpty) {
      try {
        final data = {
          'wash_id': widget.washId,
          'name': name.text.trim(),
          'price': asDouble(base.text),
          'price_sedan': asDouble(sedan.text),
          'price_suv': asDouble(suv.text),
          'price_pickup': asDouble(pickup.text),
          'pickup_delivery_fee': asDouble(fee.text),
        };
        if (service == null) {
          await widget.client.from('wash_services').insert(data);
        } else {
          await widget.client
              .from('wash_services')
              .update(data)
              .eq('id', service['id']);
        }
        if (mounted) setState(() => _services = _load());
      } catch (error) {
        if (mounted) {
          ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text(error.toString())));
        }
      }
    }
    for (final controller in [name, base, sedan, suv, pickup, fee]) {
      controller.dispose();
    }
  }

  @override
  Widget build(BuildContext context) => ExpansionTile(
    tilePadding: EdgeInsets.zero,
    title: Text(context.l10n.text('services_package_prices')),
    trailing: IconButton(
      tooltip: context.l10n.text('add_service'),
      onPressed: () => _edit(),
      icon: const Icon(Icons.add),
    ),
    children: [
      FutureBuilder<List<Map<String, dynamic>>>(
        future: _services,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return ListTile(
              title: Text(snapshot.error.toString()),
              trailing: IconButton(
                onPressed: () => setState(() => _services = _load()),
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
                    '${context.l10n.text('sedan')} ${money(service['price_sedan'])} · '
                    '${context.l10n.text('suv')} ${money(service['price_suv'])} · '
                    '${context.l10n.text('pickup')} ${money(service['price_pickup'])}',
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
  );
}

DateTime _reportDayStart(DateTime date) =>
    DateTime(date.year, date.month, date.day);

DateTime _reportMonthStart(DateTime date) => DateTime(date.year, date.month);

DateTime _nextReportDay(DateTime start) =>
    DateTime(start.year, start.month, start.day + 1);

DateTime _nextReportMonth(DateTime start) =>
    DateTime(start.year, start.month + 1);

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

  double get net => collected - expenses;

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

    final periodTickets = tickets.where(
      (row) => inRange(row['completed_at'] ?? row['created_at']),
    );
    var sales = 0.0;
    var cash = 0.0;
    var card = 0.0;
    var unpaidDebt = 0.0;
    var carsCount = 0;
    for (final ticket in periodTickets) {
      final price = asDouble(ticket['price']);
      sales += price;
      carsCount++;
      switch (ticket['payment_method']) {
        case 'cash':
          cash += price;
        case 'card':
          card += price;
        case 'debt':
          unpaidDebt += price;
      }
    }

    final totalExpenses = expenses
        .where((row) => inRange(row['created_at']))
        .fold(0.0, (sum, row) => sum + asDouble(row['amount']));
    return CashReportSummary(
      sales: sales,
      cash: cash,
      card: card,
      collected: cash + card,
      unpaidDebt: unpaidDebt,
      expenses: totalExpenses,
      carsCount: carsCount,
    );
  }
}

class _CashReportsTab extends StatefulWidget {
  const _CashReportsTab({required this.client, required this.wash});

  final SupabaseClient client;
  final Map<String, dynamic> wash;

  @override
  State<_CashReportsTab> createState() => _CashReportsTabState();
}

class _CashReportsTabState extends State<_CashReportsTab> {
  int _tab = 0;
  bool _isClosing = false;
  bool? _closingDayColumnAvailable;
  late Future<List<Map<String, dynamic>>> _tickets = _loadTickets();
  late Future<List<Map<String, dynamic>>> _expenses = _loadExpenses();

  Future<List<Map<String, dynamic>>> _loadTickets() async {
    final rows = await widget.client
        .from('wash_tickets')
        .select()
        .eq('wash_id', widget.wash['id'])
        .eq('status', 'delivered')
        .order('completed_at', ascending: false)
        .limit(500)
        .timeout(_initialRequestTimeout);
    return rows;
  }

  Future<List<Map<String, dynamic>>> _loadExpenses() async {
    final rows = await widget.client
        .from('expenses')
        .select()
        .eq('wash_id', widget.wash['id'])
        .order('created_at', ascending: false)
        .limit(200)
        .timeout(_initialRequestTimeout);
    return rows;
  }

  Future<void> _refresh() async {
    setState(() {
      _tickets = _loadTickets();
      _expenses = _loadExpenses();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Material(
          color: Theme.of(context).colorScheme.surface,
          child: Row(
            children: [
              _cashTab(context.l10n.text('washed_cars'), 0),
              _cashTab(context.l10n.text('expenses'), 1),
              _cashTab(context.l10n.text('unpaid_debts'), 2),
            ],
          ),
        ),
        Expanded(
          child: IndexedStack(
            index: _tab,
            children: [_washedCars(), _expensesView(), _debtsView()],
          ),
        ),
      ],
    );
  }

  Widget _cashTab(String title, int index) => Expanded(
    child: InkWell(
      onTap: () => setState(() => _tab = index),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 15, horizontal: 4),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: _tab == index ? dashboardBlue : Colors.transparent,
              width: 2,
            ),
          ),
        ),
        child: Text(
          title,
          maxLines: 1,
          textAlign: TextAlign.center,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: _tab == index ? dashboardBlue : dashboardMuted,
            fontSize: 12,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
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
          _summaryCard(context, context.l10n.text('today'), today),
          _summaryCard(context, context.l10n.text('this_month'), month),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _isClosing ? null : () => _closeDay(rows),
            icon: const Icon(Icons.lock_clock),
            label: Text(context.l10n.text('daily_closing')),
          ),
          const SizedBox(height: 14),
          for (final ticket in rows)
            ListTile(
              leading: const Icon(Icons.local_car_wash_outlined),
              title: Text(
                '${ticket['plate_number'] ?? '—'} · '
                '${ticket['service_name'] ?? context.l10n.text('wash')}',
              ),
              subtitle: Text(
                '${shortDate(ticket['completed_at'] ?? ticket['created_at'])} · '
                '${ticket['payment_method'] ?? '—'}',
              ),
              trailing: Text(money(ticket['price'])),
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
                onPressed: _addExpense,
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
          .where((row) => row['payment_method'] == 'debt')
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
                  '${context.l10n.text('visit_date').replaceAll('{date}', shortDate(ticket['completed_at'] ?? ticket['created_at']))}\n${ticket['service_name'] ?? context.l10n.text('wash')}',
                ),
                isThreeLine: true,
                trailing: PopupMenuButton<String>(
                  tooltip: context.l10n.text('debt_actions'),
                  onSelected: (action) {
                    if (action == 'settle') _settleDebt(ticket);
                    if (action == 'whatsapp') _sendDebtReminder(ticket);
                  },
                  itemBuilder: (context) => [
                    PopupMenuItem(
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
            Text(title, style: const TextStyle(color: dashboardMuted)),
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
        _summaryLine(context, 'total_expenses', summary.expenses),
        _summaryLine(context, 'net', summary.net, emphasize: true),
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

  Future<void> _addExpense() async {
    final title = TextEditingController();
    final amount = TextEditingController();
    final result = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.l10n.text('add_expense')),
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
    if (result == true && title.text.trim().isNotEmpty) {
      try {
        await widget.client.from('expenses').insert({
          'wash_id': widget.wash['id'],
          'title': title.text.trim(),
          'amount': asDouble(amount.text),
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

  Future<void> _closeDay(List<Map<String, dynamic>> tickets) async {
    if (_isClosing) return;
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
      final expenses = await widget.client
          .from('expenses')
          .select('amount,created_at')
          .eq('wash_id', widget.wash['id'])
          .gte('created_at', dayStart.toUtc().toIso8601String())
          .lt('created_at', dayEnd.toUtc().toIso8601String())
          .timeout(_initialRequestTimeout);
      final summary = CashReportSummary.fromRows(
        tickets: tickets,
        expenses: expenses,
        start: dayStart,
        end: dayEnd,
      );
      if (!mounted) return;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(context.l10n.text('daily_closing')),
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
        'total_cash': summary.cash,
        'total_card': summary.card,
        'total_debt': summary.unpaidDebt,
        'total_expenses': summary.expenses,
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
      '${date.year.toString().padLeft(4, '0')}-'
      '${date.month.toString().padLeft(2, '0')}-'
      '${date.day.toString().padLeft(2, '0')}';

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
          .eq('id', ticket['id']);
      await _refresh();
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

class _OfflineAccessUnavailable implements Exception {
  const _OfflineAccessUnavailable(this.pendingCount);

  final int pendingCount;
}

class _OfflineConflict implements Exception {
  const _OfflineConflict(this.message);

  final String message;

  @override
  String toString() => message;
}
