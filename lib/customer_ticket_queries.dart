import 'package:supabase_flutter/supabase_flutter.dart';

import 'dashboard_common.dart' show vehicleSearchKey;

typedef CustomerTicketRow = Map<String, dynamic>;

/// Shared ordering for every customer-ticket query. The UUID breaks timestamp
/// ties, so pages neither repeat nor skip rows with the same creation time.
class CustomerTicketCursor {
  CustomerTicketCursor.fromRow(CustomerTicketRow row)
    : id = row['id'].toString(),
      createdAt = row['created_at'] == null
          ? null
          : DateTime.parse(row['created_at'].toString()).toUtc() {
    // Cursor values are interpolated into PostgREST's logic syntax. IDs come
    // from the UUID column; reject unexpected values rather than send a filter.
    if (!RegExp(
      r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
    ).hasMatch(id)) {
      throw const FormatException('Invalid ticket cursor ID');
    }
  }

  final String id;
  final DateTime? createdAt;

  String get olderFilter {
    final timestamp = createdAt?.toIso8601String();
    if (timestamp == null) {
      return 'and(created_at.is.null,id.lt.$id)';
    }
    // created_at DESC NULLS LAST, id DESC.
    return 'created_at.lt.$timestamp,'
        'and(created_at.eq.$timestamp,id.lt.$id),created_at.is.null';
  }
}

class CustomerTicketPage {
  const CustomerTicketPage(this.rows, this.nextCursor);
  final List<CustomerTicketRow> rows;
  final CustomerTicketCursor? nextCursor;
}

/// Queries scoped to the customer. History is keyset-paginated instead of
/// downloading the latest 500 tickets every 15 seconds. Current work is
/// independently fetched, including old active tickets and recent reviews.
class CustomerTicketQueries {
  const CustomerTicketQueries(this.client, this.customerId);

  final SupabaseClient client;
  final String customerId;

  static const historyPageSize = 30;
  static const _activePageSize = 100;
  static const _recentPageSize = 100;
  static const _recentLimit = 500;
  static const activeStatuses = [
    'booked',
    'waiting',
    'washing',
    'ready',
    'picking_up',
    'at_wash',
    'returning',
  ];

  static const historyStatuses = ['delivered', 'cancelled'];
  static const _timeout = Duration(seconds: 20);

  Future<CustomerTicketPage> _page({
    required int size,
    CustomerTicketCursor? after,
    List<String>? statuses,
    String? logic,
    String columns = '*',
  }) async {
    var query = client
        .from('wash_tickets')
        .select(columns)
        .eq('customer_id', customerId);
    if (statuses != null) query = query.inFilter('status', statuses);
    final cursor = after?.olderFilter;
    if (logic != null && cursor != null) {
      query = query.or('and(or($logic),or($cursor))');
    } else if (logic != null || cursor != null) {
      query = query.or(logic ?? cursor!);
    }
    final rows = await query
        .order('created_at', ascending: false)
        .order('id', ascending: false)
        .limit(size + 1)
        .timeout(_timeout);
    final pageRows = rows.take(size).toList();
    return CustomerTicketPage(
      pageRows,
      rows.length > size ? CustomerTicketCursor.fromRow(pageRows.last) : null,
    );
  }

  Future<CustomerTicketPage> history({CustomerTicketCursor? after}) =>
      _page(size: historyPageSize, after: after, statuses: historyStatuses);

  Future<List<CustomerTicketRow>> current({DateTime? now}) async {
    final cutoff = (now ?? DateTime.now())
        .toUtc()
        .subtract(const Duration(hours: 6))
        .toIso8601String();
    final active = activeStatuses.join(',');
    final logic =
        'status.in.($active),'
        'and(status.eq.delivered,rating.is.null,'
        'or(completed_at.gt.$cutoff,'
        'and(completed_at.is.null,created_at.gt.$cutoff)))';
    final rows = <CustomerTicketRow>[];
    CustomerTicketCursor? after;
    do {
      final page = await _page(
        size: _activePageSize,
        after: after,
        logic: logic,
      );
      rows.addAll(page.rows);
      after = page.nextCursor;
    } while (after != null);
    return rows;
  }

  /// Preserve the previous latest-500 search horizon for five distinct recent
  /// vehicles, but only when booking, with the minimum necessary columns.
  Future<List<CustomerTicketRow>> recentVehicles() async {
    final rows = <CustomerTicketRow>[];
    final seen = <String>{};
    CustomerTicketCursor? after;
    var scanned = 0;
    do {
      final page = await _page(
        size: _recentPageSize,
        after: after,
        columns: 'id,created_at,plate_number,car_info,car_size',
      );
      for (final row in page.rows) {
        scanned++;
        final plate = row['plate_number']?.toString().trim() ?? '';
        if (plate.isNotEmpty && seen.add(vehicleSearchKey(plate))) {
          rows.add(row);
        }
        if (rows.length >= 5 || scanned >= _recentLimit) return rows;
      }
      after = page.nextCursor;
    } while (after != null);
    return rows;
  }
}
