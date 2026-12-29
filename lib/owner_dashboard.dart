import 'dart:async';

import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'app_localizations.dart';
import 'app_language.dart';
import 'dashboard_common.dart';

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
  int _tab = 0;
  List<Map<String, dynamic>>? _previousTickets;
  bool _hasPendingBookingAlert = false;
  String? _ticketsStreamWashId;
  Stream<List<Map<String, dynamic>>>? _ticketsStream;

  @override
  void initState() {
    super.initState();
    _washFuture = _loadWash();
    _clock = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _clock?.cancel();
    super.dispose();
  }

  Future<Map<String, dynamic>?> _loadWash() async {
    final query = widget.client.from('washes').select(ownerWashSelectColumns);
    Map<String, dynamic>? wash;
    if (widget.isStaff) {
      final washId = widget.staffWashId;
      if (washId == null || washId.isEmpty) return null;
      wash = await query
          .eq('id', washId)
          .maybeSingle()
          .timeout(_initialRequestTimeout);
    } else {
      wash = await query
          .eq('owner_id', widget.user.id)
          .maybeSingle()
          .timeout(_initialRequestTimeout);
    }
    if (wash == null) return null;
    final trialEndsAt = subscriptionTrialEndsAt(wash['trial_ends_at']);
    if (wash['subscription_status'] == 'trial' && trialEndsAt == null) {
      return {...wash, 'subscription_status': 'trial_expiry_invalid'};
    }
    if (!widget.isStaff && wash['subscription_status'] == 'trial') {
      if (trialEndsAt != null && !trialEndsAt.isAfter(DateTime.now())) {
        await widget.client
            .from('washes')
            .update({'subscription_status': 'expired', 'is_active': false})
            .eq('id', wash['id'])
            .eq('owner_id', widget.user.id)
            .select('id')
            .single();
        return {...wash, 'subscription_status': 'expired', 'is_active': false};
      }
    }
    return wash;
  }

  Future<void> _refreshWash() async {
    setState(() => _washFuture = _loadWash());
  }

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
              title: const Text('Beni Yıka'),
              actions: [
                ChangePasswordAction(client: widget.client),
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
    final trialEndsAt = subscriptionTrialEndsAt(wash['trial_ends_at']);
    final trialDaysLeft = subscriptionDaysRemaining(wash['trial_ends_at']);
    final trialExpired =
        wash['subscription_status'] == 'trial' &&
        trialEndsAt != null &&
        !trialEndsAt.isAfter(DateTime.now());
    final trialExpiryInvalid =
        wash['subscription_status'] == 'trial_expiry_invalid';
    if (wash['subscription_status'] == 'expired' ||
        trialExpired ||
        trialExpiryInvalid) {
      return Scaffold(
        appBar: AppBar(
          title: Text(wash['name']?.toString() ?? context.l10n.text('wash')),
          actions: [
            ChangePasswordAction(client: widget.client),
            IconButton(
              tooltip: context.l10n.text('sign_out'),
              onPressed: widget.client.auth.signOut,
              icon: const Icon(Icons.logout),
            ),
          ],
        ),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text(
              context.l10n.text(
                trialExpiryInvalid
                    ? 'trial_expiry_missing'
                    : 'subscription_frozen',
              ),
              textAlign: TextAlign.center,
            ),
          ),
        ),
      );
    }
    final washId = wash['id'].toString();
    return StreamBuilder<List<Map<String, dynamic>>>(
      stream: _ticketsStreamFor(washId),
      builder: (context, snapshot) {
        final tickets = snapshot.data ?? const <Map<String, dynamic>>[];
        if (snapshot.hasData) _observeNotifications(tickets);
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
                  ticket['is_appointment'] == true &&
                  const [
                    'booked', 'picking_up', 'at_wash', 'returning',
                  ].contains(ticket['status']),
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
              ChangePasswordAction(client: widget.client),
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
                if (wash['subscription_status'] == 'trial' &&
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
                        onPressed: _refreshWash,
                        child: Text(
                          context.l10n.text('refresh'),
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
                  child: snapshot.hasError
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
                              onAdd: () => _addTicket(wash),
                              onChangeStatus: _advance,
                            ),
                            _AppointmentsTab(
                              wash: wash,
                              tickets: tickets,
                              client: widget.client,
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
                  onPressed: () => _addTicket(wash),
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
    try {
      if (const ['picking_up', 'at_wash', 'returning'].contains(nextStatus)) {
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
        canManagePins: !widget.isStaff,
      ),
    );
  }

  Future<void> _addTicket(Map<String, dynamic> wash) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => AddVehicleSheet(
        client: widget.client,
        wash: wash,
        onCreated: () => setState(() {}),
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
            ChangePasswordAction(client: widget.client),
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
          ChangePasswordAction(client: widget.client),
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
    final vehicle = await client
        .from('vehicles')
        .select('loyalty_points,total_debt')
        .eq('wash_id', wash['id'])
        .eq('plate_number', ticket['plate_number'] ?? '')
        .maybeSingle();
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
                    context,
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
    BuildContext dashboardContext,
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
      if (delivered && dashboardContext.mounted) {
        await launchWhatsApp(
          dashboardContext,
          ticket['customer_phone']?.toString() ?? '',
          digitalInvoiceMessage(
            dashboardContext.l10n,
            washName: wash['name']?.toString() ?? 'Beni Yıka',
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
    final startedAt = switch (status) {
      'washing' => ticket['started_at'] ?? ticket['created_at'],
      'ready' => ticket['ready_at'] ?? ticket['created_at'],
      _ => ticket['created_at'],
    };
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
                  child: FittedBox(
                    alignment: Alignment.centerLeft,
                    fit: BoxFit.scaleDown,
                    child: Text(
                      context.l10n.text(status),
                      maxLines: 1,
                      softWrap: false,
                      style: const TextStyle(fontSize: 12, color: Colors.white),
                    ),
                  ),
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.only(left: 20),
              child: Text(
                elapsedLabel(
                  startedAt,
                  minuteUnit: context.l10n.text('minutes_short'),
                ),
                maxLines: 1,
                style: const TextStyle(fontSize: 11, color: Colors.white),
              ),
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
        ChangePasswordAction(client: client),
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
                  ticket['is_appointment'] == true &&
                  const [
                    'booked', 'picking_up', 'at_wash', 'returning',
                  ].contains(ticket['status']),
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
                      if (ticket['status'] == 'booked') ...[
                        FilledButton.icon(
                          onPressed: () => onChangeStatus(
                            ticket,
                            ticket['pickup_address']?.toString().trim().isNotEmpty == true
                                ? 'picking_up'
                                : 'waiting',
                          ),
                          style: FilledButton.styleFrom(
                            backgroundColor: dashboardGold,
                            foregroundColor: dashboardNavy,
                          ),
                          icon: const Icon(Icons.directions_car),
                          label: Text(
                            context.l10n.text(
                              ticket['pickup_address']?.toString().trim().isNotEmpty == true
                                  ? 'picking_up'
                                  : 'arrived',
                            ),
                          ),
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
                      if (ticket['status'] == 'picking_up')
                        FilledButton.icon(
                          onPressed: () => onChangeStatus(ticket, 'at_wash'),
                          icon: const Icon(Icons.local_car_wash),
                          label: Text(context.l10n.text('at_wash')),
                        ),
                      if (ticket['status'] == 'at_wash')
                        FilledButton.icon(
                          onPressed: () => onChangeStatus(ticket, 'returning'),
                          icon: const Icon(Icons.delivery_dining),
                          label: Text(context.l10n.text('returning')),
                        ),
                      if (ticket['status'] == 'returning')
                        FilledButton.icon(
                          onPressed: () => _finishPickup(context, ticket),
                          icon: const Icon(Icons.check_circle_outline),
                          label: Text(context.l10n.text('delivered')),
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
