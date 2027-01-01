import 'dart:convert';

import 'package:beniyika/app_localizations.dart';
import 'package:beniyika/customer_dashboard.dart';
import 'package:beniyika/customer_ticket_queries.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart' as ui;
import 'package:supabase_flutter/supabase_flutter.dart';

const _customer = '11111111-1111-4111-8111-111111111111';

String _id(int value) =>
    '00000000-0000-4000-8000-${value.toRadixString(16).padLeft(12, '0')}';

CustomerTicketRow _ticket(
  int id, {
  required DateTime? created,
  String status = 'delivered',
  DateTime? completed,
  int? rating,
  String? plate,
  String customer = _customer,
}) => {
  'id': _id(id),
  'customer_id': customer,
  'wash_id': _id(999999),
  'created_at': created?.toIso8601String(),
  'completed_at': completed?.toIso8601String(),
  'status': status,
  'rating': rating,
  'plate_number': plate ?? 'PLATE-$id',
  'car_info': 'Toyota Corolla',
  'car_size': 'sedan',
  'service_name': 'Wash',
  'price': 100,
  'payment_method': 'cash',
};

/// Synthetic PostgREST-style endpoint. Verifies the real SDK requests are
/// scoped, ordered and bounded; applies the filters/cursor from those URLs.
class _TicketEndpoint {
  _TicketEndpoint(this.rows, {this.compact = false});
  final List<CustomerTicketRow> rows;
  final bool compact;
  final List<Uri> requests = [];
  int returnedRows = 0;
  bool failNext = false;
  List<CustomerTicketRow> _sorted = [];
  List<CustomerTicketRow> get _orderedRows {
    if (_sorted.length != rows.length) {
      _sorted = [...rows]
        ..sort((a, b) {
          final ad = a['created_at'] as String?;
          final bd = b['created_at'] as String?;
          if (ad == null && bd != null) return 1;
          if (ad != null && bd == null) return -1;
          final dateOrder = (bd ?? '').compareTo(ad ?? '');
          return dateOrder != 0
              ? dateOrder
              : b['id'].toString().compareTo(a['id'].toString());
        });
    }
    return _sorted;
  }

  Future<http.Response> call(http.Request request) async {
    final path = request.url.path;
    if (path.endsWith('/browse_washes') || path.endsWith('/washes') ||
        path.endsWith('/customer_favorites')) {
      return http.Response(
        '[]',
        200,
        headers: {'content-type': 'application/json'},
        request: request,
      );
    }
    expect(path, endsWith('/wash_tickets'));
    requests.add(request.url);
    final params = request.url.queryParameters;
    expect(params['customer_id'], 'eq.$_customer');
    expect(params['order'], 'created_at.desc.nullslast,id.desc.nullslast');
    final limit = int.parse(params['limit']!);
    expect(limit, inInclusiveRange(2, 101));
    expect(params['offset'], isNull);
    if (failNext) {
      failNext = false;
      return http.Response(
        '{"code":"TEST","message":"Temporary failure"}',
        503,
        headers: {'content-type': 'application/json'},
        request: request,
      );
    }
    final logic = params['or'] ?? '';
    final hasCurrentFilter = logic.contains('status.in.');
    final cutoff = RegExp(r'completed_at\.gt\.([^,\)]+)')
        .firstMatch(logic)
        ?.group(1);
    if (hasCurrentFilter) {
      expect(
        logic,
        contains(
          'status.in.(${CustomerTicketQueries.activeStatuses.join(',')})',
        ),
      );
      expect(logic, contains('and(status.eq.delivered,rating.is.null,or('));
      expect(
        logic,
        contains('and(completed_at.is.null,created_at.gt.$cutoff)'),
      );
      expect(cutoff, isNotNull);
    }
    final lastId = RegExp(r'id\.lt\.([a-f0-9-]+)').firstMatch(logic)?.group(1);
    final lastDate = RegExp(r'created_at\.lt\.([^,\)]+)')
        .firstMatch(logic)
        ?.group(1);
    if (lastId != null && lastDate != null) {
      expect(logic, contains('and(created_at.eq.$lastDate,id.lt.$lastId)'));
      expect(logic, contains('created_at.is.null'));
    }
    final status = params['status'];
    if (status != null) {
      expect(
        status,
        anyOf('in.(delivered,cancelled)', 'in.("delivered","cancelled")'),
      );
    }

    final matching = _orderedRows.where((row) {
      if (row['customer_id'] != _customer) return false;
      if (status != null &&
          !CustomerTicketQueries.historyStatuses.contains(row['status'])) {
        return false;
      }
      if (hasCurrentFilter &&
          !CustomerTicketQueries.activeStatuses.contains(row['status'])) {
        final completed = row['completed_at'] ?? row['created_at'];
        if (row['status'] != 'delivered' ||
            row['rating'] != null ||
            completed == null ||
            completed.toString().compareTo(cutoff!) <= 0) {
          return false;
        }
      }
      if (lastId != null) {
        final date = row['created_at'] as String?;
        if (lastDate == null) {
          if (date != null || row['id'].toString().compareTo(lastId) >= 0) {
            return false;
          }
        } else if (date != null) {
          final cmp = date.compareTo(lastDate);
          if (cmp > 0 ||
              (cmp == 0 && row['id'].toString().compareTo(lastId) >= 0)) {
            return false;
          }
        }
      }
      return true;
    });
    final selected = matching.take(limit).map((row) {
      if (params['select'] == '*') {
        if (!compact) return row;
        return {
          for (final key in [
            'id',
            'created_at',
            'completed_at',
            'status',
            'rating',
            'plate_number',
            'service_name',
            'price',
            'payment_method',
          ])
            key: row[key],
        };
      }
      return {for (final key in params['select']!.split(',')) key: row[key]};
    }).toList();
    returnedRows += selected.length;
    return http.Response(
      jsonEncode(selected),
      200,
      headers: {'content-type': 'application/json'},
      request: request,
    );
  }
}

SupabaseClient _client(_TicketEndpoint endpoint) => SupabaseClient(
  'https://example.test',
  'test-key',
  httpClient: MockClient(endpoint.call),
);

void main() {
  final now = DateTime.utc(2026, 12, 31, 13);
  final old = now.subtract(const Duration(days: 8));

  test(
    '10,000 history records stay separate from all active and review tickets',
    () async {
      final history = [
        for (var i = 1; i <= 10000; i++)
          _ticket(
            i,
            // Deliberately use timestamp ties and a few null legacy dates.
            created: i < 7 ? null : old.add(Duration(minutes: i ~/ 10)),
            completed: old,
            status: i.isEven ? 'delivered' : 'cancelled',
            rating: 4,
          ),
      ];
      final active = [
        for (var i = 10001; i <= 10205; i++)
          _ticket(
            i,
            created: old.subtract(Duration(days: i)),
            status: 'waiting',
          ),
      ];
      final recentReview = _ticket(
        10206,
        created: old,
        completed: now.subtract(const Duration(hours: 1)),
      );
      final reviewFallback = _ticket(
        10207,
        created: now.subtract(const Duration(hours: 1)),
      );
      final staleReview = _ticket(
        10208,
        created: now.subtract(const Duration(hours: 7)),
      );
      final other = _ticket(
        10209,
        created: now,
        status: 'washing',
        customer: 'other',
      );
      final endpoint = _TicketEndpoint([
        ...history,
        ...active,
        recentReview,
        reviewFallback,
        staleReview,
        other,
      ]);
      final client = _client(endpoint);
      addTearDown(client.dispose);
      final queries = CustomerTicketQueries(client, _customer);
      final current = await queries.current(now: now);

      expect(current.map((r) => r['id']).toSet(), {
        ...active.map((r) => r['id']),
        recentReview['id'],
        reviewFallback['id'],
      });
      expect(endpoint.requests, hasLength(3));
      expect(endpoint.returnedRows, lessThanOrEqualTo(209));

      final firstPage = await queries.history();
      expect(firstPage.rows, hasLength(CustomerTicketQueries.historyPageSize));
      expect(firstPage.nextCursor, isNotNull);
      // Insert a newer historical record between requests. Keyset paging keeps
      // the next page stable rather than shifting indexes by one.
      final inserted = _ticket(10210, created: now);
      endpoint.rows.add(inserted);

      final fetched = [...firstPage.rows];
      var cursor = firstPage.nextCursor;
      while (cursor != null) {
        final page = await queries.history(after: cursor);
        fetched.addAll(page.rows);
        cursor = page.nextCursor;
      }
      expect(fetched, hasLength(10003));
      expect(fetched.map((r) => r['id']).toSet(), {
        ...history.map((r) => r['id']),
        recentReview['id'],
        reviewFallback['id'],
        staleReview['id'],
      });
      expect(fetched.last['created_at'], isNull);
      expect((await queries.history()).rows.first['id'], inserted['id']);
      expect(
        endpoint.requests.every(
          (url) => url.queryParameters['customer_id'] == 'eq.$_customer',
        ),
        isTrue,
      );
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'booking suggestions retain the latest 5 distinct vehicles across pages',
    () async {
      final rows = [
        for (var i = 1; i <= 210; i++)
          _ticket(
            i,
            created: old.add(Duration(minutes: i)),
            plate: i > 6 ? 'SAME' : 'PLATE-$i',
          ),
      ];
      final endpoint = _TicketEndpoint(rows);
      final client = _client(endpoint);
      addTearDown(client.dispose);
      final suggestions = await CustomerTicketQueries(
        client,
        _customer,
      ).recentVehicles();
      expect(suggestions.map((row) => row['plate_number']), [
        'SAME',
        'PLATE-6',
        'PLATE-5',
        'PLATE-4',
        'PLATE-3',
      ]);
      expect(endpoint.requests, hasLength(3));
      expect(
        endpoint.requests.every(
          (url) =>
              url.queryParameters['select'] ==
              'id,created_at,plate_number,car_info,car_size',
        ),
        isTrue,
      );
    },
  );

  testWidgets(
    'dashboard shows an old active ticket and pages history without a full reload',
    (tester) async {
      final today = DateTime.now().toUtc();
      final rows = [
        for (var i = 1; i <= 95; i++)
          _ticket(
            i,
            created: today.subtract(Duration(days: 1, minutes: 95 - i)),
            completed: today.subtract(const Duration(hours: 10)),
            rating: 4,
          ),
        _ticket(
          1000,
          created: today.subtract(const Duration(days: 20)),
          status: 'washing',
          plate: 'OLD ACTIVE',
        ),
      ];
      final endpoint = _TicketEndpoint(rows, compact: true);
      final client = (await tester.runAsync(() async {
        final result = _client(endpoint);
        await Future<void>.delayed(const Duration(milliseconds: 100));
        return result;
      }))!;
      addTearDown(() async {
        await tester.runAsync(client.dispose);
      });
      final user = User(
        id: _customer,
        appMetadata: const {},
        userMetadata: const {},
        aud: 'authenticated',
        createdAt: today.toIso8601String(),
      );
      await tester.pumpWidget(
        ui.MaterialApp(
          locale: const ui.Locale('en'),
          localizationsDelegates: const [
            AppLocalizations.delegate,
            ...ui.GlobalMaterialLocalizations.delegates,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          home: CustomerDashboard(client: client, user: user),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.textContaining('OLD ACTIVE'),
        findsWidgets,
        reason:
            'Requests: ${endpoint.requests.length}; visible labels: ${tester.widgetList<ui.Text>(find.byType(ui.Text)).map((t) => t.data).toList()}',
      );
      final l10n = const AppLocalizations(ui.Locale('en'));
      await tester.tap(find.text(l10n.text('wash_history')).last);
      await tester.pumpAndSettle();
      expect(find.textContaining('PLATE-95 ·'), findsOneWidget);
      final next = find.byKey(const ui.ValueKey('customer-history-next'));
      final previous = find.byKey(
        const ui.ValueKey('customer-history-previous'),
      );
      expect(next.hitTestable(), findsOneWidget);
      await tester.tap(next);
      await tester.pumpAndSettle();
      expect(find.textContaining('PLATE-65 ·'), findsOneWidget);
      expect(find.textContaining('PLATE-95 ·'), findsNothing);
      await tester.tap(previous);
      await tester.pumpAndSettle();
      expect(find.textContaining('PLATE-95 ·'), findsOneWidget);
      await tester.pumpWidget(const ui.SizedBox.shrink());
      // Geolocation is unrelated to this test; let its existing platform
      // timeout expire after unmount so no fake timer remains pending.
      await tester.pump(const Duration(seconds: 16));
      expect(tester.takeException(), isNull);
    },
  );
}
