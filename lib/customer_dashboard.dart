import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/widgets.dart' as fw show FocusScope;
import 'package:flutter/services.dart';
import 'package:geocoding/geocoding.dart';
import 'package:geolocator/geolocator.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'app_language.dart';
import 'booking_labels.dart';
import 'booking_options.dart';
import 'app_localizations.dart';
import 'pwa_install.dart';
import 'dashboard_common.dart';
import 'panel_motion.dart';
import 'customer_ticket_queries.dart';
import 'workflow_widgets.dart';

const _initialQueryTimeout = Duration(seconds: 20);
const _locationCallTimeout = Duration(seconds: 15);
const _washPageSize = 12;

/// A published base price is shown only when at least one valid tariff exists.
/// All classes use the same current-price/discount calculation as booking.
double? lowestWashServicePrice(Iterable<Map<String, dynamic>> services) {
  double? lowest;
  for (final service in services) {
    for (final size in ['sedan', 'suv', 'pickup']) {
      final raw = service['price_$size'] ?? service['price'];
      final value = double.tryParse('$raw');
      if (value == null || !value.isFinite || value < 0) continue;
      final price = servicePriceForVehicleSize(service, size);
      if (lowest == null || price < lowest) lowest = price;
    }
  }
  return lowest;
}


/// Reverse geocoding is optional: the user's GPS fix remains useful even
/// when the platform has no native geocoding implementation.
Future<String?> customerCityFromCoordinates({
  required double latitude,
  required double longitude,
  required bool supportsReverseGeocoding,
  required Future<List<Placemark>> Function(double, double) reverseGeocode,
}) async {
  if (!supportsReverseGeocoding) return null;
  try {
    final places = await reverseGeocode(
      latitude,
      longitude,
    ).timeout(_locationCallTimeout);
    final place = places.firstOrNull;
    final locality = place?.locality?.trim();
    if (locality != null && locality.isNotEmpty) return locality;
    final district = place?.subAdministrativeArea?.trim();
    return district != null && district.isNotEmpty ? district : null;
  } catch (_) {
    // Reverse lookup failure must not discard a successful GPS fix.
    return null;
  }
}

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
  final _historyScrollController = ScrollController();
  List<Map<String, dynamic>> _tickets = [];
  CustomerTicketPage _historyPage = const CustomerTicketPage([], null);
  final List<CustomerTicketCursor?> _historyCursors = [null];
  int _historyPageIndex = 0;
  int _historyRequestId = 0;
  int _ticketsEpoch = 0;
  bool _loadingHistory = false;

  CustomerTicketQueries get _ticketQueries =>
      CustomerTicketQueries(widget.client, widget.user.id);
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
  bool _locationAttempted = false;
  bool _locating = false;
  bool _booking = false;
  String? _chosenWashId;
  final _sharedId = linkedWashId(Uri.base);
  Map<String, dynamic>? _sharedWash;
  bool _dismissedLink = false;
  bool _refreshingTickets = false, _stale=false;
  final _shops=<String,Map<String,dynamic>>{};
  Map<String, double> _visibleWashPrices = {};

  Future<void> _loadVisibleWashPrices(
    Iterable<Map<String, dynamic>> washes, int requestId,
  ) async {
    final ids = washes.map((w) => w['id']?.toString()).whereType<String>()
        .where((id) => id.isNotEmpty).toSet().toList();
    if (ids.isEmpty) return;
    try {
      // One bounded optional fetch for the visible page, never one query per card.
      final services = await widget.client.from('wash_services')
          .select('wash_id,price,price_sedan,price_suv,price_pickup,discount_percent')
          .inFilter('wash_id', ids).limit(1000).timeout(_initialQueryTimeout);
      if (!mounted || requestId != _washRequestId) return;
      if (services.length >= 1000) return; // An incomplete page cannot prove a minimum.
      final grouped = <String, List<Map<String, dynamic>>>{};
      for (final service in services) {
        final id = service['wash_id']?.toString();
        if (id != null) grouped.putIfAbsent(id, () => []).add(service);
      }
      final prices = <String, double>{};
      for (final entry in grouped.entries) {
        final price = lowestWashServicePrice(entry.value);
        if (price != null) prices[entry.key] = price;
      }
      setState(() => _visibleWashPrices = prices);
    } catch (_) {
      // Optional previews must not delay or hide the marketplace.
    }
  }

  Future<void> _remember(Iterable<Map<String,dynamic>> tickets) async {
    final ids=tickets.map((t)=>t['wash_id']?.toString()).whereType<String>().where((id)=>!_shops.containsKey(id)).toSet().toList();
    if(ids.isEmpty) return;
    try {
      for(var i=0;i<ids.length;i+=50){
        final rows=await widget.client.from('washes').select(customerWashSelectColumns).inFilter('id',ids.skip(i).take(50).toList()).timeout(_initialQueryTimeout);
        if(!mounted)return;
        setState(() {for(final row in rows){_shops[row['id'].toString()]=row;}});
      }
    } catch(_){if(mounted)setState(()=>_stale=true);}
  }


  @override
  void initState() {
    super.initState();
    _load();
    _clock = Timer.periodic(const Duration(seconds: 15), (_) {
      if (mounted) {
        setState(() {});
        unawaited(_refreshTickets());
      }
    });
  }

  @override
  void dispose() {
    _clock?.cancel();
    _washSearchDebounce?.cancel();
    _washSearchController.dispose();
    _historyScrollController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _loadError = null;
    });
    final requestId = ++_washRequestId;
    final ticketsEpoch = ++_ticketsEpoch;
    ++_historyRequestId;
    _loadingHistory = false;
    try {
      final results = await Future.wait([
        _fetchWashPage(0),
        _ticketQueries.current(),
        _ticketQueries.history(),
        widget.client
            .from('customer_favorites')
            .select()
            .eq('customer_id', widget.user.id)
            .timeout(_initialQueryTimeout),
        if (_sharedId != null)
          widget.client.rpc('booking_by_link',params:{'p_wash':_sharedId}).timeout(_initialQueryTimeout),
      ]);
      if (!mounted || ticketsEpoch != _ticketsEpoch) return;
      final washPage = results[0] as _WashPage;
      setState(() {
        if (requestId == _washRequestId) {
          _washes = washPage.rows;
          _visibleWashPrices = {};
          _washPage = 0;
          _hasMoreWashes = washPage.hasMore;
          _loadingWashes = false;
        }
        if (_sharedId != null) _sharedWash = results[4] as Map<String,dynamic>?;
        _tickets = (results[1] as List).cast<Map<String, dynamic>>();
        _historyPage = results[2] as CustomerTicketPage;
        _historyPageIndex = 0;
        _historyCursors
          ..clear()
          ..add(null);
        _favorites = (results[3] as List)
            .map((row) => row['wash_id']?.toString() ?? '')
            .where((id) => id.isNotEmpty)
            .toSet();
        _loading = false;
      });
      if (requestId == _washRequestId) {
        unawaited(_loadVisibleWashPrices([
          ...washPage.rows,
          ?_sharedWash,
        ], requestId));
      }
      unawaited(_remember([..._tickets,..._historyPage.rows]));
    } catch (error) {
      if (mounted && ticketsEpoch == _ticketsEpoch) {
        setState(() {
          _loading = false;
          _loadError = error;
        });
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.toString())));
      }
    }
    if (mounted && !_locationAttempted) unawaited(_detectLocation());
  }

  Future<void> _refreshTickets() async {
    if (_refreshingTickets || _loading) return;
    _refreshingTickets = true;
    final epoch = _ticketsEpoch;
    try {
      final next = await _ticketQueries.current();
      if (!mounted || _loading || epoch != _ticketsEpoch) return;
      final oldStatuses = {for (final ticket in _tickets) ticket['id']: ticket['status']};
      final ready = next.any((ticket) => ticket['status'] == 'ready' &&
          oldStatuses.containsKey(ticket['id']) && oldStatuses[ticket['id']] != 'ready');
      setState(() { _tickets = next; _stale=false; });
      unawaited(_remember(next));
      if (_tab == 1 && _historyPageIndex == 0 && !_loadingHistory) {
        unawaited(_loadHistoryPage(0, quiet: true));
      }
      if (ready) {
        unawaited(HapticFeedback.lightImpact());
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.l10n.text('ready'))),
        );
      }
    } catch (_) {
      if(mounted && epoch==_ticketsEpoch)setState(()=>_stale=true);
    } finally {
      _refreshingTickets = false;
    }
  }

  Future<void> _loadHistoryPage(int page, {bool quiet = false}) async {
    if (_loading || _loadingHistory || page < 0) return;
    final CustomerTicketCursor? cursor;
    if (page == _historyPageIndex + 1) {
      cursor = _historyPage.nextCursor;
      if (cursor == null) return;
    } else {
      if (page >= _historyCursors.length) return;
      cursor = _historyCursors[page];
    }
    final requestId = ++_historyRequestId;
    // Quiet polling preserves the current first page on a network failure.
    if (!quiet) setState(() => _loadingHistory = true);
    try {
      final result = await _ticketQueries.history(after: cursor);
      if (!mounted || requestId != _historyRequestId || _loading) return;
      setState(() {
        _historyPage = result;
        _historyPageIndex = page;
        if (_historyCursors.length > page + 1) {
          _historyCursors.removeRange(page + 1, _historyCursors.length);
        }
        if (_historyCursors.length == page) _historyCursors.add(cursor);
        _loadingHistory = false;
      });
      unawaited(_remember(result.rows));
      if (!quiet && _historyScrollController.hasClients) {
        _historyScrollController.jumpTo(0);
      }
    } catch (error) {
      if (!mounted || requestId != _historyRequestId) return;
      setState(()=>_stale=true);
      if (!quiet) {
        setState(() => _loadingHistory = false);
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.toString())));
      }
    }
  }

  Future<_WashPage> _fetchWashPage(int page) async {
    final search = _washSearchController.text.trim();
    final city = !_showAllCities && _city?.trim().isNotEmpty == true
        ? _city
        : null;
    final rows = await widget.client
        .rpc(
          'browse_washes',
          params: {
            'p_city': city,
            'p_lat':_position?.latitude,'p_lng':_position?.longitude,
            'p_search': search.isEmpty ? null : search,
            'p_offset': page * _washPageSize,
            'p_limit': _washPageSize + 1,
          },
        )
        .timeout(_initialQueryTimeout);
    final washes = (rows as List).cast<Map<String, dynamic>>();
    for(final w in washes){_shops[w['id'].toString()]=w;}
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
        _visibleWashPrices = {};
        _washPage = page;
        _hasMoreWashes = result.hasMore;
        _loadingWashes = false;
      });
      unawaited(_loadVisibleWashPrices([
        ...result.rows,
        ?_sharedWash,
      ], requestId));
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
    if (!mounted || _locating) return;
    _locationAttempted = true;
    setState(() {
      _locating = true;
      _locationMessage = null;
    });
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
      if (!mounted) return;
      // Commit the GPS fix immediately, before any optional city lookup.
      setState(() => _position = position);
      final detectedCity = await customerCityFromCoordinates(
        latitude: position.latitude,
        longitude: position.longitude,
        supportsReverseGeocoding: !kIsWeb,
        reverseGeocode: (latitude, longitude) =>
            Geocoding().placemarkFromCoordinates(latitude, longitude),
      );
      if (!mounted) return;

      setState(() {
        _city = detectedCity;
        _locationMessage = _city == null
            ? context.l10n.text('location_city_unknown')
            : null;
      });
      unawaited(_loadWashPage(0));
    } catch (_) {
      if (mounted) {
        setState(
          () => _locationMessage = context.l10n.text('location_update_failed'),
        );
      }
    } finally {
      if (mounted) setState(() => _locating = false);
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
      if (_position==null && favoriteOrder != 0) return favoriteOrder;
      final distanceA = _distanceTo(a);
      final distanceB = _distanceTo(b);
      if (distanceA != null && distanceB != null) {
        return distanceA.compareTo(distanceB);
      }
      // Known distances come before washes with missing GPS coordinates.
      if (distanceA != null) return -1;
      if (distanceB != null) return 1;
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
    if (position == null || (latitude == 0 && longitude == 0) || wash['latitude']==null || wash['longitude']==null) return null;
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
      if (CustomerTicketQueries.activeStatuses.contains(status)) {
        return true;
      }
      if (status == 'delivered') {
        if (ticket['rating'] != null) return false;
        final completed = dateTime(
          ticket['completed_at'] ?? ticket['created_at'],
        );
        return completed != null &&
            completed.isAfter(now.subtract(const Duration(hours: 6)));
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

  Future<List<Map<String, dynamic>>> _recentVehicleSuggestions() async {
    try {
      return await _ticketQueries.recentVehicles();
    } catch (_) {
      // Suggestions are optional; an interrupted lookup must not prevent a
      // booking. Reuse the known tickets while preserving their recency.
      final rows = [..._tickets, ..._historyPage.rows];
      rows.sort((a, b) => (dateTime(b['created_at']) ??
              DateTime.fromMillisecondsSinceEpoch(0))
          .compareTo(dateTime(a['created_at']) ??
              DateTime.fromMillisecondsSinceEpoch(0)));
      return rows;
    }
  }

  Future<void> _changeVisit(Map<String,dynamic> ticket,bool cancel) async {
    DateTime? next;
    if(!cancel){
      final now=DateTime.now();
      final date=await showDatePicker(context:context,firstDate:now,lastDate:now.add(const Duration(days:90)));
      if(!mounted||date==null)return;
      next=await chooseVisitTime(context,widget.client,ticket['wash_id'].toString(),date);
      if(!mounted||next==null)return;
      if(!next.isAfter(now)){
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(context.l10n.text('appointment_time_past'))));return;
      }
    }
    final label=context.l10n.text(cancel?'cancel_visit':'move_visit');
    final ok=await showDialog<bool>(context:context,builder:(c)=>AlertDialog(title:Text(label),
      content:Text("${ticket['plate_number']} ${next==null?'':shortDate(next)}"),
      actions:[TextButton(onPressed:()=>Navigator.pop(c),child:Text(context.l10n.text('cancel'))),
        FilledButton(onPressed:()=>Navigator.pop(c,true),child:Text(label))]));
    if(!mounted||ok!=true)return;
    try{
      await widget.client.rpc('change_my_visit',params:{'p_ticket':ticket['id'],'p_cancel':cancel,'p_when':next?.toUtc().toIso8601String()}).timeout(_initialQueryTimeout);
      if(mounted)await _load();
    }catch(_){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(context.l10n.text('sub_action_failed'))));}
  }

  Future<void> _book(Map<String, dynamic> wash,{Map<String,dynamic>? previous}) async {
    if (_booking) return;
    setState(() => _booking = true);
    try {
      final id = wash['id'].toString();
      final (fresh, services, recentVehicles) = await (
        widget.client.rpc('booking_by_link',params:{'p_wash':id}).timeout(_initialQueryTimeout),
        currentPackages(widget.client,id),
        _recentVehicleSuggestions(),
      ).wait;
      if (!mounted) return;
      if (fresh is! Map<String,dynamic> || fresh['is_open'] != true) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(context.l10n.text('booking_unavailable'))));
        return;
      }
      wash = fresh;
      if(services.isEmpty){
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(context.l10n.text('no_packages')))); return;
      }
      final token = await Navigator.of(context).push<String>(
        MaterialPageRoute(
          fullscreenDialog: true,
          builder: (context) => BookAppointmentPage(
            wash: wash,
            services: services,
            user: widget.user,
            recentTickets: recentVehicles, previous:previous,client:widget.client,
            onSubmit: (draft, requestId) => _submitBooking(wash, draft, requestId),
          ),
        ),
      );
      if (token == null || !mounted) return;
      unawaited(HapticFeedback.lightImpact());
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.text(wash['slot_minutes']==null?'pending_visit':'appointment_booked'))),
      );
      if (token.isNotEmpty) await _showTrackingLink(token);
      if (mounted) await _load();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(error.toString())),
        );
      }
    } finally {
      if (mounted) setState(() => _booking = false);
    }
  }

  Future<String> _submitBooking(Map<String, dynamic> wash, AppointmentDraft result, String requestId) async {
    try {
      final insertedTicket = await widget.client.from('wash_tickets').insert({
        'client_request_id': requestId,
        'wash_id': wash['id'],
        'customer_id': widget.user.id,
        'customer_name': result.customerName,
        'customer_phone': result.pickupAddress==null ? result.customerPhone : '+${normalizedTrackingPhone(result.customerPhone)}',
        'plate_number': result.plate.toUpperCase(),
        'car_info': result.carInfo.isEmpty ? null : result.carInfo,
        if (result.pickupAddress != null) 'pickup_address': result.pickupAddress,
        'car_size': result.carSize,
        'service_name': result.serviceName,
        'service_names': result.serviceNames,
        'price': result.price,
        'status': 'booked',
        'is_appointment': true,
        'scheduled_time': result.scheduledTime.toUtc().toIso8601String(),
        'notes': result.notes.isEmpty ? null : result.notes,
        if (result.pickupLat != null) 'pickup_lat': result.pickupLat,
        if (result.pickupLng != null) 'pickup_lng': result.pickupLng,
        if (result.pickupEndTime != null)
          'pickup_end_time': result.pickupEndTime!.toUtc().toIso8601String(),
      }).select('track_token').single().timeout(_initialQueryTimeout);
      return insertedTicket['track_token']?.toString() ?? '';
    } catch (_) {
      // Unique client_request_id makes a retry safe even if the server saved
      // the booking but the network response was lost.
      final existing = await widget.client.from('wash_tickets')
          .select('track_token').eq('customer_id', widget.user.id)
          .eq('wash_id', wash['id']).eq('client_request_id', requestId)
          .maybeSingle().timeout(_initialQueryTimeout);
      if (existing != null) return existing['track_token']?.toString() ?? '';
      rethrow;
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
          context.l10n.text(_tab == 0 ? 'find_wash' : _tab == 1 ? 'wash_history' : 'settings'),
        ),
        actions: [
          IconButton(
            tooltip: context.l10n.text('refresh_location'),
            onPressed: _locating ? null : _detectLocation,
            icon: const Icon(Icons.my_location),
          ),
          const PwaInstallAction(),

        ],
      ),
      body: WashDoodleBackground(
        child: PanelMotion(index: _tab, child: IndexedStack(index: _tab == 2 ? 1 : 0, children: [
          _loading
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
            : IndexedStack(index: _tab == 1 ? 1 : 0, children: [_discover(), _history()]),
          AccountSettingsPanel(client: widget.client),
        ])),
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (index) {
          setState(() => _tab = index);
          if (index == 1 && _historyPageIndex == 0) {
            unawaited(_loadHistoryPage(0, quiet: true));
          }
        },
        destinations: [
          NavigationDestination(
            icon: Icon(Icons.search),
            label: context.l10n.text('nearby_washes'),
          ),
          NavigationDestination(
            icon: Icon(Icons.history),
            label: context.l10n.text('wash_history'),
          ),
          NavigationDestination(
            icon: Icon(Icons.settings_outlined),
            selectedIcon: Icon(Icons.settings),
            label: context.l10n.text('settings'),
          ),
        ],
      ),
    );
  }

  Widget _discover() {
    final tickets = _currentTickets;
    final visible = _visibleWashes;
    final linked = _dismissedLink ? null : _sharedWash;
    final open = [
      if (linked != null && linked['is_open']==true) linked,
      for (final wash in visible)
        if (wash['id']!=linked?['id'] && wash['is_open']==true) wash,
    ];
    final chosen = open.where((w)=>w['id']==_chosenWashId).firstOrNull ?? open.firstOrNull;
    final typing = MediaQuery.viewInsetsOf(context).bottom > 0;
    return Column(children:[
      Expanded(child:RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          if(_stale) Text(context.l10n.text('stale_data')),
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
                      ? '1 · ${context.l10n.text('car_washes')}'
                      : '1 · ${context.l10n.text('car_washes_near').replaceAll('{city}', _city!)}',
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
                style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant, fontSize: 14),
              ),
            ),
          if (_sharedId != null && !_dismissedLink) ...[
            Row(children: [
              const Icon(Icons.link),const SizedBox(width:8),
              Expanded(child: Text(_sharedWash == null ? context.l10n.text('booking_unavailable') : context.l10n.text('car_wash'))),
              IconButton(onPressed:()=>setState(()=>_dismissedLink=true),icon:const Icon(Icons.close)),
            ]),
            if (linked != null) _washCard(linked,chosen?['id']==linked['id']),
          ],
          for (final wash in visible)
            if (wash['id'] != linked?['id']) _washCard(wash,chosen?['id']==wash['id']),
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
          if (visible.isEmpty && linked==null)
            Padding(
              padding: const EdgeInsets.only(top: 40),
              child: Center(child: Text(context.l10n.text('no_wash_match'))),
            ),
        ],
      ),
    )),
    if(chosen!=null && !typing)
      Padding(padding:const EdgeInsets.fromLTRB(12,4,12,8), child:Row(children:[
        Expanded(flex: 2,child:Text(chosen['name']?.toString()??'',maxLines:2,overflow:TextOverflow.ellipsis,
          style:Theme.of(context).textTheme.titleSmall)),
        const SizedBox(width:8),
        Expanded(flex: 3,child:FilledButton.icon(
          key:const ValueKey('marketplace-book'),
          style:FilledButton.styleFrom(minimumSize:const Size(48,48)),
          onPressed:_booking||_loadingWashes ? null : ()=>_book(chosen),
          icon:_booking?const SizedBox.square(dimension:16,child:CircularProgressIndicator(strokeWidth:2)):const Icon(Icons.event_available),
          label:Text(context.l10n.text('book')),
        )),
      ])),
    ]);
  }

  Widget _orderCard(Map<String, dynamic> ticket) {
    final status = ticket['status']?.toString() ?? 'waiting';
    final wash = _shops[ticket['wash_id']?.toString()];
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
              '${money(ticket['price'])}',
              style: const TextStyle(color: Colors.white),
            ),
            const SizedBox(height: 8),
            TicketStageTimeline(ticket: ticket, foreground: Colors.white),
            if (status == 'booked')
              Text("${shortDate(ticket['scheduled_time'])} · ${context.l10n.text(ticket['visit_accepted_at']==null?'pending_visit':'confirmed_visit')}",  style: const TextStyle(color: Colors.white)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: () => _inquire(ticket),
                  style: OutlinedButton.styleFrom(
                    backgroundColor: dashboardPanelRaised,
                    foregroundColor: dashboardText,
                  ),
                  icon: const Icon(Icons.chat_bubble_outline),
                  label: Text(context.l10n.text('inquire_add_note')),
                ),
                if(ticket['track_token']!=null) IconButton(tooltip:context.l10n.text('tracking_link'),onPressed:()=>_showTrackingLink(ticket['track_token'].toString()),icon:const Icon(Icons.link,color:Colors.white)),
                if(wash?['phone']?.toString().isNotEmpty==true) IconButton(onPressed:()=>launchExternal(context,Uri(scheme:'tel',path:wash!['phone'].toString())),icon:const Icon(Icons.phone,color:Colors.white)),
                if(status=='booked') for(final cancel in [false,true])
                  TextButton(onPressed:()=>_changeVisit(ticket,cancel),child:Text(context.l10n.text(cancel?'cancel_visit':'move_visit'),style:const TextStyle(color:Colors.white))),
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

  Widget _washStatusBadge(IconData icon, String label, Color color) =>
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        decoration: BoxDecoration(
          color: dashboardPanelRaised,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: color, size: 17),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                label,
                style: const TextStyle(color: dashboardText, fontSize: 14),
              ),
            ),
          ],
        ),
      );

  Widget _washCard(Map<String, dynamic> wash, bool selected) {
    final id = wash['id'].toString();
    final favorite = _favorites.contains(id);
    final distance = _distanceTo(wash);
    final open = wash['is_open']==true;
    void choose(){
      fw.FocusScope.of(context).unfocus();
      setState(()=>_chosenWashId=id);
    }
    return Card(
      clipBehavior: Clip.antiAlias,
      shape:selected?RoundedRectangleBorder(borderRadius:BorderRadius.circular(16),
        side:BorderSide(color:Theme.of(context).colorScheme.primary,width:2)):null,
      child: InkWell(onTap:open?choose:null,child: Padding(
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
                    color: favorite ? Theme.of(context).colorScheme.error : null,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                _washStatusBadge(
                  wash['is_open'] == true
                      ? Icons.check_circle
                      : Icons.cancel_outlined,
                  context.l10n.text(wash['is_open'] == true ? 'open' : 'closed'),
                  wash['is_open'] == true ? dashboardSuccess : dashboardDanger,
                ),
                if (wash['is_busy'] == true)
                  _washStatusBadge(
                    Icons.hourglass_bottom,
                    context.l10n.text('busy'),
                    dashboardGold,
                  ),
                _washStatusBadge(
                  Icons.star,
                  '${wash['rating'] ?? '—'} (${wash['rating_count'] ?? 0})',
                  dashboardGold,
                ),
              ],
            ),
            if (_visibleWashPrices[id] != null)
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    context.l10n.text('wash_from_price').replaceAll('{price}', money(_visibleWashPrices[id])),
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
              ),
            if(wash['working_hours']?.toString().trim().isNotEmpty==true)
              Text("${context.l10n.text('hours')} · ${wash['working_hours']}"),
            if(wash['is_open']==true)
              if(wash['slot_minutes']==null)
                Text(context.l10n.bookingText('manual'))
              else
                NextVisit(key:ValueKey((id,_washRequestId)),client:widget.client,wash:id),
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
                    style: TextStyle(color: dashboardBlue),
                  ),
                ),
              ),
            const Divider(height: 24),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: OutlinedButton.icon(
                  label: Text(context.l10n.text('call'), textAlign: TextAlign.center),
                  onPressed: () {
                    final phone = wash['phone']?.toString() ?? '';
                    if (phone.isNotEmpty) {
                      launchExternal(context, Uri(scheme: 'tel', path: phone));
                    }
                  },
                  icon: const Icon(Icons.call_outlined),
                )),
                const SizedBox(width: 8),
                Expanded(child: OutlinedButton.icon(
                  label: Text(context.l10n.text('directions'), textAlign: TextAlign.center),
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
                )),
              ],
            ),
            if(selected)
              Padding(padding:const EdgeInsets.only(top:6),child:Wrap(
                spacing:6,alignment:WrapAlignment.center,children:[
                  Icon(Icons.check_circle,size:18,color:Theme.of(context).colorScheme.primary),
                  Text(context.l10n.bookingText('selected')),
                ]))
            else if(open)
              TextButton.icon(onPressed:choose,icon:const Icon(Icons.radio_button_unchecked),
                label:Text(context.l10n.bookingText('choose'))),
          ],
        ),
      )),
    );
  }

  Widget _history() {
    final history = _historyPage.rows;
    return Column(
      children: [
        if (_loadingHistory) const LinearProgressIndicator(),
        Expanded(
          child: RefreshIndicator(
            onRefresh: _load,
            child: ListView(
              controller: _historyScrollController,
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.all(12),
              children: [
                if (history.isEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 60),
                    child: Center(child: Text(context.l10n.text('history_empty'))),
                  ),
                for (final ticket in history)
                  Card(child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
                  ExpansionTile(
                    leading: const Icon(Icons.directions_car_outlined),
                    title: Text('${ticket['plate_number'] ?? '—'} · ${ticketServiceLabel(ticket)}'),
                    subtitle: Text(
                      '${shortDate(ticket['completed_at'] ?? ticket['created_at'])}'
                      ' · ${paymentMethodLabel(context.l10n, ticket['payment_method'])}'
                      ' · ${money(ticket['price'])}',
                    ),
                    children: [
                      Text(context.l10n.text(ticket['status'].toString())),
                      Padding(
                        padding: const EdgeInsets.all(12),
                        child: TicketStageTimeline(ticket: ticket, foreground:Theme.of(context).colorScheme.onSurface),
                      ),
                    ],
                  ),
                  if(_shops[ticket['wash_id']] case final shop?)
                    Padding(padding:const EdgeInsets.fromLTRB(12,0,12,8),child:Wrap(
                      alignment:WrapAlignment.spaceBetween,crossAxisAlignment:WrapCrossAlignment.center,spacing:8,
                      children:[
                        Text(shop['name']?.toString()??''),
                        FilledButton.tonalIcon(onPressed:!_booking?()=>_book(shop,previous:ticket):null,
                          icon:const Icon(Icons.replay,size:18),label:Text(context.l10n.text('repeat_visit'))),
                      ],
                    )),
                  ])),
              ],
            ),
          ),
        ),
        if (history.isNotEmpty || _historyPageIndex > 0)
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(
                key: const ValueKey('customer-history-previous'),
                tooltip: context.l10n.text('previous_page'),
                onPressed: _historyPageIndex > 0 && !_loadingHistory
                    ? () => _loadHistoryPage(_historyPageIndex - 1)
                    : null,
                icon: const Icon(Icons.chevron_left),
              ),
              Text('${_historyPageIndex + 1}'),
              IconButton(
                key: const ValueKey('customer-history-next'),
                tooltip: context.l10n.text('next_page'),
                onPressed: _historyPage.nextCursor != null && !_loadingHistory
                    ? () => _loadHistoryPage(_historyPageIndex + 1)
                    : null,
                icon: const Icon(Icons.chevron_right),
              ),
            ],
          ),
      ],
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

class AppointmentDraft {
  const AppointmentDraft({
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
    required this.pickupLat,
    required this.pickupLng,
    required this.pickupEndTime,
    required this.notes,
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
  final double? pickupLat;
  final double? pickupLng;
  final DateTime? pickupEndTime;
  final String notes;
}

Future<DateTime?> chooseVisitTime(BuildContext context,SupabaseClient? client,String wash,DateTime date)async{
  if(client!=null){
    try{
      final times=await client.rpc('available_visit_times',params:{
        'p_wash':wash,'p_day':date.toIso8601String().substring(0,10),
      }).timeout(_initialQueryTimeout);
      if(!context.mounted)return null;
      if(times is List){
        if(times.isEmpty){
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(context.l10n.text('slot_taken'))));
          return null;
        }
        return await showDialog<DateTime>(context:context,builder:(c)=>SimpleDialog(
          title:Text(context.l10n.text('choose_appointment_time')),children:[
            for(final time in times)SimpleDialogOption(
              onPressed:()=>Navigator.pop(c,dateTime(time)),child:Text(shortDate(time))),
          ]));
      }
    }catch(_){
      if(context.mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(context.l10n.text('sub_action_failed'))));
      return null;
    }
  }
  if(!context.mounted)return null;
  final time=await showTimePicker(context:context,initialTime:TimeOfDay.fromDateTime(DateTime.now().add(const Duration(hours:1))));
  if(time==null)return null;
  return DateTime(date.year,date.month,date.day,time.hour,time.minute);
}

class BookAppointmentPage extends StatefulWidget {
  const BookAppointmentPage({
    super.key,
    required this.wash,
    required this.services,
    required this.user,
    required this.recentTickets, this.previous,this.client,
    required this.onSubmit,
  });

  final Map<String, dynamic> wash;
  final List<Map<String, dynamic>> services;
  final User user;
  final List<Map<String, dynamic>> recentTickets;
  final Map<String,dynamic>? previous;
  final SupabaseClient? client;
  final Future<String> Function(AppointmentDraft, String) onSubmit;

  @override
  State<BookAppointmentPage> createState() => _BookAppointmentPageState();
}

class _BookAppointmentPageState extends State<BookAppointmentPage> {
  final _plate = TextEditingController();
  final _customerName = TextEditingController();
  final _customerPhone = TextEditingController();
  final _brandModel = TextEditingController();
  final _pickupAddress = TextEditingController();
  final _notes = TextEditingController();
  String? _size;
  final Set<String> _services = {};
  DateTime? _scheduled;
  DateTime? _pickupEndTime;
  double? _pickupLat;
  double? _pickupLng;
  late List<ServiceRow> _catalogue;
  bool _changed = false;
  int _scheduleRevision = 0;
  BookingQuote get _quote => BookingQuote(_catalogue,_services,_size??'',_pickupRequested);
  bool _pickupRequested = false;
  bool _saving = false;
  int _bookingStep = 0;
  bool _suggestedSize = false;
  final _requestId = newClientRequestId();

  List<Map<String, dynamic>> get _recentVehicles {
    final seen = <String>{};
    return widget.recentTickets.where((row) {
      final plate = row['plate_number']?.toString().trim() ?? '';
      return plate.isNotEmpty && seen.add(vehicleSearchKey(plate));
    }).take(5).toList();
  }

  void _prefill(){
    final t=widget.previous;
    if(t!=null){
      _selectRecent(t);
      final name=t['customer_name']?.toString().trim()??'';
      final phone=t['customer_phone']?.toString().trim()??'';
      if(name.isNotEmpty)_customerName.text=name;
      if(phone.isNotEmpty)_customerPhone.text=phone;
      final names=previousPackages(t);
      _services.addAll(_catalogue.where((s)=>names.contains(s['name'])).map((s)=>s['name'].toString()));
      _changed=_services.length!=names.length;
      if(_changed)_services.clear();
      // History is a shortcut to the review, never to automatic submission.
      if (!_changed && _canAdvance) _bookingStep = 1;
    }
  }

  void _selectRecent(Map<String, dynamic> row) {
    _plate.text = row['plate_number']?.toString() ?? '';
    _brandModel.text = row['car_info']?.toString() ?? '';
    final size = row['car_size']?.toString();
    setState(() {
      _size = const ['sedan','suv','pickup'].contains(size) ? size : suggestedCarSize(_brandModel.text);
      _suggestedSize = _size != null;
    });
  }

  void _matchRecentPlate(String value) {
    final match = _recentVehicles.where((row) =>
      vehicleSearchKey(row['plate_number']?.toString() ?? '') == vehicleSearchKey(value)).firstOrNull;
    if (match != null && _brandModel.text.trim().isEmpty && _size == null) {
      _selectRecent(match);
    } else {
      setState(() {});
    }
  }

  void _suggestSize(String info) {
    if(_size!=null&&!_suggestedSize)return;
    final guess = suggestedCarSize(info);
    if (guess == null && _suggestedSize) {
      setState(() { _size = null; _suggestedSize = false; });
      return;
    }
    if (guess != null && _size != guess) {
      setState(() {
        _size = guess;
        _suggestedSize = true;
      });
    }
  }

  bool get _canAdvance =>
      !_saving &&
      _plate.text.trim().isNotEmpty &&
      _size != null &&
      _services.isNotEmpty;

  void _showBookingStep(int step) {
    if (_saving || (step == 1 && !_canAdvance)) return;
    fw.FocusScope.of(context).unfocus();
    setState(() {
      _bookingStep = step;
      if (step == 0) {
        ++_slotLookupGeneration;
        _findingNextSlot = false;
      }
    });
  }

  bool get _canSubmit =>
      !_saving && !_findingNextSlot &&
      _plate.text.trim().isNotEmpty &&
      _size != null && _services.isNotEmpty &&
      _customerName.text.trim().isNotEmpty &&
      _scheduled != null && _scheduled!.isAfter(DateTime.now()) &&
      (!_pickupRequested || (_pickupAddress.text.trim().length>=5 && normalizedTrackingPhone(_customerPhone.text)!=null && _pickupEndTime != null));

  Future<void> _submit() async {
    if (!_canSubmit) return;
    final draft = AppointmentDraft(
      plate: _plate.text.trim().toUpperCase(),
      customerName: _customerName.text.trim(),
      customerPhone: _customerPhone.text.trim(),
      carInfo: _brandModel.text.trim(),
      pickupAddress: _pickupRequested ? _pickupAddress.text.trim() : null,
      carSize: _size!,
      serviceName: _services.first,
      serviceNames: _services.toList(),
      price: _quote.total,
      scheduledTime: _scheduled!,
      pickupLat: _pickupRequested ? _pickupLat : null,
      pickupLng: _pickupRequested ? _pickupLng : null,
      pickupEndTime: _pickupRequested ? _pickupEndTime : null,
      notes: _notes.text.trim(),
    );
    setState(() => _saving = true);
    try {
      final client=widget.client;
      if(client!=null){
        final current=await currentPackages(client,widget.wash['id'].toString());
        if(!mounted)return;
        if(!_quote.matches(BookingQuote(current,_services,_size!,_pickupRequested))){
          setState((){
            _catalogue=current;
            if(_services.any((name)=>!current.any((s)=>s['name']==name)))_services.clear();
            if(_services.isEmpty)_bookingStep=0;
            _changed=true;
          });
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(context.l10n.bookingText('changed'))));
          return;
        }
      }
      final token = await widget.onSubmit(draft, _requestId);
      if (mounted) Navigator.pop(context, token);
    } catch (error) {
      if (mounted) {
        final taken=error.toString().contains('VISIT_UNAVAILABLE');
        if(taken)setState((){_scheduled=null;_pickupEndTime=null;_scheduleRevision++;});
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(context.l10n.text(taken?'slot_taken':'sub_action_failed'))));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  void initState() {
    super.initState();
    _customerName.text =
        widget.user.userMetadata?['full_name']?.toString() ?? '';
    _customerPhone.text = widget.user.userMetadata?['phone']?.toString() ?? '';
    _catalogue=widget.services;
    _prefill();
  }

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

  bool _findingNextSlot = false;
  int _slotLookupGeneration = 0;

  Future<void> _pickNextAvailable() async {
    if (_findingNextSlot || widget.client == null || widget.wash['slot_minutes'] == null) return;
    final generation = ++_slotLookupGeneration;
    setState(() => _findingNextSlot = true);
    try {
      final now = DateTime.now();
      // Turkey's time zone is UTC+3 all year; query the wash's calendar, not
      // the visitor device's local date when roaming.
      final turkey = DateTime.now().toUtc().add(const Duration(hours: 3));
      for (var day = 0; day < 7; day++) {
        final date = DateTime.utc(turkey.year, turkey.month, turkey.day + day);
        final times = await widget.client!.rpc('available_visit_times', params: {
          'p_wash': widget.wash['id'].toString(),
          'p_day': date.toIso8601String().substring(0, 10),
        }).timeout(_initialQueryTimeout);
        if (!mounted || _bookingStep != 1 || generation != _slotLookupGeneration) return;
        if (times is! List) break;
        final slots = times.map(dateTime).whereType<DateTime>()
            .where((time) => time.isAfter(now)).toList()..sort();
        if (slots.isNotEmpty) {
          setState(() {
            _scheduled = slots.first;
            _pickupEndTime = null;
          });
          return;
        }
      }
      if (mounted && _bookingStep == 1 && generation == _slotLookupGeneration) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.l10n.text('slot_taken'))),
        );
      }
    } catch (_) {
      if (mounted && generation == _slotLookupGeneration) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.l10n.text('sub_action_failed'))),
        );
      }
    } finally {
      if (mounted && generation == _slotLookupGeneration) setState(() => _findingNextSlot = false);
    }
  }

  Future<void> _pickDateTime() async {
    final date = await showDatePicker(
      context: context,
      firstDate: DateTime.now(),
      lastDate: DateTime.now().add(const Duration(days: 90)),
      initialDate: DateTime.now().add(const Duration(days: 1)),
    );
    if (!mounted || date == null) return;
    final scheduled=await chooseVisitTime(context,widget.client,widget.wash['id'].toString(),date);
    if(!mounted||scheduled==null)return;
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
      }
      if (!mounted) return;
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        throw StateError(context.l10n.text('location_access_denied'));
      }
      final position = await Geolocator.getCurrentPosition().timeout(
        _locationCallTimeout,
      );
      if (!mounted) return;
      setState(() {
        _pickupLat = position.latitude;
        _pickupLng = position.longitude;
      });
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(error.toString())),
        );
      }
    }
  }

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
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.text('appointment_time_past'))),
      );
      return;
    }
    setState(() => _pickupEndTime = end);
  }

  Widget _earliestButton() => TextButton.icon(
    key: const ValueKey('booking-next-available'),
    onPressed: _findingNextSlot || _saving ? null : _pickNextAvailable,
    icon: _findingNextSlot
        ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
        : const Icon(Icons.bolt_outlined),
    label: Text(context.l10n.text('booking_next_available')),
  );

  Widget _timeOptions(){
    final l=context.l10n;
    final client=widget.client;
    final quick=client!=null && widget.wash['slot_minutes']!=null;
    return Wrap(spacing:8,crossAxisAlignment:WrapCrossAlignment.center,children:[
      if(quick && _scheduled==null)
        NextVisit(key:ValueKey(_scheduleRevision),client:client,wash:widget.wash['id'].toString(),
          extendedSearch:_earliestButton(),
          select:(slot)=>setState((){_scheduled=slot;_pickupEndTime=null;})),
      if(_scheduled!=null)
        Text(shortDate(_scheduled), textDirection:TextDirection.ltr,style:Theme.of(context).textTheme.titleMedium),
      OutlinedButton.icon(
        onPressed:_findingNextSlot?null:_pickDateTime,
        icon:const Icon(Icons.schedule),
        label:Text(quick || _scheduled!=null? l.bookingText('another'):l.text('choose_appointment_time'))),
      if(quick && _scheduled!=null)_earliestButton(),
    ]);
  }

  Widget _breakdown(){
    final q=_quote;
    final l=context.l10n;
    Widget line(String name,String value)=>Row(children:[
      Expanded(child:Text(name)),Text(value,textDirection:TextDirection.ltr)
    ]);
    return Padding(padding:const EdgeInsets.symmetric(vertical:8),child:Column(children:[
      line('${l.text('service')} · ${l.text(_size!)}',money(q.baseCents/100)),
      if(q.baseCents>q.netCents)line(l.bookingText('discount'),'-${money((q.baseCents-q.netCents)/100)}'),
      if(_pickupRequested)line(l.bookingText('fee'),money(q.feeCents/100)),
      const Divider(),
      line(l.bookingText('total'),money(q.total)),
      if(estimatedBookingMinutes(_catalogue,_services) case final minutes?)
        line(l.bookingText('duration'),'≈ $minutes ${l.text('minutes_short')}'),
    ]));
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_saving && _bookingStep == 0,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop && !_saving && _bookingStep == 1) _showBookingStep(0);
    },
    child: Scaffold(
    appBar: AppBar(
      automaticallyImplyLeading: !_saving && _bookingStep == 0,
      leading: !_saving && _bookingStep == 1
          ? IconButton(tooltip: MaterialLocalizations.of(context).backButtonTooltip, icon: const Icon(Icons.arrow_back), onPressed: () => _showBookingStep(0))
          : null,
      title: Text(context.l10n.text('book_at').replaceAll('{wash}',
          widget.wash['name']?.toString() ?? context.l10n.text('wash'))),
    ),
    body: SafeArea(
      child: Column(
        children: [
          if (MediaQuery.viewInsetsOf(context).bottom==0)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 2),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('${_bookingStep + 2}/3 · ${context.l10n.text(_bookingStep == 0 ? 'booking_vehicle_services' : 'booking_time_confirm')}',
                    style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 6),
                LinearProgressIndicator(value: (_bookingStep + 2) / 3),
              ],
            ),
          ),
          Expanded(
            child: IgnorePointer(
              ignoring: _saving,
              child: ListView(
                key: ValueKey('booking-step-$_bookingStep'),
                padding: const EdgeInsets.all(16),
                children: [
          if (_bookingStep == 0) ...[
          if(widget.wash['working_hours']!=null) Text("${context.l10n.text('hours')} · ${widget.wash['working_hours']}"),
          if(_changed)Text(context.l10n.bookingText('changed'),style:TextStyle(color:Theme.of(context).colorScheme.error)),
          if (_recentVehicles.isNotEmpty) ...[
            Text(context.l10n.text('recent_vehicles'),
                style: Theme.of(context).textTheme.titleSmall),
            Wrap(
              spacing: 8,
              children: [
                for (final row in _recentVehicles)
                  ActionChip(
                    avatar: const Icon(Icons.directions_car, size: 16),
                    label: Text(row['plate_number'].toString()),
                    onPressed: () => _selectRecent(row),
                  ),
              ],
            ),
            const SizedBox(height: 10),
          ],
          TextField(
            controller: _plate,
            textCapitalization: TextCapitalization.characters,
            onChanged: _matchRecentPlate,
            decoration: InputDecoration(
              labelText: context.l10n.text('plate_number'),
            ),
          ),
          const SizedBox(height: 10),
          VehicleIdentityField(controller: _brandModel, onSelected: _suggestSize),
          const SizedBox(height: 10),
          DropdownButtonFormField<String>(
            key: ValueKey(_size),
            initialValue: _size,
            decoration: InputDecoration(
              labelText: context.l10n.text('car_size'),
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
                _size = value;
                _suggestedSize = false;
              });
            },
          ),
          const SizedBox(height: 10),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: Text(context.l10n.text('service')),
          ),
          if(_catalogue.isEmpty)Text(context.l10n.text('no_packages')),
          for (final service in _catalogue)
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: _services.contains(service['name']?.toString()),
              title: Text(service['name']?.toString() ?? ''),
              subtitle: Text(_size==null?context.l10n.text('car_size'):[
                money(servicePriceForVehicleSize(service, _size)),
                if(asDouble(service['estimated_minutes'])>0)
                  "${service['estimated_minutes']} ${context.l10n.text('minutes_short')}",
                if(asDouble(service['discount_percent'])>0)
                  context.l10n.text('discount_offer').replaceAll('{percent}',percentageText(service['discount_percent'])),
              ].join(' · ')),
              dense: true,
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
              },
            ),
          if (_size!=null && _services.isNotEmpty)_breakdown(),
          ] else ...[
          Card(child:Padding(
            padding:const EdgeInsets.symmetric(horizontal:12,vertical:8),
            child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
              Wrap(spacing:8,crossAxisAlignment:WrapCrossAlignment.center,children:[
                Text(_plate.text.trim(),textDirection:TextDirection.ltr,style:Theme.of(context).textTheme.titleMedium),
                if(_brandModel.text.isNotEmpty)Text(_brandModel.text),
              ]),
              for(final name in _services)Text(name),
              _breakdown(),
              TextButton.icon(onPressed:_saving?null:()=>_showBookingStep(0),
                icon:const Icon(Icons.edit_outlined),label:Text(context.l10n.text('booking_edit_selection'))),
            ]),
          )),
          if(widget.wash['slot_minutes']==null)Text(context.l10n.bookingText('manual')),
          _timeOptions(),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(context.l10n.text('request_pickup')),
            subtitle: Text(
              context.l10n
                  .text('pickup_fee_label')
                  .replaceAll('{fee}', money(maxPickupDeliveryFee(_catalogue,_services))),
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
          const SizedBox(height: 12),
          LayoutBuilder(builder: (context, constraints) {
            final name = TextField(
              controller: _customerName, onChanged: (_) => setState(() {}),
              decoration: InputDecoration(labelText: context.l10n.text('customer_name_short_required')),
            );
            final phone = TextField(
              controller: _customerPhone, onChanged:(_)=>setState((){}), keyboardType: TextInputType.phone,
              decoration: InputDecoration(labelText: context.l10n.text(_pickupRequested?'valid_phone_required':'customer_phone_short_optional')),
            );
            final narrow = !constraints.maxWidth.isFinite || constraints.maxWidth < 260 || MediaQuery.textScalerOf(context).scale(14) > 21;
            return narrow
                ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [name, const SizedBox(height: 8), phone])
                : Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: name), const SizedBox(width: 8), Expanded(child: phone)]);
          }),
          const SizedBox(height: 10),
          TextField(
            controller: _notes,
            minLines: 1,
            maxLines: 3,
            decoration: InputDecoration(labelText: context.l10n.text('notes_optional')),
          ),
          ],
                ],
              ),
            ),
          ),
          Material(
            elevation: 4,
            child: Padding(
              padding: MediaQuery.viewInsetsOf(context).bottom>0
                  ? const EdgeInsets.symmetric(horizontal:12,vertical:2)
                  : const EdgeInsets.fromLTRB(16, 10, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if(MediaQuery.viewInsetsOf(context).bottom==0)...[
                  if (_bookingStep == 0 && !_canAdvance)
                    Text(context.l10n.text(_plate.text.trim().isEmpty ? 'plate_number' : _size == null ? 'car_size' : 'service_package'),
                        style: Theme.of(context).textTheme.bodySmall),
                  if(_bookingStep == 1 && !_canSubmit&&!_saving)
                    Text(_pickupRequested && normalizedTrackingPhone(_customerPhone.text)==null?context.l10n.text('valid_phone_required'):
                      _pickupRequested && _pickupAddress.text.trim().length<5?context.l10n.text('pickup_address_required'):
                      _plate.text.trim().isEmpty?context.l10n.text('plate_number'):_size==null?context.l10n.text('car_size'):
                      _services.isEmpty?context.l10n.text('service_package'):_customerName.text.trim().isEmpty?context.l10n.text('customer_name_short_required'):
                      context.l10n.text(_scheduled!=null && _scheduled!.isAfter(DateTime.now()) && _pickupRequested?'pickup_window_end':'choose_appointment_time'),style:Theme.of(context).textTheme.bodySmall),
                  if(_size!=null && _services.isNotEmpty)
                    Text('${context.l10n.bookingText('total')}  ${money(_quote.total)}',
                      style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 8),
                  ],
                  FilledButton.icon(
                    key: const ValueKey('booking-primary-action'),
                    style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
                    onPressed: _bookingStep == 0
                        ? (_canAdvance ? () => _showBookingStep(1) : null)
                        : (_canSubmit ? _submit : null),
                    icon: _saving
                        ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.event_available),
                    label: Text(context.l10n.text(_saving ? 'booking_in_progress' : _bookingStep == 0 ? 'booking_continue' : 'book')),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    ),
    ),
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
  bool _refreshing = false, _trackingStale=false;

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
    _clock = Timer.periodic(const Duration(seconds: 15), (_) async {
      if (_refreshing) return;
      _refreshing = true;
      try {
        final fresh = await _load();
        if (mounted && fresh != null) {
          setState(() { _trackingStale=false; _ticket = Future.value(fresh); });
        }
      } catch (_) {
        if(mounted)setState(()=>_trackingStale=true);
      } finally {
        _refreshing = false;
      }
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
              return SingleChildScrollView(child:_trackingCard(ticket));
            },
          ),
        ),
      ),
    ),
  );

  Widget _trackingCard(Map<String, dynamic> ticket) {
    final status = ticket['status']?.toString() ?? 'waiting';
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
              if(_trackingStale) Text(context.l10n.text('stale_data'),style:const TextStyle(color:Colors.white)),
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
              const SizedBox(height: 12),
              TicketStageTimeline(ticket: ticket, foreground: Colors.white),
              const SizedBox(height: 14),
              OutlinedButton.icon(
                onPressed: () => _sendInquiry(ticket),
                style: OutlinedButton.styleFrom(
                  backgroundColor: dashboardPanelRaised,
                  foregroundColor: dashboardText,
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
                        backgroundColor: dashboardPanelRaised,
                        foregroundColor: dashboardText,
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
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.l10n.text('inquiry_sent'))),
        );
        setState(() { _ticket = _load(); });
      }
    } catch (error) {
      debugPrint('Error sending inquiry: $error');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.l10n.text('operation_error'))),
        );
      }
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
                  if (mounted) setState(() { _ticket = _load(); });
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
