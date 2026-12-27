import 'dart:async';

import 'package:flutter/services.dart';
import 'package:geocoding/geocoding.dart';
import 'package:geolocator/geolocator.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'app_language.dart';
import 'app_localizations.dart';
import 'dashboard_common.dart';

const _initialQueryTimeout = Duration(seconds: 20);
const _locationCallTimeout = Duration(seconds: 15);
const _washPageSize = 12;

class _WashPage {
  const _WashPage(this.rows, this.hasMore);

  final List<Map<String, dynamic>> rows;
  final bool hasMore;
}

class CustomerDashboard extends StatefulWidget {
  const CustomerDashboard({
    super.key,
    required this.client,
    required this.user,
  });

  final SupabaseClient client;
  final User user;

  @override
  State<CustomerDashboard> createState() => _CustomerDashboardState();
}

class _CustomerDashboardState extends State<CustomerDashboard> {
  List<Map<String, dynamic>> _washes = [];
  final _washSearchController = TextEditingController();
  List<Map<String, dynamic>> _tickets = [];
  Set<String> _favorites = {};
  Position? _position;
  String? _city;
  String? _locationMessage;
  Object? _loadError;
  bool _loading = true;
  bool _showAllCities = false;
  int _tab = 0;
  Timer? _clock;
  Timer? _washSearchDebounce;
  int _washPage = 0;
  int _washRequestId = 0;
  bool _hasMoreWashes = false;
  bool _loadingWashes = false;

  @override
  void initState() {
    super.initState();
    _load();
    _clock = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _clock?.cancel();
    _washSearchDebounce?.cancel();
    _washSearchController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _loadError = null;
    });
    final requestId = ++_washRequestId;
    try {
      final results = await Future.wait([
        _fetchWashPage(0),
        widget.client
            .from('wash_tickets')
            .select()
            .eq('customer_id', widget.user.id)
            .order('created_at', ascending: false)
            .limit(500)
            .timeout(_initialQueryTimeout),
        widget.client
            .from('customer_favorites')
            .select()
            .eq('customer_id', widget.user.id)
            .timeout(_initialQueryTimeout),
      ]);
      if (!mounted) return;
      final washPage = results[0] as _WashPage;
      setState(() {
        if (requestId == _washRequestId) {
          _washes = washPage.rows;
          _washPage = 0;
          _hasMoreWashes = washPage.hasMore;
          _loadingWashes = false;
        }
        _tickets = (results[1] as List).cast<Map<String, dynamic>>();
        _favorites = (results[2] as List)
            .map((row) => row['wash_id']?.toString() ?? '')
            .where((id) => id.isNotEmpty)
            .toSet();
        _loading = false;
      });
    } catch (error) {
      if (mounted) {
        setState(() {
          _loading = false;
          _loadError = error;
        });
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.toString())));
      }
    }
    unawaited(_detectLocation());
  }

  Future<_WashPage> _fetchWashPage(int page) async {
    final search = _washSearchController.text.trim();
    var query = widget.client.from('washes').select(
      'id,name,city,address,logo_url,phone,is_open,is_busy,rating,'
      'rating_count,loyalty_target,loyalty_offer,latitude,longitude',
    );
    if (!_showAllCities && _city?.trim().isNotEmpty == true) {
      query = query.ilike('city', _city!);
    }
    if (search.isNotEmpty) {
      query = query.ilike('name', '%$search%');
    }
    final now = DateTime.now().toUtc().toIso8601String();
    query = query.or(
      'and(subscription_status.neq.expired,subscription_status.neq.trial),'
      'subscription_status.is.null,'
      'and(subscription_status.eq.trial,trial_ends_at.gt.$now)',
    );
    final rows = await query
        .order('name')
        .order('id')
        .range(page * _washPageSize, page * _washPageSize + _washPageSize)
        .timeout(_initialQueryTimeout);
    final washes = rows.cast<Map<String, dynamic>>();
    return _WashPage(
      washes.take(_washPageSize).toList(),
      washes.length > _washPageSize,
    );
  }

  Future<void> _loadWashPage(int page) async {
    final requestId = ++_washRequestId;
    setState(() => _loadingWashes = true);
    try {
      final result = await _fetchWashPage(page);
      if (!mounted || requestId != _washRequestId) return;
      setState(() {
        _washes = result.rows;
        _washPage = page;
        _hasMoreWashes = result.hasMore;
        _loadingWashes = false;
      });
    } catch (error) {
      if (mounted && requestId == _washRequestId) {
        setState(() => _loadingWashes = false);
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.toString())));
      }
    }
  }

  void _searchWashes(String _) {
    _washSearchDebounce?.cancel();
    _washSearchDebounce = Timer(const Duration(milliseconds: 350), () {
      if (mounted) _loadWashPage(0);
    });
  }

  Future<void> _detectLocation() async {
    try {
      if (!await Geolocator.isLocationServiceEnabled().timeout(
        _locationCallTimeout,
      )) {
        if (mounted) {
          setState(
            () => _locationMessage = context.l10n.text(
              'location_services_disabled',
            ),
          );
        }
        return;
      }
      var permission = await Geolocator.checkPermission().timeout(
        _locationCallTimeout,
      );
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission().timeout(
          _locationCallTimeout,
        );
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        if (mounted) {
          setState(
            () =>
                _locationMessage = context.l10n.text('location_access_denied'),
          );
        }
        return;
      }
      final position = await Geolocator.getCurrentPosition().timeout(
        _locationCallTimeout,
      );
      final placemarks = await Geocoding()
          .placemarkFromCoordinates(position.latitude, position.longitude)
          .timeout(_locationCallTimeout);
      final place = placemarks.firstOrNull;
      if (!mounted) return;
      final detectedCity = place?.locality ?? place?.subAdministrativeArea;
      final cityChanged = detectedCity != _city;
      setState(() {
        _position = position;
        _city = detectedCity;
        _locationMessage = _city == null
            ? context.l10n.text('location_city_unknown')
            : null;
      });
      if (cityChanged && !_showAllCities) unawaited(_loadWashPage(0));
    } catch (error) {
      if (mounted) setState(() => _locationMessage = error.toString());
    }
  }

  List<Map<String, dynamic>> get _visibleWashes {
    final rows = _washes.where((wash) {
      if (!_showAllCities &&
          _city != null &&
          (wash['city']?.toString().toLowerCase() ?? '') !=
              _city!.toLowerCase()) {
        return false;
      }
      return true;
    }).toList();
    rows.sort((a, b) {
      final favoriteOrder = (_favorites.contains(b['id'].toString()) ? 1 : 0)
          .compareTo(_favorites.contains(a['id'].toString()) ? 1 : 0);
      if (favoriteOrder != 0) return favoriteOrder;
      final distanceA = _distanceTo(a);
      final distanceB = _distanceTo(b);
      if (distanceA != null && distanceB != null) {
        return distanceA.compareTo(distanceB);
      }
      final sameCityA =
          a['city']?.toString().toLowerCase() == _city?.toLowerCase();
      final sameCityB =
          b['city']?.toString().toLowerCase() == _city?.toLowerCase();
      return (sameCityB ? 1 : 0).compareTo(sameCityA ? 1 : 0);
    });
    return rows;
  }

  double? _distanceTo(Map<String, dynamic> wash) {
    final position = _position;
    final latitude = asDouble(
      wash['latitude'] ?? wash['lat'] ?? wash['location_lat'],
    );
    final longitude = asDouble(
      wash['longitude'] ?? wash['lng'] ?? wash['location_lng'],
    );
    if (position == null || latitude == 0 || longitude == 0) return null;
    return Geolocator.distanceBetween(
          position.latitude,
          position.longitude,
          latitude,
          longitude,
        ) /
        1000;
  }

  List<Map<String, dynamic>> get _currentTickets {
    final now = DateTime.now();
    return _tickets.where((ticket) {
      final status = ticket['status'];
      if (const [
        'booked', 'waiting', 'washing', 'ready',
        'picking_up', 'at_wash', 'returning',
      ].contains(status)) {
        return true;
      }
      if (status == 'delivered') {
        if (ticket['rating'] != null) return false;
        final completed = dateTime(
          ticket['completed_at'] ?? ticket['created_at'],
        );
        return completed != null && now.difference(completed).inHours < 6;
      }
      return false;
    }).toList();
  }

  Future<void> _toggleFavorite(Map<String, dynamic> wash) async {
    final id = wash['id'].toString();
    try {
      if (_favorites.contains(id)) {
        await widget.client
            .from('customer_favorites')
            .delete()
            .eq('customer_id', widget.user.id)
            .eq('wash_id', id);
        setState(() => _favorites.remove(id));
      } else {
        await widget.client.from('customer_favorites').insert({
          'customer_id': widget.user.id,
          'wash_id': id,
        });
        setState(() => _favorites.add(id));
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.toString())));
      }
    }
  }

  Future<void> _inquire(Map<String, dynamic> ticket) async {
    final messageController = TextEditingController();
    final message = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.l10n.text('inquire_add_note')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Wrap(
              spacing: 6,
              children: [
                for (final preset in [
                  context.l10n.text('time_remaining'),
                  context.l10n.text('extra_service'),
                  context.l10n.text('running_late'),
                ])
                  ActionChip(
                    label: Text(preset),
                    onPressed: () => messageController.text = preset,
                  ),
              ],
            ),
            const SizedBox(height: 10),
            TextField(
              controller: messageController,
              minLines: 2,
              maxLines: 4,
              decoration: InputDecoration(
                labelText: context.l10n.text('your_note'),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(context.l10n.text('cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, messageController.text),
            child: Text(context.l10n.text('send')),
          ),
        ],
      ),
    );
    messageController.dispose();
    if (message == null || message.trim().isEmpty) return;
    try {
      await widget.client.rpc(
        'submit_ticket_inquiry',
        params: {
          'p_ticket_id': ticket['id'],
          'p_message': message.trim(),
          'p_track_token': ticket['track_token'],
        },
      );
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(context.l10n.text('note_sent'))));
        await _load();
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.toString())));
      }
    }
  }

  Future<void> _review(Map<String, dynamic> ticket) async {
    await showDialog<void>(
      context: context,
      builder: (context) => _ReviewDialog(
        onSubmit: (rating, note) async {
          await widget.client.rpc(
            'submit_ticket_review',
            params: {
              'p_ticket_id': ticket['id'],
              'p_rating': rating,
              'p_note': note,
              'p_track_token': ticket['track_token'],
            },
          );
          await _load();
        },
      ),
    );
  }

  Future<void> _book(Map<String, dynamic> wash) async {
    try {
      final services = await widget.client
          .from('wash_services')
          .select()
          .eq('wash_id', wash['id']);
      if (!mounted) return;
      final result = await showDialog<_AppointmentDraft>(
        context: context,
        builder: (context) => _BookAppointmentDialog(
          wash: wash,
          services: services,
          user: widget.user,
        ),
      );
      if (result == null) return;
      final insertedTicket = await widget.client.from('wash_tickets').insert({
        'wash_id': wash['id'],
        'customer_id': widget.user.id,
        'customer_name':
            result.customerName,
        'customer_phone': result.customerPhone,
        'plate_number': result.plate.toUpperCase(),
        'car_info': result.carInfo.isEmpty ? null : result.carInfo,
        if (result.pickupAddress != null)
          'pickup_address': result.pickupAddress,
        'car_size': result.carSize,
        'service_name': result.serviceName,
        'service_names': result.serviceNames,
        'price': result.price,
        'status': 'booked',
        'is_appointment': true,
        'scheduled_time': result.scheduledTime.toUtc().toIso8601String(),
<<<<<<< HEAD
        if (result.pickupLat != null) 'pickup_lat': result.pickupLat,
        if (result.pickupLng != null) 'pickup_lng': result.pickupLng,
        if (result.pickupEndTime != null)
          'pickup_end_time': result.pickupEndTime!.toUtc().toIso8601String(),
      });
=======
        'notes': result.notes.isEmpty ? null : result.notes,
      }).select('track_token').single();
>>>>>>> origin/main
      if (mounted) {
        final token = insertedTicket['track_token']?.toString() ?? '';
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.l10n.text('appointment_booked'))),
        );
        if (token.isNotEmpty) await _showTrackingLink(token);
        if (mounted) await _load();
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.toString())));
      }
    }
  }

  Future<void> _showTrackingLink(String token) async {
    final link = Uri.base.replace(queryParameters: {'track': token}).toString();
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(dialogContext.l10n.text('tracking_link')),
        content: SelectableText(link),
        actions: [
          TextButton.icon(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: link));
              if (dialogContext.mounted) Navigator.pop(dialogContext);
            },
            icon: const Icon(Icons.copy),
            label: Text(dialogContext.l10n.text('copy_link')),
          ),
          FilledButton.icon(
            onPressed: () => launchExternal(
              dialogContext,
              Uri.https('wa.me', '/', {'text': link}),
              mode: LaunchMode.externalApplication,
            ),
            icon: const Icon(Icons.chat_outlined),
            label: Text(dialogContext.l10n.text('share_whatsapp')),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(
          context.l10n.text(_tab == 0 ? 'find_wash' : 'wash_history'),
        ),
        actions: [
          IconButton(
            tooltip: context.l10n.text('refresh_location'),
            onPressed: _detectLocation,
            icon: const Icon(Icons.my_location),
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
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : _loadError != null
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(_loadError.toString(), textAlign: TextAlign.center),
                      const SizedBox(height: 12),
                      OutlinedButton.icon(
                        onPressed: _load,
                        icon: const Icon(Icons.refresh),
                        label: Text(context.l10n.text('retry')),
                      ),
                    ],
                  ),
                ),
              )
            : IndexedStack(index: _tab, children: [_discover(), _history()]),
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (index) => setState(() => _tab = index),
        destinations: [
          NavigationDestination(
            icon: Icon(Icons.search),
            label: context.l10n.text('nearby_washes'),
          ),
          NavigationDestination(
            icon: Icon(Icons.history),
            label: context.l10n.text('wash_history'),
          ),
        ],
      ),
    );
  }

  Widget _discover() {
    final tickets = _currentTickets;
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          if (tickets.isNotEmpty) ...[
            Text(
              context.l10n.text('your_current_orders'),
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
            ),
            for (final ticket in tickets) _orderCard(ticket),
            const SizedBox(height: 8),
          ],
          Row(
            children: [
              Expanded(
                child: Text(
                  _city == null
                      ? context.l10n.text('car_washes')
                      : context.l10n
                            .text('car_washes_near')
                            .replaceAll('{city}', _city!),
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              Text(
                context.l10n.text('all_cities'),
                style: const TextStyle(fontSize: 14),
              ),
              Switch(
                value: _showAllCities,
                onChanged: (value) {
                  setState(() => _showAllCities = value);
                  _loadWashPage(0);
                },
              ),
            ],
          ),
          TextField(
            controller: _washSearchController,
            onChanged: _searchWashes,
            decoration: InputDecoration(
              prefixIcon: const Icon(Icons.search),
              labelText: context.l10n.text('search_washes'),
            ),
          ),
          if (_loadingWashes) const LinearProgressIndicator(),
          if (_locationMessage != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                _locationMessage!,
                style: const TextStyle(color: dashboardMuted, fontSize: 14),
              ),
            ),
          for (final wash in _visibleWashes) _washCard(wash),
          if (_washes.isNotEmpty || _washPage > 0)
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                IconButton(
                  tooltip: context.l10n.text('previous_page'),
                  onPressed: _washPage > 0 && !_loadingWashes
                      ? () => _loadWashPage(_washPage - 1)
                      : null,
                  icon: const Icon(Icons.chevron_left),
                ),
                Text('${_washPage + 1}'),
                IconButton(
                  tooltip: context.l10n.text('next_page'),
                  onPressed: _hasMoreWashes && !_loadingWashes
                      ? () => _loadWashPage(_washPage + 1)
                      : null,
                  icon: const Icon(Icons.chevron_right),
                ),
              ],
            ),
          if (_visibleWashes.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 40),
              child: Center(child: Text(context.l10n.text('no_wash_match'))),
            ),
        ],
      ),
    );
  }

  Widget _orderCard(Map<String, dynamic> ticket) {
    final status = ticket['status']?.toString() ?? 'waiting';
    final wash = _washes
        .where((row) => row['id'] == ticket['wash_id'])
        .firstOrNull;
    final completed = status == 'delivered';
    return Card(
      color: ticketStatusColor(status),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.local_car_wash, color: Colors.white),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '${wash?['name'] ?? context.l10n.text('wash')} · ${ticket['plate_number'] ?? ''}',
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                Text(
                  context.l10n.text(status),
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              '${ticketServiceLabel(ticket).isEmpty ? context.l10n.text('wash') : ticketServiceLabel(ticket)} · '
              '${money(ticket['price'])} · '
              '${completed ? context.l10n.text('completed') : context.l10n.text('stage_duration').replaceAll('{duration}', elapsedLabel(ticket['started_at'] ?? ticket['created_at'], minuteUnit: context.l10n.text('minutes_short')))}',
              style: const TextStyle(color: Colors.white),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: () => _inquire(ticket),
                  style: OutlinedButton.styleFrom(
                    backgroundColor: Colors.white,
                    foregroundColor: dashboardNavy,
                  ),
                  icon: const Icon(Icons.chat_bubble_outline),
                  label: Text(context.l10n.text('inquire_add_note')),
                ),
                if (completed && ticket['rating'] == null)
                  FilledButton.icon(
                    onPressed: () => _review(ticket),
                    style: FilledButton.styleFrom(
                      backgroundColor: dashboardGold,
                      foregroundColor: dashboardNavy,
                    ),
                    icon: const Icon(Icons.star_outline),
                    label: Text(context.l10n.text('rate_wash')),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _washCard(Map<String, dynamic> wash) {
    final id = wash['id'].toString();
    final favorite = _favorites.contains(id);
    final distance = _distanceTo(wash);
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          children: [
            Row(
              children: [
                WashLogo(url: wash['logo_url']?.toString(), size: 62),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        wash['name']?.toString() ??
                            context.l10n.text('car_wash'),
                        style: const TextStyle(fontWeight: FontWeight.w800),
                      ),
                      Text(
                        '${wash['city'] ?? ''} · ${wash['address'] ?? ''}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (distance != null)
                        Text(
                          context.l10n
                              .text('distance_away')
                              .replaceAll(
                                '{distance}',
                                distance.toStringAsFixed(1),
                              ),
                        ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: context.l10n.text(
                    favorite ? 'remove_favorite' : 'pin_favorite',
                  ),
                  onPressed: () => _toggleFavorite(wash),
                  icon: Icon(
                    favorite ? Icons.favorite : Icons.favorite_border,
                    color: favorite ? Colors.red : null,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Icon(
                  wash['is_open'] == true
                      ? Icons.check_circle
                      : Icons.cancel_outlined,
                  size: 18,
                  color: wash['is_open'] == true ? Colors.green : Colors.red,
                ),
                const SizedBox(width: 5),
                Text(
                  context.l10n.text(
                    wash['is_open'] == true ? 'open' : 'closed',
                  ),
                ),
                if (wash['is_busy'] == true) ...[
                  const SizedBox(width: 10),
                  const Icon(Icons.hourglass_bottom, size: 17),
                  Text(context.l10n.text('busy')),
                ],
                const Spacer(),
                const Icon(Icons.star, color: Colors.amber, size: 18),
                Text('${wash['rating'] ?? '—'} (${wash['rating_count'] ?? 0})'),
              ],
            ),
            if (wash['loyalty_offer']?.toString().isNotEmpty == true)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    context.l10n
                        .text('loyalty_offer')
                        .replaceAll(
                          '{target}',
                          wash['loyalty_target']?.toString() ?? '',
                        )
                        .replaceAll(
                          '{offer}',
                          wash['loyalty_offer'].toString(),
                        ),
                    style: const TextStyle(color: dashboardBlue),
                  ),
                ),
              ),
            const SizedBox(height: 8),
            Wrap(
              alignment: WrapAlignment.end,
              spacing: 4,
              children: [
                IconButton(
                  tooltip: context.l10n.text('call'),
                  onPressed: () {
                    final phone = wash['phone']?.toString() ?? '';
                    if (phone.isNotEmpty) {
                      launchExternal(context, Uri(scheme: 'tel', path: phone));
                    }
                  },
                  icon: const Icon(Icons.call_outlined),
                ),
                IconButton(
                  tooltip: context.l10n.text('directions'),
                  onPressed: () {
                    final latitude =
                        wash['latitude'] ?? wash['lat'] ?? wash['location_lat'];
                    final longitude =
                        wash['longitude'] ??
                        wash['lng'] ??
                        wash['location_lng'];
                    final hasCoordinates =
                        latitude?.toString().trim().isNotEmpty == true &&
                        longitude?.toString().trim().isNotEmpty == true;
                    final location = hasCoordinates
                        ? '$latitude,$longitude'
                        : '${wash['address'] ?? ''}, ${wash['city'] ?? ''}';
                    launchExternal(
                      context,
                      Uri.https('www.google.com', '/maps/search/', {
                        'api': '1',
                        'query': location,
                      }),
                      mode: LaunchMode.externalApplication,
                    );
                  },
                  icon: const Icon(Icons.directions_outlined),
                ),
                FilledButton.icon(
                  onPressed: wash['is_open'] == true ? () => _book(wash) : null,
                  icon: const Icon(Icons.event_available),
                  label: Text(context.l10n.text('book')),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _history() {
    final history = _tickets
        .where(
          (ticket) =>
              ticket['status'] == 'delivered' ||
              ticket['status'] == 'cancelled',
        )
        .toList();
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          if (history.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 60),
              child: Center(child: Text(context.l10n.text('history_empty'))),
            ),
          for (final ticket in history)
            ListTile(
              leading: const Icon(Icons.directions_car_outlined),
              title: Text(
                '${ticket['plate_number'] ?? '—'} · '
                '${ticketServiceLabel(ticket)}',
              ),
              subtitle: Text(
                '${shortDate(ticket['completed_at'] ?? ticket['created_at'])}'
                ' · ${paymentMethodLabel(context.l10n, ticket['payment_method'])}',
              ),
              trailing: Text(money(ticket['price'])),
            ),
        ],
      ),
    );
  }
}

class _ReviewDialog extends StatefulWidget {
  const _ReviewDialog({required this.onSubmit});

  final Future<void> Function(int rating, String note) onSubmit;

  @override
  State<_ReviewDialog> createState() => _ReviewDialogState();
}

class _ReviewDialogState extends State<_ReviewDialog> {
  final _note = TextEditingController();
  int _rating = 5;
  bool _saving = false;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(context.l10n.text('rate_your_wash')),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            for (var rating = 1; rating <= 5; rating++)
              IconButton(
                onPressed: () => setState(() => _rating = rating),
                icon: Icon(
                  rating <= _rating ? Icons.star : Icons.star_border,
                  color: Colors.amber,
                ),
              ),
          ],
        ),
        TextField(
          controller: _note,
          minLines: 2,
          maxLines: 4,
          decoration: InputDecoration(
            labelText: context.l10n.text('review_note'),
          ),
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: _saving ? null : () => Navigator.pop(context),
        child: Text(context.l10n.text('cancel')),
      ),
      FilledButton(
        onPressed: _saving
            ? null
            : () async {
                setState(() => _saving = true);
                try {
                  await widget.onSubmit(_rating, _note.text.trim());
                  if (context.mounted) Navigator.pop(context);
                } catch (error) {
                  if (context.mounted) {
                    ScaffoldMessenger.of(
                      context,
                    ).showSnackBar(SnackBar(content: Text(error.toString())));
                    setState(() => _saving = false);
                  }
                }
              },
        child: _saving
            ? const CircularProgressIndicator()
            : Text(context.l10n.text('submit_review')),
      ),
    ],
  );
}

class _AppointmentDraft {
  const _AppointmentDraft({
    required this.plate,
    required this.customerName,
    required this.customerPhone,
    required this.carInfo,
    required this.pickupAddress,
    required this.carSize,
    required this.serviceName,
    required this.serviceNames,
    required this.price,
    required this.scheduledTime,
<<<<<<< HEAD
    required this.pickupLat,
    required this.pickupLng,
    required this.pickupEndTime,
=======
    required this.notes,
>>>>>>> origin/main
  });

  final String plate;
  final String customerName;
  final String customerPhone;
  final String carInfo;
  final String? pickupAddress;
  final String carSize;
  final String serviceName;
  final List<String> serviceNames;
  final double price;
  final DateTime scheduledTime;
<<<<<<< HEAD
  final double? pickupLat;
  final double? pickupLng;
  final DateTime? pickupEndTime;
=======
  final String notes;
>>>>>>> origin/main
}

class _BookAppointmentDialog extends StatefulWidget {
  const _BookAppointmentDialog({
    required this.wash,
    required this.services,
    required this.user,
  });

  final Map<String, dynamic> wash;
  final List<Map<String, dynamic>> services;
  final User user;

  @override
  State<_BookAppointmentDialog> createState() => _BookAppointmentDialogState();
}

class _BookAppointmentDialogState extends State<_BookAppointmentDialog> {
  final _plate = TextEditingController();
  final _customerName = TextEditingController();
  final _customerPhone = TextEditingController();
  final _brandModel = TextEditingController();
  final _pickupAddress = TextEditingController();
  final _notes = TextEditingController();
  String? _size;
  final Set<String> _services = {};
  DateTime? _scheduled;
<<<<<<< HEAD
  DateTime? _pickupEndTime;
  double? _pickupLat;
  double? _pickupLng;
=======
  TimeOfDay? _pickupWindowEnd;
  String? _pickupCoordinates;
>>>>>>> origin/main
  double _price = 0;
  bool _pickupRequested = false;

  @override
  void initState() {
    super.initState();
    _customerName.text =
        widget.user.userMetadata?['full_name']?.toString() ?? '';
    _customerPhone.text = widget.user.userMetadata?['phone']?.toString() ?? '';
  }

  double get _pickupDeliveryFee {
    return widget.services
        .where((row) => _services.contains(row['name']?.toString()))
        .fold<double>(
          0,
          (sum, row) => sum + asDouble(row['pickup_delivery_fee']),
        );
  }

  double get _displayedPrice => pickupTotalPrice(
    _price,
    _pickupDeliveryFee,
    pickupRequested: _pickupRequested,
  );

  @override
  void dispose() {
    _plate.dispose();
    _customerName.dispose();
    _customerPhone.dispose();
    _brandModel.dispose();
    _pickupAddress.dispose();
    _notes.dispose();
    super.dispose();
  }

  Future<void> _pickDateTime() async {
    final date = await showDatePicker(
      context: context,
      firstDate: DateTime.now(),
      lastDate: DateTime.now().add(const Duration(days: 90)),
      initialDate: DateTime.now().add(const Duration(days: 1)),
    );
    if (!mounted || date == null) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(
        DateTime.now().add(const Duration(hours: 1)),
      ),
    );
    if (!mounted || time == null) return;
    final scheduled = DateTime(
      date.year,
      date.month,
      date.day,
      time.hour,
      time.minute,
    );
    if (!scheduled.isAfter(DateTime.now())) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.text('appointment_time_past'))),
      );
      return;
    }
    setState(() {
      _scheduled = scheduled;
      _pickupEndTime = null;
    });
  }

  Future<void> _capturePickupLocation() async {
    try {
<<<<<<< HEAD
      if (!await Geolocator.isLocationServiceEnabled().timeout(
        _locationCallTimeout,
      )) {
        if (!mounted) return;
        throw StateError(context.l10n.text('location_services_disabled'));
      }
      var permission = await Geolocator.checkPermission().timeout(
        _locationCallTimeout,
      );
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission().timeout(
          _locationCallTimeout,
        );
=======
      final locationEnabled = await Geolocator.isLocationServiceEnabled();
      if (!mounted) return;
      if (!locationEnabled) {
        throw StateError(context.l10n.text('location_services_disabled'));
      }
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
>>>>>>> origin/main
      }
      if (!mounted) return;
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        throw StateError(context.l10n.text('location_access_denied'));
      }
      final position = await Geolocator.getCurrentPosition().timeout(
        _locationCallTimeout,
      );
<<<<<<< HEAD
      if (!mounted) return;
      setState(() {
        _pickupLat = position.latitude;
        _pickupLng = position.longitude;
=======
      final marks = await Geocoding()
          .placemarkFromCoordinates(position.latitude, position.longitude)
          .timeout(_locationCallTimeout);
      if (!mounted) return;
      final mark = marks.firstOrNull;
      final details = [
        mark?.street,
        mark?.subLocality,
        mark?.locality,
        mark?.postalCode,
      ].whereType<String>().where((part) => part.trim().isNotEmpty).join(', ');
      setState(() {
        _pickupCoordinates =
            '${position.latitude.toStringAsFixed(6)}, ${position.longitude.toStringAsFixed(6)}';
        if (details.isNotEmpty) _pickupAddress.text = details;
>>>>>>> origin/main
      });
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(error.toString())),
        );
      }
    }
  }

<<<<<<< HEAD
  Future<void> _pickPickupEndTime() async {
    final start = _scheduled;
    if (start == null) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(start.add(const Duration(hours: 1))),
    );
    if (!mounted || time == null) return;
    final end = DateTime(
      start.year,
      start.month,
      start.day,
      time.hour,
      time.minute,
    );
    if (!end.isAfter(start)) {
=======
  Future<void> _pickPickupWindowEnd() async {
    final start = _scheduled;
    if (start == null) return;
    final end = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(start.add(const Duration(hours: 1))),
    );
    if (!mounted || end == null) return;
    final endDateTime = DateTime(
      start.year,
      start.month,
      start.day,
      end.hour,
      end.minute,
    );
    if (!endDateTime.isAfter(start)) {
>>>>>>> origin/main
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.text('appointment_time_past'))),
      );
      return;
    }
<<<<<<< HEAD
    setState(() => _pickupEndTime = end);
  }

  void _updatePrices() {
=======
    setState(() => _pickupWindowEnd = end);
  }

  void _updateService(String? name) {
>>>>>>> origin/main
    setState(() {
      _price = 0;
      for (final service in widget.services.where(
        (row) => _services.contains(row['name']?.toString()),
      )) {
        final price = switch (_size) {
          'sedan' => service['price_sedan'],
          'suv' => service['price_suv'],
          'pickup' => service['price_pickup'],
          _ => null,
        };
        _price += priceAfterDiscount(
          price ?? service['price'],
          service['discount_percent'],
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(
      context.l10n
          .text('book_at')
          .replaceAll(
            '{wash}',
            widget.wash['name']?.toString() ?? context.l10n.text('wash'),
          ),
    ),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _plate,
            textCapitalization: TextCapitalization.characters,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              labelText: context.l10n.text('plate_number'),
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _customerName,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              labelText: context.l10n.text('customer_name_optional'),
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _customerPhone,
            keyboardType: TextInputType.phone,
            decoration: InputDecoration(
              labelText: context.l10n.text('customer_phone_optional'),
            ),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(context.l10n.text('request_pickup')),
            subtitle: Text(
              context.l10n
                  .text('pickup_fee_label')
                  .replaceAll('{fee}', money(_pickupDeliveryFee)),
            ),
            value: _pickupRequested,
            onChanged: (value) => setState(() => _pickupRequested = value),
          ),
          if (_pickupRequested) ...[
            TextField(
              controller: _pickupAddress,
              minLines: 1,
              maxLines: 2,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: context.l10n.text('pickup_address'),
                helperText: context.l10n.text('pickup_address_required'),
              ),
            ),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(
                onPressed: _capturePickupLocation,
                icon: const Icon(Icons.my_location),
                label: Text(context.l10n.text('capture_coordinates')),
              ),
            ),
          ],
          OutlinedButton.icon(
            onPressed: _pickDateTime,
            icon: const Icon(Icons.schedule),
            label: Text(
              _scheduled == null
                  ? context.l10n.text('choose_appointment_time')
                  : shortDate(_scheduled),
            ),
          ),
          if (_pickupRequested)
            OutlinedButton.icon(
              onPressed: _scheduled == null ? null : _pickPickupWindowEnd,
              icon: const Icon(Icons.timelapse),
              label: Text(
                _pickupWindowEnd == null
                    ? context.l10n.text('pickup_window_end')
                    : '${context.l10n.text('pickup_window_end')}: ${_pickupWindowEnd!.format(context)}',
              ),
            ),
          const SizedBox(height: 10),
          DropdownButtonFormField<String>(
            initialValue: _service,
            decoration: InputDecoration(
              labelText: context.l10n.text('service_package'),
            ),
            items: widget.services
                .map(
                  (row) => DropdownMenuItem<String>(
                    value: row['name'].toString(),
                    child: Text(
                      [
                        row['name'].toString(),
                        if (asDouble(row['discount_percent']) > 0)
                          context.l10n
                              .text('discount_offer')
                              .replaceAll(
                                '{percent}',
                                percentageText(row['discount_percent']),
                              ),
                      ].join(' · '),
                    ),
                  ),
                )
                .toList(),
            onChanged: _updateService,
          ),
          const SizedBox(height: 10),
          Autocomplete<String>(
            optionsBuilder: (value) => carBrandModelOptions(value.text),
            onSelected: (value) => _brandModel.text = value,
            fieldViewBuilder: (context, controller, focusNode, onSubmitted) =>
                TextField(
                  controller: controller,
                  focusNode: focusNode,
                  decoration: InputDecoration(
                    labelText: context.l10n.text('car_brand_model'),
                  ),
                  onChanged: (value) => _brandModel.text = value,
                  onSubmitted: (_) => onSubmitted(),
                ),
          ),
          const SizedBox(height: 10),
          DropdownButtonFormField<String>(
            initialValue: _size,
            decoration: InputDecoration(
              labelText: context.l10n.text('car_size'),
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
              setState(() => _size = value);
              _updatePrices();
            },
          ),
          const SizedBox(height: 10),
<<<<<<< HEAD
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: Text(context.l10n.text('service')),
          ),
          for (final service in widget.services)
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: _services.contains(service['name']?.toString()),
              title: Text(service['name']?.toString() ?? ''),
              subtitle: asDouble(service['discount_percent']) > 0
                  ? Text(
                      context.l10n.text('discount_offer').replaceAll(
                        '{percent}',
                        percentageText(service['discount_percent']),
                      ),
                    )
                  : null,
              onChanged: (selected) {
                final name = service['name']?.toString();
                if (name == null || name.isEmpty) return;
                setState(() {
                  if (selected == true) {
                    _services.add(name);
                  } else {
                    _services.remove(name);
                  }
                });
                _updatePrices();
              },
            ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(context.l10n.text('request_pickup')),
            subtitle: Text(
              context.l10n
                  .text('pickup_fee_label')
                  .replaceAll('{fee}', money(_pickupDeliveryFee)),
            ),
            value: _pickupRequested,
            onChanged: (value) => setState(() => _pickupRequested = value),
          ),
          if (_pickupRequested)
            Column(
              children: [
                TextField(
                  controller: _pickupAddress,
                  minLines: 1,
                  maxLines: 2,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    labelText: context.l10n.text('pickup_address'),
                    helperText: context.l10n.text('pickup_address_required'),
                  ),
                ),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton.icon(
                    onPressed: _capturePickupLocation,
                    icon: const Icon(Icons.my_location),
                    label: Text(context.l10n.text('capture_pickup_location')),
                  ),
                ),
                if (_pickupLat != null && _pickupLng != null)
                  Text('${_pickupLat!.toStringAsFixed(6)}, ${_pickupLng!.toStringAsFixed(6)}'),
              ],
            ),
          if (_pickupRequested)
            OutlinedButton.icon(
              onPressed: _scheduled == null ? null : _pickPickupEndTime,
              icon: const Icon(Icons.timelapse),
              label: Text(
                _pickupEndTime == null
                    ? context.l10n.text('pickup_window_end')
                    : '${context.l10n.text('pickup_window_end')}: ${shortDate(_pickupEndTime)}',
              ),
            ),
=======
          TextField(
            controller: _notes,
            minLines: 2,
            maxLines: 4,
            decoration: InputDecoration(
              labelText: context.l10n.text('notes_optional'),
            ),
          ),
>>>>>>> origin/main
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: Text(
              context.l10n
                  .text('price_label')
                  .replaceAll('{price}', money(_displayedPrice)),
            ),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(context.l10n.text('cancel')),
      ),
      FilledButton(
        onPressed:
            _plate.text.trim().isEmpty ||
                _size == null ||
                _services.isEmpty ||
                _scheduled == null ||
<<<<<<< HEAD
                _pickupRequested && _pickupAddress.text.trim().isEmpty ||
                _pickupRequested && _pickupEndTime == null
=======
                _customerName.text.trim().isEmpty ||
                _pickupRequested && _pickupAddress.text.trim().isEmpty ||
                _pickupRequested && _pickupWindowEnd == null
>>>>>>> origin/main
            ? null
            : () => Navigator.pop(
                context,
                _AppointmentDraft(
                  plate: _plate.text.trim().toUpperCase(),
                  customerName: _customerName.text.trim(),
                  customerPhone: _customerPhone.text.trim(),
                  carInfo: _brandModel.text.trim(),
                  pickupAddress: _pickupRequested
                      ? _pickupAddress.text.trim()
                      : null,
                  carSize: _size!,
                  serviceName: _services.first,
                  serviceNames: _services.toList(),
                  price: _displayedPrice,
                  scheduledTime: _scheduled!,
<<<<<<< HEAD
                  pickupLat: _pickupRequested ? _pickupLat : null,
                  pickupLng: _pickupRequested ? _pickupLng : null,
                  pickupEndTime: _pickupRequested ? _pickupEndTime : null,
=======
                  notes: [
                    if (_pickupCoordinates != null)
                      'Pickup GPS: $_pickupCoordinates',
                    if (_pickupWindowEnd != null)
                      'Pickup window ends: ${_pickupWindowEnd!.format(context)}',
                    if (_notes.text.trim().isNotEmpty) _notes.text.trim(),
                  ].join('\n'),
>>>>>>> origin/main
                ),
              ),
        child: Text(context.l10n.text('book')),
      ),
    ],
  );
}

class PublicTrackingScreen extends StatefulWidget {
  const PublicTrackingScreen({
    super.key,
    required this.client,
    required this.trackToken,
  });

  final SupabaseClient client;
  final String trackToken;

  @override
  State<PublicTrackingScreen> createState() => _PublicTrackingScreenState();
}

class _PublicTrackingScreenState extends State<PublicTrackingScreen> {
  late Future<Map<String, dynamic>?> _ticket = _load();
  Timer? _clock;
  final Map<String, Future<String?>> _washPhoneRequests = {};

  Future<Map<String, dynamic>?> _load() async {
    final response = await widget.client
        .rpc(
          'get_ticket_by_track_token',
          params: {'p_track_token': widget.trackToken},
        )
        .timeout(_initialQueryTimeout);

    if (response is Map<String, dynamic>) {
      return response;
    }
    if (response is List && response.isNotEmpty && response.first is Map) {
      return Map<String, dynamic>.from(response.first as Map);
    }
    return null;
  }

  Future<String?> _loadWashPhone(String washId) async {
    try {
      final wash = await widget.client
          .from('washes')
          .select('phone')
          .eq('id', washId)
          .maybeSingle()
          .timeout(_initialQueryTimeout);
      final phone = wash?['phone']?.toString().trim();
      return phone == null || phone.isEmpty ? null : phone;
    } catch (error, stackTrace) {
      debugPrint('Could not load wash phone for public tracking: $error');
      debugPrintStack(stackTrace: stackTrace);
      return null;
    }
  }

  Future<String?> _washPhoneFor(Map<String, dynamic> ticket) {
    final washId = ticket['wash_id']?.toString();
    if (washId == null || washId.isEmpty) return Future.value(null);
    return _washPhoneRequests.putIfAbsent(washId, () => _loadWashPhone(washId));
  }

  @override
  void initState() {
    super.initState();
    _clock = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) setState(() => _ticket = _load());
    });
  }

  @override
  void dispose() {
    _clock?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(context.l10n.text('public_wash_tracking')),
      actions: const [LanguageSwitcher()],
    ),
    body: WashDoodleBackground(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 620),
          child: FutureBuilder<Map<String, dynamic>?>(
            future: _ticket,
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return _trackingMessage(snapshot.error.toString());
              }
              if (snapshot.connectionState != ConnectionState.done &&
                  !snapshot.hasData) {
                return const Center(child: CircularProgressIndicator());
              }
              final ticket = snapshot.data;
              if (ticket == null) {
                return _trackingMessage(
                  context.l10n.text('tracking_link_not_found'),
                );
              }
              return _trackingCard(ticket);
            },
          ),
        ),
      ),
    ),
  );

  Widget _trackingCard(Map<String, dynamic> ticket) {
    final status = ticket['status']?.toString() ?? 'waiting';
    final stageStarted = status == 'washing'
        ? ticket['started_at']
        : status == 'ready'
        ? ticket['ready_at']
        : ticket['created_at'];
    return Padding(
      padding: const EdgeInsets.all(20),
      child: Card(
        color: ticketStatusColor(status),
        child: Padding(
          padding: const EdgeInsets.all(22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '${ticket['plate_number'] ?? '—'} · ${ticket['car_info'] ?? ''}',
                style: Theme.of(context).textTheme.headlineSmall
                    ?.copyWith(color: Colors.white),
              ),
              const SizedBox(height: 14),
              Text(
                context.l10n
                    .text('status_label')
                    .replaceAll('{status}', context.l10n.text(status)),
                style: const TextStyle(color: Colors.white),
              ),
              Text(
                context.l10n
                    .text('service_label')
                    .replaceAll(
                      '{service}',
                      ticketServiceLabel(ticket).isEmpty
                          ? '—'
                          : ticketServiceLabel(ticket),
                    ),
                style: const TextStyle(color: Colors.white),
              ),
              Text(
                '${context.l10n.text('stage_time')}: '
                '${elapsedLabel(stageStarted, minuteUnit: context.l10n.text('minutes_short'))}',
                style: const TextStyle(color: Colors.white),
              ),
              const SizedBox(height: 14),
              OutlinedButton.icon(
                onPressed: () => _sendInquiry(ticket),
                style: OutlinedButton.styleFrom(
                  backgroundColor: Colors.white,
                  foregroundColor: dashboardNavy,
                ),
                icon: const Icon(Icons.chat),
                label: Text(context.l10n.text('inquire_add_note')),
              ),
              if ((ticket['wash_id']?.toString() ?? '').isNotEmpty)
                FutureBuilder<String?>(
                  future: _washPhoneFor(ticket),
                  builder: (context, snapshot) {
                    final phone = snapshot.data;
                    if (snapshot.connectionState != ConnectionState.done ||
                        phone == null ||
                        phone.isEmpty) {
                      return const SizedBox.shrink();
                    }
                    return OutlinedButton.icon(
                      onPressed: () => launchExternal(
                        context,
                        Uri(scheme: 'tel', path: phone),
                      ),
                      style: OutlinedButton.styleFrom(
                        backgroundColor: Colors.white,
                        foregroundColor: dashboardNavy,
                      ),
                      icon: const Icon(Icons.call),
                      label: Text(context.l10n.text('call')),
                    );
                  },
                ),
              if (status == 'delivered' && ticket['rating'] == null)
                FilledButton.icon(
                  onPressed: () => _rate(ticket),
                  style: FilledButton.styleFrom(
                    backgroundColor: dashboardGold,
                    foregroundColor: dashboardNavy,
                  ),
                  icon: const Icon(Icons.star),
                  label: Text(context.l10n.text('rate_wash')),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _trackingMessage(String message) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Text(message, textAlign: TextAlign.center),
    ),
  );

  Future<void> _sendInquiry(Map<String, dynamic> ticket) async {
    final controller = TextEditingController();
    final message = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.l10n.text('send_note')),
        content: TextField(
          controller: controller,
          minLines: 2,
          maxLines: 4,
          decoration: InputDecoration(labelText: context.l10n.text('message')),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(context.l10n.text('cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text),
            child: Text(context.l10n.text('send')),
          ),
        ],
      ),
    );
    controller.dispose();
    if (message == null || message.trim().isEmpty) return;
    try {
      await widget.client.rpc(
        'submit_ticket_inquiry',
        params: {
          'p_ticket_id': ticket['id'],
          'p_message': message.trim(),
          'p_track_token': ticket['track_token'],
        },
      );
      if (mounted) setState(() => _ticket = _load());
    } catch (error) {
      if (mounted) _trackingMessage(error.toString());
    }
  }

  Future<void> _rate(Map<String, dynamic> ticket) async {
    final note = TextEditingController();
    var rating = 5;
    await showDialog<void>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text(context.l10n.text('rate_wash')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Wrap(
                children: [
                  for (var star = 1; star <= 5; star++)
                    IconButton(
                      onPressed: () => setDialogState(() => rating = star),
                      icon: Icon(
                        star <= rating ? Icons.star : Icons.star_border,
                        color: Colors.amber,
                      ),
                    ),
                ],
              ),
              TextField(
                controller: note,
                decoration: InputDecoration(
                  labelText: context.l10n.text('notes'),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(context.l10n.text('cancel')),
            ),
            FilledButton(
              onPressed: () async {
                try {
                  await widget.client.rpc(
                    'submit_ticket_review',
                    params: {
                      'p_ticket_id': ticket['id'],
                      'p_rating': rating,
                      'p_note': note.text.trim(),
                      'p_track_token': ticket['track_token'],
                    },
                  );
                  if (context.mounted) Navigator.pop(context);
                  if (mounted) setState(() => _ticket = _load());
                } catch (error) {
                  if (context.mounted) {
                    ScaffoldMessenger.of(
                      context,
                    ).showSnackBar(SnackBar(content: Text(error.toString())));
                  }
                }
              },
              child: Text(context.l10n.text('submit')),
            ),
          ],
        ),
      ),
    );
    note.dispose();
  }
}
