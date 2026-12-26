import 'dart:async';

import 'package:geocoding/geocoding.dart';
import 'package:geolocator/geolocator.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'app_language.dart';
import 'app_localizations.dart';
import 'dashboard_common.dart';

const _initialQueryTimeout = Duration(seconds: 20);
const _locationCallTimeout = Duration(seconds: 15);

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
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _loadError = null;
    });
    try {
      final results = await Future.wait([
        widget.client.from('washes').select().timeout(_initialQueryTimeout),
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
      setState(() {
        _washes = (results[0] as List).cast<Map<String, dynamic>>();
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

  Future<void> _detectLocation() async {
    try {
      if (!await Geolocator.isLocationServiceEnabled().timeout(
        _locationCallTimeout,
      )) {
        if (mounted) {
          setState(() => _locationMessage = 'Location services are disabled.');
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
          setState(() => _locationMessage = 'Location access was not granted.');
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
      setState(() {
        _position = position;
        _city = place?.locality ?? place?.subAdministrativeArea;
        _locationMessage = _city == null
            ? 'Your city could not be determined; showing every city.'
            : null;
      });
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
      if (const ['booked', 'waiting', 'washing', 'ready'].contains(status)) {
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
        title: const Text('Inquire / Add Note'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Wrap(
              spacing: 6,
              children: [
                for (final preset in const [
                  'How much time left?',
                  'Add extra service',
                  'Running late',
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
              decoration: const InputDecoration(labelText: 'Your note'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, messageController.text),
            child: const Text('Send'),
          ),
        ],
      ),
    );
    messageController.dispose();
    if (message == null || message.trim().isEmpty) return;
    try {
      await widget.client.rpc(
        'submit_ticket_inquiry',
        params: {'p_ticket_id': ticket['id'], 'p_message': message.trim()},
      );
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('Your note was sent.')));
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
        builder: (context) =>
            _BookAppointmentDialog(wash: wash, services: services),
      );
      if (result == null) return;
      await widget.client.from('wash_tickets').insert({
        'wash_id': wash['id'],
        'customer_id': widget.user.id,
        'customer_name':
            widget.user.userMetadata?['full_name']?.toString() ?? '',
        'customer_phone': widget.user.userMetadata?['phone']?.toString(),
        'plate_number': result.plate.toUpperCase(),
        'car_size': result.carSize,
        'service_name': result.serviceName,
        'price': result.price,
        'status': 'booked',
        'is_appointment': true,
        'scheduled_time': result.scheduledTime.toUtc().toIso8601String(),
      });
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('Appointment booked.')));
        await _load();
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.toString())));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_tab == 0 ? 'Find a wash' : 'Wash History'),
        actions: [
          IconButton(
            tooltip: 'Refresh location',
            onPressed: _detectLocation,
            icon: const Icon(Icons.my_location),
          ),
          const LanguageSwitcher(),
          IconButton(
            tooltip: context.l10n.text('sign_out'),
            onPressed: widget.client.auth.signOut,
            icon: const Icon(Icons.logout),
          ),
        ],
      ),
      body: _loading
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
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (index) => setState(() => _tab = index),
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.search),
            label: 'Nearby washes',
          ),
          NavigationDestination(
            icon: Icon(Icons.history),
            label: 'Wash History',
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
            const Text(
              'Your current orders',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
            ),
            for (final ticket in tickets) _orderCard(ticket),
            const SizedBox(height: 8),
          ],
          Row(
            children: [
              Expanded(
                child: Text(
                  _city == null ? 'Car washes' : 'Car washes near $_city',
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              const Text('All cities', style: TextStyle(fontSize: 12)),
              Switch(
                value: _showAllCities,
                onChanged: (value) => setState(() => _showAllCities = value),
              ),
            ],
          ),
          if (_locationMessage != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                _locationMessage!,
                style: const TextStyle(color: Colors.black54, fontSize: 12),
              ),
            ),
          for (final wash in _visibleWashes) _washCard(wash),
          if (_visibleWashes.isEmpty)
            const Padding(
              padding: EdgeInsets.only(top: 40),
              child: Center(child: Text('No washes match your location.')),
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
      color: const Color(0xFFEAF2FF),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.local_car_wash, color: dashboardBlue),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '${wash?['name'] ?? 'Wash'} · ${ticket['plate_number'] ?? ''}',
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
                Text(status.toUpperCase()),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              '${ticket['service_name'] ?? 'Wash'} · '
              '${money(ticket['price'])} · '
              '${completed ? 'Completed' : 'Stage: ${elapsedLabel(ticket['started_at'] ?? ticket['created_at'])}'}',
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: () => _inquire(ticket),
                  icon: const Icon(Icons.chat_bubble_outline),
                  label: const Text('Inquire / Add Note'),
                ),
                if (completed && ticket['rating'] == null)
                  FilledButton.icon(
                    onPressed: () => _review(ticket),
                    icon: const Icon(Icons.star_outline),
                    label: const Text('Rate wash'),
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
                        wash['name']?.toString() ?? 'Car wash',
                        style: const TextStyle(fontWeight: FontWeight.w800),
                      ),
                      Text(
                        '${wash['city'] ?? ''} · ${wash['address'] ?? ''}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (distance != null)
                        Text('${distance.toStringAsFixed(1)} km away'),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: favorite ? 'Remove favorite' : 'Pin favorite',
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
                Text(wash['is_open'] == true ? 'Open' : 'Closed'),
                if (wash['is_busy'] == true) ...[
                  const SizedBox(width: 10),
                  const Icon(Icons.hourglass_bottom, size: 17),
                  const Text('Busy'),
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
                    'Loyalty: ${wash['loyalty_target'] ?? ''} washes · '
                    '${wash['loyalty_offer']}',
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
                  tooltip: 'Call',
                  onPressed: () {
                    final phone = wash['phone']?.toString() ?? '';
                    if (phone.isNotEmpty) {
                      launchExternal(context, Uri(scheme: 'tel', path: phone));
                    }
                  },
                  icon: const Icon(Icons.call_outlined),
                ),
                IconButton(
                  tooltip: 'Directions',
                  onPressed: () {
                    final address =
                        '${wash['address'] ?? ''}, ${wash['city'] ?? ''}';
                    launchExternal(
                      context,
                      Uri.https('www.google.com', '/maps/search/', {
                        'api': '1',
                        'query': address,
                      }),
                      mode: LaunchMode.externalApplication,
                    );
                  },
                  icon: const Icon(Icons.directions_outlined),
                ),
                FilledButton.icon(
                  onPressed: wash['is_open'] == true ? () => _book(wash) : null,
                  icon: const Icon(Icons.event_available),
                  label: const Text('Book'),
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
            const Padding(
              padding: EdgeInsets.only(top: 60),
              child: Center(child: Text('Your wash history will appear here.')),
            ),
          for (final ticket in history)
            ListTile(
              leading: const Icon(Icons.directions_car_outlined),
              title: Text(
                '${ticket['plate_number'] ?? '—'} · '
                '${ticket['service_name'] ?? 'Wash'}',
              ),
              subtitle: Text(
                '${shortDate(ticket['completed_at'] ?? ticket['created_at'])}'
                ' · ${ticket['payment_method'] ?? '—'}',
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
    title: const Text('Rate your wash'),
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
          decoration: const InputDecoration(labelText: 'Review note'),
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: _saving ? null : () => Navigator.pop(context),
        child: const Text('Cancel'),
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
            : const Text('Submit review'),
      ),
    ],
  );
}

class _AppointmentDraft {
  const _AppointmentDraft({
    required this.plate,
    required this.carSize,
    required this.serviceName,
    required this.price,
    required this.scheduledTime,
  });

  final String plate;
  final String carSize;
  final String serviceName;
  final double price;
  final DateTime scheduledTime;
}

class _BookAppointmentDialog extends StatefulWidget {
  const _BookAppointmentDialog({required this.wash, required this.services});

  final Map<String, dynamic> wash;
  final List<Map<String, dynamic>> services;

  @override
  State<_BookAppointmentDialog> createState() => _BookAppointmentDialogState();
}

class _BookAppointmentDialogState extends State<_BookAppointmentDialog> {
  final _plate = TextEditingController();
  String? _size;
  String? _service;
  DateTime? _scheduled;
  double _price = 0;

  @override
  void dispose() {
    _plate.dispose();
    super.dispose();
  }

  Future<void> _pickDateTime() async {
    final date = await showDatePicker(
      context: context,
      firstDate: DateTime.now(),
      lastDate: DateTime.now().add(const Duration(days: 90)),
      initialDate: DateTime.now().add(const Duration(days: 1)),
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(
        DateTime.now().add(const Duration(hours: 1)),
      ),
    );
    if (time == null) return;
    setState(() {
      _scheduled = DateTime(
        date.year,
        date.month,
        date.day,
        time.hour,
        time.minute,
      );
    });
  }

  void _updateService(String? name) {
    setState(() {
      _service = name;
      final service = widget.services
          .where((row) => row['name'] == name)
          .firstOrNull;
      if (service != null) {
        final price = switch (_size) {
          'sedan' => service['price_sedan'],
          'suv' => service['price_suv'],
          'pickup' => service['price_pickup'],
          _ => null,
        };
        _price = asDouble(price ?? service['price']);
      }
    });
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('Book at ${widget.wash['name'] ?? 'wash'}'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _plate,
            textCapitalization: TextCapitalization.characters,
            decoration: const InputDecoration(labelText: 'Plate number'),
          ),
          const SizedBox(height: 10),
          DropdownButtonFormField<String>(
            initialValue: _size,
            decoration: const InputDecoration(labelText: 'Car size'),
            items: const [
              DropdownMenuItem(value: 'sedan', child: Text('Sedan')),
              DropdownMenuItem(value: 'suv', child: Text('SUV')),
              DropdownMenuItem(value: 'pickup', child: Text('Pickup')),
            ],
            onChanged: (value) => setState(() => _size = value),
          ),
          const SizedBox(height: 10),
          DropdownButtonFormField<String>(
            initialValue: _service,
            decoration: const InputDecoration(labelText: 'Service'),
            items: widget.services
                .map(
                  (row) => DropdownMenuItem<String>(
                    value: row['name'].toString(),
                    child: Text(row['name'].toString()),
                  ),
                )
                .toList(),
            onChanged: _updateService,
          ),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: Text('Price: ${money(_price)}'),
          ),
          OutlinedButton.icon(
            onPressed: _pickDateTime,
            icon: const Icon(Icons.schedule),
            label: Text(
              _scheduled == null
                  ? 'Choose appointment time'
                  : shortDate(_scheduled),
            ),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed:
            _plate.text.trim().isEmpty ||
                _size == null ||
                _service == null ||
                _scheduled == null
            ? null
            : () => Navigator.pop(
                context,
                _AppointmentDraft(
                  plate: _plate.text.trim().toUpperCase(),
                  carSize: _size!,
                  serviceName: _service!,
                  price: _price,
                  scheduledTime: _scheduled!,
                ),
              ),
        child: const Text('Book'),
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

  Future<Map<String, dynamic>?> _load() => widget.client
      .from('wash_tickets')
      .select()
      .eq('track_token', widget.trackToken)
      .maybeSingle()
      .timeout(_initialQueryTimeout);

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
      title: const Text('Public wash tracking'),
      actions: const [LanguageSwitcher()],
    ),
    body: Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 620),
        child: FutureBuilder<Map<String, dynamic>?>(
          future: _ticket,
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return _trackingMessage(snapshot.error.toString());
            }
            if (!snapshot.hasData) {
              return const Center(child: CircularProgressIndicator());
            }
            final ticket = snapshot.data;
            if (ticket == null) {
              return _trackingMessage('Tracking link not found.');
            }
            return _trackingCard(ticket);
          },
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
        child: Padding(
          padding: const EdgeInsets.all(22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '${ticket['plate_number'] ?? '—'} · ${ticket['car_info'] ?? ''}',
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(height: 14),
              Text('Status: ${status.toUpperCase()}'),
              Text('Service: ${ticket['service_name'] ?? '—'}'),
              Text('Stage time: ${elapsedLabel(stageStarted)}'),
              const SizedBox(height: 14),
              OutlinedButton.icon(
                onPressed: () => _sendInquiry(ticket),
                icon: const Icon(Icons.chat),
                label: const Text('Inquire / Add Note'),
              ),
              if ((ticket['customer_phone']?.toString() ?? '').isNotEmpty)
                OutlinedButton.icon(
                  onPressed: () => launchExternal(
                    context,
                    Uri(
                      scheme: 'tel',
                      path: ticket['customer_phone'].toString(),
                    ),
                  ),
                  icon: const Icon(Icons.call),
                  label: const Text('Call'),
                ),
              if (status == 'delivered' && ticket['rating'] == null)
                FilledButton.icon(
                  onPressed: () => _rate(ticket),
                  icon: const Icon(Icons.star),
                  label: const Text('Rate this wash'),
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
        title: const Text('Send a note'),
        content: TextField(
          controller: controller,
          minLines: 2,
          maxLines: 4,
          decoration: const InputDecoration(labelText: 'Message'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text),
            child: const Text('Send'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (message == null || message.trim().isEmpty) return;
    try {
      await widget.client.rpc(
        'submit_ticket_inquiry',
        params: {'p_ticket_id': ticket['id'], 'p_message': message.trim()},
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
          title: const Text('Rate this wash'),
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
                decoration: const InputDecoration(labelText: 'Note'),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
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
              child: const Text('Submit'),
            ),
          ],
        ),
      ),
    );
    note.dispose();
  }
}
