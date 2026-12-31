import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'app_localizations.dart';
import 'dashboard_common.dart';
import 'owner_offline_queue.dart' show plateKey;

class CustomerDirectory extends StatefulWidget {
  const CustomerDirectory({
    super.key,
    required this.client,
    required this.washId,
  });
  final SupabaseClient client;
  final String washId;
  @override
  State<CustomerDirectory> createState() => _DirectoryState();
}

class _DirectoryState extends State<CustomerDirectory> {
  late final _rows = fetchAllPages(
    (start, end) async => await widget.client
        .from('vehicles')
        .select(
          'plate_number,customer_name,customer_phone,total_debt,loyalty_points',
        )
        .eq('wash_id', widget.washId)
        .order('updated_at', ascending: false)
        .order('id')
        .range(start, end)
        .timeout(const Duration(seconds: 20)),
  );
  String query = '';
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(context.l10n.text('directory'))),
    body: Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: TextField(
            onChanged: (s) => setState(() => query = plateKey(s)),
            decoration: InputDecoration(
              prefixIcon: const Icon(Icons.search),
              labelText:
                  "${context.l10n.text('plate_number')} / ${context.l10n.text('customer_name_short_required')} / ${context.l10n.text('phone')}",
            ),
          ),
        ),
        Expanded(
          child: FutureBuilder<List<Map<String, dynamic>>>(
            future: _rows,
            builder: (context, result) {
              if (result.hasError) {
                return Center(
                  child: Text(context.l10n.text('sub_action_failed')),
                );
              }
              if (!result.hasData) {
                return const Center(child: CircularProgressIndicator());
              }
              final rows = result.data!
                  .where(
                    (v) =>
                        ['plate_number', 'customer_phone', 'customer_name'].any(
                          (k) =>
                              plateKey(v[k]?.toString() ?? '').contains(query),
                        ),
                  )
                  .toList();
              if (rows.isEmpty) {
                return const Center(child: Icon(Icons.search_off));
              }
              return ListView.builder(
                itemCount: rows.length,
                itemBuilder: (context, index) {
                  final row = rows[index],
                      plate = row['plate_number'].toString();
                  final phone = normalizedTrackingPhone(
                    row['customer_phone']?.toString() ?? '',
                  );
                  return Card(
                    child: ExpansionTile(
                      key: ValueKey(plate),
                      title: Text("${row['customer_name'] ?? ''} · $plate"),
                      subtitle: Text(
                        "${row['customer_phone'] ?? ''}\n${context.l10n.text('unpaid_debt')} · ${money(row['total_debt'])}",
                      ),
                      children: [
                        if (phone != null)
                          Wrap(
                            children: [
                              IconButton(
                                tooltip: context.l10n.text('call'),
                                icon: const Icon(Icons.call),
                                onPressed: () => launchExternal(
                                  context,
                                  Uri(scheme: 'tel', path: '+$phone'),
                                ),
                              ),
                              IconButton(
                                tooltip: 'WhatsApp',
                                icon: const Icon(Icons.chat),
                                onPressed: () => launchExternal(
                                  context,
                                  Uri.https('wa.me', '/$phone'),
                                ),
                              ),
                            ],
                          ),
                        _Visits(
                          client: widget.client,
                          washId: widget.washId,
                          plate: plate,
                        ),
                      ],
                    ),
                  );
                },
              );
            },
          ),
        ),
      ],
    ),
  );
}

class _Visits extends StatefulWidget {
  const _Visits({
    required this.client,
    required this.washId,
    required this.plate,
  });
  final SupabaseClient client;
  final String washId, plate;
  @override
  State<_Visits> createState() => _VisitsState();
}

class _VisitsState extends State<_Visits> {
  late final _history = fetchAllPages(
    (start, end) async => await widget.client
        .from('wash_tickets')
        .select('completed_at,service_name,price,payment_method')
        .eq('wash_id', widget.washId)
        .eq('plate_number', widget.plate)
        .eq('status', 'delivered')
        .order('completed_at', ascending: false)
        .order('id')
        .range(start, end)
        .timeout(const Duration(seconds: 20)),
  );
  @override
  Widget build(
    BuildContext context,
  ) => FutureBuilder<List<Map<String, dynamic>>>(
    future: _history,
    builder: (context, s) {
      if (s.hasError) return Text(context.l10n.text('sub_action_failed'));
      if (!s.hasData) return const LinearProgressIndicator();
      return Column(
        children: [
          for (final t in s.data!)
            ListTile(
              title: Text(
                "${shortDate(t['completed_at'])} · ${t['service_name'] ?? ''}",
              ),
              subtitle: Text(
                "${money(t['price'])} · ${paymentMethodLabel(context.l10n, t['payment_method'])}",
              ),
            ),
        ],
      );
    },
  );
}
