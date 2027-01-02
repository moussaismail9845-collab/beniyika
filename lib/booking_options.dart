import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'app_localizations.dart';
import 'booking_labels.dart';
import 'dashboard_common.dart';

typedef ServiceRow = Map<String, dynamic>;

/// Both the form and price verification use the same per-line rounding as
/// final_ticket_total. Charge only the highest pickup fee once per visit.
class BookingQuote {
  BookingQuote(
    Iterable<ServiceRow> catalogue,
    Set<String> selected,
    String size,
    bool pickup,
  ) {
    for (final row in catalogue.where((s) => selected.contains(s['name']))) {
      final name = row['name'] as String;
      final base =
          (servicePriceForVehicleSize({...row, 'discount_percent': 0}, size) *
                  100)
              .round();
      final net = (servicePriceForVehicleSize(row, size) * 100).round();
      final fee = pickup
          ? (asDouble(row['pickup_delivery_fee']) * 100).round()
          : 0;
      if (lines.containsKey(name)) {
        throw const FormatException('Duplicate tariff');
      }
      lines[name] = (base, net, fee);
      baseCents += base;
      netCents += net;
      if (fee > feeCents) feeCents = fee;
    }
  }
  final lines = <String, (int, int, int)>{};
  int baseCents = 0, netCents = 0, feeCents = 0;
  double get total => (netCents + feeCents) / 100;
  bool matches(BookingQuote other) =>
      lines.length == other.lines.length &&
      lines.entries.every((e) => other.lines[e.key] == e.value);
}

int? estimatedBookingMinutes(Iterable<ServiceRow> rows, Set<String> services) {
  final durations = <String, int>{};
  for (final row in rows) {
    final name = row['name'];
    if (name is! String || !services.contains(name)) continue;
    final minutes = int.tryParse(row['estimated_minutes'].toString());
    if (minutes == null || minutes <= 0 || durations.containsKey(name)) {
      return null;
    }
    durations[name] = minutes;
  }
  if (durations.isEmpty || durations.length != services.length) return null;
  return durations.values.reduce((a, b) => a + b);
}

Set<String> previousPackages(ServiceRow row) {
  final list = row['service_names'];
  final names = list is List
      ? list.whereType<String>().where((n) => n.trim().isNotEmpty).toSet()
      : <String>{};
  final single = row['service_name']?.toString();
  if (names.isEmpty && single != null && single.trim().isNotEmpty) {
    names.add(single);
  }
  return names;
}

Future<List<ServiceRow>> currentPackages(
  SupabaseClient client,
  String wash,
) async {
  final rows = await client
      .from('wash_services')
      .select(
        'name,price,price_sedan,price_suv,price_pickup,discount_percent,pickup_delivery_fee,estimated_minutes',
      )
      .eq('wash_id', wash)
      .timeout(const Duration(seconds: 12));
  // Server pricing identifies a package by its exact name. A duplicate is
  // ambiguous and cannot be booked. Preserve other valid services.
  final seen = <String>{};
  final ambiguous = <String>{};
  for (final row in rows) {
    final name = row['name'];
    if (name is String && !seen.add(name)) ambiguous.add(name);
  }
  return rows.where((r) {
    final n = r['name'];
    return n is String && n.trim().isNotEmpty && !ambiguous.contains(n);
  }).toList();
}

/// The database defines service days in Istanbul (UTC+3 year round).
/// A null response means manual approval. An empty list means no free slot.
Future<DateTime?> firstSlot(
  DateTime now,
  Future<dynamic> Function(String day) fetch,
) async {
  final turkey = now.toUtc().add(const Duration(hours: 3));
  for (var i = 0; i <= 1; i++) {
    final slots = await fetch(
      turkey.add(Duration(days: i)).toIso8601String().substring(0, 10),
    );
    if (slots == null) throw StateError('Schedule changed');
    if (slots is! List) throw const FormatException();
    for (final v in slots) {
      final t = dateTime(v);
      if (t == null) throw const FormatException();
      if (t.isAfter(now)) return t;
    }
  }
  return null;
}

/// Created lazily by the wash list, so off-screen cards do not all issue RPCs.
class NextVisit extends StatefulWidget {
  const NextVisit({
    super.key,
    required this.client,
    required this.wash,
    this.select,
    this.extendedSearch,
  });
  final SupabaseClient client;
  final String wash;
  final ValueChanged<DateTime>? select;
  final Widget? extendedSearch;
  @override
  State<NextVisit> createState() => _NextVisitState();
}

class _NextVisitState extends State<NextVisit> {
  Timer? timer;
  late Future<DateTime?> request;
  Future<DateTime?> load() {
    final client = widget.client;
    final id = widget.wash;
    return firstSlot(DateTime.now(), (day) async {
      if (!mounted || widget.wash != id) throw StateError('View changed');
      return await client
          .rpc('available_visit_times', params: {'p_wash': id, 'p_day': day})
          .retry(enabled: false)
          .timeout(const Duration(seconds: 6));
    });
  }

  @override
  void initState() {
    super.initState();
    request = load();
    timer = Timer.periodic(const Duration(minutes: 1), (_) {
      if (ModalRoute.of(context)?.isCurrent == true) refresh();
    });
  }

  @override
  void didUpdateWidget(NextVisit old) {
    super.didUpdateWidget(old);
    if (old.client != widget.client || old.wash != widget.wash) {
      request = load();
    }
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  void refresh() => setState(() => request = load());
  @override
  Widget build(BuildContext context) => FutureBuilder<DateTime?>(
    future: request,
    builder: (context, snapshot) {
      final l = context.l10n;
      if (snapshot.connectionState != ConnectionState.done) {
        return const Padding(
          padding: EdgeInsets.symmetric(vertical: 10),
          child: LinearProgressIndicator(),
        );
      }
      final slot = snapshot.data;
      final minutes = slot == null
          ? 0
          : (slot.difference(DateTime.now()).inMilliseconds / 60000).ceil();
      if (snapshot.hasError || slot != null && minutes <= 0) {
        return TextButton.icon(
          onPressed: refresh,
          icon: const Icon(Icons.refresh),
          label: Text(l.bookingText('unknown')),
        );
      }
      if (slot == null) {
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [Text(l.bookingText('none')), ?widget.extendedSearch],
        );
      }
      final select = widget.select;
      if (select != null) {
        return FilledButton.tonalIcon(
          key: const ValueKey('booking-next-available'),
          style: FilledButton.styleFrom(minimumSize: const Size(48, 48)),
          onPressed: () {
            if (slot.isAfter(DateTime.now())) {
              select(slot);
            } else {
              refresh();
            }
          },
          icon: const Icon(Icons.event_available, size: 18),
          label: Text(shortDate(slot), textDirection: TextDirection.ltr),
        );
      }
      return Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Wrap(
          alignment: WrapAlignment.center,
          spacing: 6,
          children: [
            Text(l.bookingText('next')),
            Text(
              shortDate(slot),
              textDirection: TextDirection.ltr,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            Text(
              l
                  .bookingText('until')
                  .replaceAll('{h}', '${minutes ~/ 60}')
                  .replaceAll('{m}', '${minutes % 60}'),
            ),
          ],
        ),
      );
    },
  );
}
