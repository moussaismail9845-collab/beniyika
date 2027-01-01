import 'dart:async';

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
    this.embedded = false,
  });
  final SupabaseClient client;
  final String washId;
  final bool embedded;
  @override
  State<CustomerDirectory> createState() => _DirectoryState();
}

class _DirectoryState extends State<CustomerDirectory> {
  Timer? _delay;
  int _page = 0;
  String query = '';
  late Future<List<Map<String, dynamic>>> _rows = _read();

  Future<List<Map<String, dynamic>>> _read() async {
    final result = await widget.client
        .rpc(
          'vehicle_directory',
          params: {
            'p_wash': widget.washId,
            'p_query': query,
            'p_offset': _page * 30,
          },
        )
        .timeout(const Duration(seconds: 20));
    return (result as List).cast<Map<String, dynamic>>();
  }

  void _go(int page) {
    _delay?.cancel();
    setState(() {
      _page = page;
      _rows = _read();
    });
  }

  @override
  void dispose() {
    _delay?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final content = Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: TextField(
            onChanged: (s) {
              _delay?.cancel();
              _delay = Timer(const Duration(milliseconds: 220), () {
                query = plateKey(s);
                _go(0);
              });
            },
            decoration: InputDecoration(
              prefixIcon: const Icon(Icons.search),
              labelText:
                  "${context.l10n.text('plate_number')} / ${context.l10n.text('customer_name_short_required')} / ${context.l10n.text('phone')}",
            ),
          ),
        ),
        Expanded(
          child: FutureBuilder<List<Map<String, dynamic>>>(
            key: ObjectKey(_rows),
            future: _rows,
            builder: (context, result) {
              if (result.hasError) {
                return Center(
                  child: TextButton.icon(
                    onPressed: () => _go(_page),
                    icon: const Icon(Icons.refresh),
                    label: Text(context.l10n.text('sub_action_failed')),
                  ),
                );
              }
              if (!result.hasData) {
                return const Center(child: CircularProgressIndicator());
              }
              final rows = result.data!.take(30).toList();
              if (rows.isEmpty && _page == 0) {
                return const Center(child: Icon(Icons.search_off));
              }
              return ListView.builder(
                itemCount: rows.length + 1,
                itemBuilder: (context, index) {
                  if (index == rows.length) {
                    return _Pages(
                      page: _page,
                      hasNext: result.data!.length > 30,
                      go: _go,
                    );
                  }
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
    );
    return widget.embedded
        ? content
        : Scaffold(
            appBar: AppBar(title: Text(context.l10n.text('directory'))),
            body: content,
          );
  }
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
  int _page = 0;
  late Future<List<Map<String, dynamic>>> _history = _read();

  Future<List<Map<String, dynamic>>> _read() async {
    final rows = await widget.client
        .rpc(
          'vehicle_visits',
          params: {
            'p_wash': widget.washId,
            'p_plate': widget.plate,
            'p_offset': _page * 10,
          },
        )
        .timeout(const Duration(seconds: 20));
    return (rows as List).cast<Map<String, dynamic>>();
  }

  void _go(int page) => setState(() {
    _page = page;
    _history = _read();
  });
  @override
  Widget build(
    BuildContext context,
  ) => FutureBuilder<List<Map<String, dynamic>>>(
    key: ObjectKey(_history),
    future: _history,
    builder: (context, s) {
      if (s.hasError) {
        return TextButton(
          onPressed: () => _go(_page),
          child: Text(context.l10n.text('sub_action_failed')),
        );
      }
      if (!s.hasData) return const LinearProgressIndicator();
      return Column(
        children: [
          for (final t in s.data!.take(10))
            ListTile(
              title: Text(
                "${shortDate(t['completed_at'])} · ${t['service_name'] ?? ''}",
              ),
              subtitle: Text(
                "${money(t['price'])} · ${paymentMethodLabel(context.l10n, t['payment_method'])}",
              ),
            ),
          _Pages(page: _page, hasNext: s.data!.length > 10, go: _go),
        ],
      );
    },
  );
}

class _Pages extends StatelessWidget {
  const _Pages({required this.page, required this.hasNext, required this.go});
  final int page;
  final bool hasNext;
  final ValueChanged<int> go;
  @override
  Widget build(BuildContext context) {
    if (!hasNext && page == 0) return const SizedBox.shrink();
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        IconButton(
          tooltip: context.l10n.text('previous_page'),
          icon: const Icon(Icons.arrow_back),
          onPressed: page > 0 ? () => go(page - 1) : null,
        ),
        Text('${page + 1}'),
        IconButton(
          tooltip: context.l10n.text('next_page'),
          icon: const Icon(Icons.arrow_forward),
          onPressed: hasNext ? () => go(page + 1) : null,
        ),
      ],
    );
  }
}
