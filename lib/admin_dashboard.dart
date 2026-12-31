import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'admin_wash_actions.dart';
import 'app_localizations.dart';
import 'subscription_payments.dart';
import 'pwa_install.dart';
import 'dashboard_common.dart';
import 'panel_motion.dart';

const _initialQueryTimeout = Duration(seconds: 20);

PreferredSizeWidget buildAdminAppBar(BuildContext context, {
  required SupabaseClient client, required Future<void> Function() onRefresh,
}) => AppBar(
  title: FittedBox(
    fit: BoxFit.scaleDown,
    alignment: AlignmentDirectional.centerStart,
    child: Text(context.l10n.text('admin_dashboard'), maxLines: 1, softWrap: false),
  ),
  actions: [
    IconButton(tooltip: context.l10n.text('refresh'), onPressed: onRefresh, icon: const Icon(Icons.refresh)),
    const PwaInstallAction(),
    AccountSettingsAction(client: client),
  ],
);

class AdminDashboard extends StatefulWidget {
  const AdminDashboard({super.key, required this.client, required this.user});

  final SupabaseClient client;
  final User user;

  @override
  State<AdminDashboard> createState() => _AdminDashboardState();
}

class _AdminDashboardState extends State<AdminDashboard> {
  late Future<_AdminData> _data = _loadData();
  int _page = 0;
  bool _showComplaints = false;
  final _search = TextEditingController();
  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }
  String _filter = 'all';
  final Set<String> _saving = {};

  List<Map<String, dynamic>> _filteredWashes(
    List<Map<String, dynamic>> washes,
  ) {
    final query = vehicleSearchKey(_search.text);
    return washes.where((wash) {
      final status = wash['subscription_status']?.toString();
      final days = subscriptionDaysRemaining(status=='trial'?wash['trial_ends_at']:wash['paid_subscription_ends_at']);
      final archived = wash['is_active']==false;
      final filterMatches =
          _filter == 'all' || (_filter=='archive_filter' && archived) || !archived &&
          (_filter == 'trial_expiring'
              ? (status=='trial'||status=='active') && days != null && days >= 0 && days <= 3
              : status == _filter);
      return filterMatches &&
          (query.isEmpty ||
              ['name', 'city', 'phone', 'address'].any(
                (key) =>
                    vehicleSearchKey(wash[key]?.toString() ?? '')
                        .contains(query),
              ));
    }).toList();
  }

  Future<_AdminData> _loadData() async {
    final results = await Future.wait([
      fetchAllPages((start,end) async => (await widget.client
          .rpc('admin_wash_page').range(start,end)
          .timeout(_initialQueryTimeout) as List).cast<Map<String,dynamic>>()),
      fetchAllPages((start,end) async => await widget.client.from('wash_complaints')
          .select().order('created_at',ascending:false).order('id').range(start,end).timeout(_initialQueryTimeout)),
    ]);
    final names={for(final w in results.first) w['id']:w['name']};
    final complaints=results.last;
    for(final c in complaints){c['wash_name']=names[c['wash_id']];}
    return _AdminData(
      washes: results.first,
      complaints: [...complaints.where((c)=>!_isResolved(c)),...complaints.where(_isResolved)],
    );
  }

  Future<void> _refresh() async {
    if(!mounted) return;
    final pending=_loadData();
    setState(() { _data = pending; });
    try {await pending;} catch (_) { /* FutureBuilder shows retry. */ }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: buildAdminAppBar(context, client: widget.client, onRefresh: _refresh),
    body: WashDoodleBackground(
      child: FutureBuilder<_AdminData>(
        future: _data,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return _AdminError(error: snapshot.error!, onRetry: _refresh);
          }
          if (!snapshot.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final data = snapshot.data!;
          final rows=_showComplaints?data.complaints:_filteredWashes(data.washes);
          final page=_page.clamp(0,rows.isEmpty?0:(rows.length-1)~/20).toInt();
          final visible=rows.skip(page*20).take(20).toList();
          return RefreshIndicator(
            onRefresh: _refresh,
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                FilledButton.icon(
                  onPressed: () async {
                    await Navigator.of(context).push<void>(MaterialPageRoute(
                      builder: (_) => AdminSubscriptionsPage(client:widget.client),
                    ));
                    if(mounted) await _refresh();
                  },
                  icon: const Icon(Icons.receipt_long_outlined),
                  label: Text(context.l10n.text('sub_admin')),
                ),
                const SizedBox(height:12),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    _stat(
                      context.l10n.text('total_washes'),
                      data.washes.length,
                    ),
                    _stat(
                      context.l10n.text('active'),
                      data.washes
                          .where(
                            (row) => row['is_active']!=false && row['subscription_status'] == 'active',
                          )
                          .length,
                    ),
                    _stat(
                      context.l10n.text('trial'),
                      data.washes
                          .where((row) => row['is_active']!=false && row['subscription_status'] == 'trial')
                          .length,
                    ),
                    _stat(
                      context.l10n.text('expired'),
                      data.washes
                          .where(
                            (row) => row['is_active']!=false && row['subscription_status'] == 'expired',
                          )
                          .length,
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                SegmentedButton<bool>(
                  segments: [
                    ButtonSegment(
                      value: false,
                      label: Text(context.l10n.text('washes')),
                    ),
                    ButtonSegment(
                      value: true,
                      label: Text('${context.l10n.text('complaints')} (${data.complaints.where((c)=>!_isResolved(c)).length})'),
                      icon: Icon(Icons.report_outlined),
                    ),
                  ],
                  selected: {_showComplaints},
                  onSelectionChanged: (value) =>
                      setState(() { _showComplaints = value.first; _page=0; }),
                ),
                const SizedBox(height: 12),
                PanelMotion(index: _showComplaints ? 1 : 0,
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                if (_showComplaints)
                  _complaintList(visible)
                else ...[
                  TextField(
                    controller: _search,
                    onChanged: (_) => setState(() => _page=0),
                    decoration: InputDecoration(
                      prefixIcon: const Icon(Icons.search),
                      hintText: context.l10n.text('search_admin_washes'),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      for (final status in const [
                        'all',
                        'active',
                        'trial',
                        'trial_expiring',
                        'archive_filter',
                        'expired',
                      ])
                        ChoiceChip(
                          label: Text(
                            context.l10n.text(
                              status == 'all' ? 'filter_all' : status,
                            ),
                          ),
                          selected: _filter == status,
                          onSelected: (_) => setState(() { _filter = status; _page=0; }),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  _washList(visible),
                ],
                  ]),
                ),
                if(rows.length>20) Row(mainAxisAlignment:MainAxisAlignment.center,children:[
                  IconButton(tooltip:context.l10n.text('previous_page'),onPressed:page>0?()=>setState(()=>_page=page-1):null,icon:const Icon(Icons.chevron_left)),
                  Text('${page+1} / ${(rows.length+19)~/20}'),
                  IconButton(tooltip:context.l10n.text('next_page'),onPressed:(page+1)*20<rows.length?()=>setState(()=>_page=page+1):null,icon:const Icon(Icons.chevron_right)),
                ]),
              ],
            ),
          );
        },
      ),
    ),
  );

  Widget _stat(String label, int count) => SizedBox(
    width: 148,
    child: Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
            const SizedBox(height: 8),
            Text(
              '$count',
              style: const TextStyle(fontSize: 25, fontWeight: FontWeight.w800),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _washList(List<Map<String, dynamic>> washes) {
    if (washes.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(40),
          child: Text(context.l10n.text('no_washes_found')),
        ),
      );
    }
    return Column(
      children: [
        for (final wash in washes)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      WashLogo(url: wash['logo_url']?.toString(), size: 52),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              wash['name']?.toString() ??
                                  context.l10n.text('wash'),
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            Text(
                              '${wash['city'] ?? ''} · ${wash['phone'] ?? ''}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            Text(
                              context.l10n
                                  .text('subscription_status')
                                  .replaceAll(
                                    '{status}',
                                    context.l10n.text(wash['subscription_status']?.toString() ?? 'unknown'),
                                  ),
                            ),
                            Text(
                              '${context.l10n.text('subscription_plan')}: '
                              '${subscriptionPlanLabel(context.l10n, wash['subscription_status'], wash['subscription_plan'])} · '
                              'TRY',
                            ),
                            if(wash['paid_subscription_ends_at']!=null)
                              Text(shortDate(wash['paid_subscription_ends_at'])),
                            if (wash['subscription_status'] == 'trial' &&
                                subscriptionDaysRemaining(
                                      wash['trial_ends_at'],
                                    ) !=
                                    null)
                              Text(
                                context.l10n
                                    .text('trial_days_remaining')
                                    .replaceAll(
                                      '{days}',
                                      '${subscriptionDaysRemaining(wash['trial_ends_at'])}',
                                    ),
                                style: TextStyle(
                                  color:
                                      (subscriptionDaysRemaining(
                                                wash['trial_ends_at'],
                                              ) ??
                                              99) <=
                                          3
                                      ? Theme.of(context).colorScheme.error
                                      : Theme.of(context).colorScheme.onSurfaceVariant,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            if (wash['subscription_status'] == 'trial' &&
                                subscriptionDaysRemaining(
                                      wash['trial_ends_at'],
                                    ) ==
                                    null)
                              Text(
                                context.l10n.text('trial_expiry_missing'),
                                style: TextStyle(
                                  color: Theme.of(context).colorScheme.error,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  if(wash['is_active']!=false)
                    Wrap(spacing:12,crossAxisAlignment:WrapCrossAlignment.center,children: [
                          Text(context.l10n.text(wash['is_open']==true?'open':'closed')),
                          Tooltip(
                            message: context.l10n.text('activation'),
                            child: Switch(
                              value: wash['is_open'] == true,
                              onChanged: _saving.contains(wash['id'].toString())
                                  ? null
                                  : (value) =>
                                        _setWash(wash, {'is_open': value}),
                            ),
                          ),
                          if(wash['paid_subscription_ends_at']==null) DropdownButton<String>(
                            value:
                                const [
                                  'active',
                                  'trial',
                                  'expired',
                                ].contains(wash['subscription_status'])
                                ? wash['subscription_status'] as String
                                : null,
                            hint: Text(context.l10n.text('subscription')),
                            items: [
                              DropdownMenuItem(
                                value: 'active',
                                child: Text(context.l10n.text('active')),
                              ),
                              DropdownMenuItem(
                                value: 'trial',
                                child: Text(context.l10n.text('trial')),
                              ),
                              DropdownMenuItem(
                                value: 'expired',
                                child: Text(context.l10n.text('expired')),
                              ),
                            ],
                            onChanged: _saving.contains(wash['id'].toString())
                                ? null
                                : (value) {
                                    if (value != null) {
                                      _setWash(
                                        wash,
                                        subscriptionChangesForStatus(value),
                                      );
                                    }
                                  },
                          ),
                          if(wash['paid_subscription_ends_at']==null) DropdownButton<String>(
                            value:
                                const [
                                  'monthly',
                                  'annual',
                                ].contains(wash['subscription_plan'])
                                ? wash['subscription_plan'] as String
                                : null,
                            hint: Text(context.l10n.text('subscription_plan')),
                            items: [
                              DropdownMenuItem(
                                value: 'monthly',
                                child: Text(context.l10n.text('monthly')),
                              ),
                              DropdownMenuItem(
                                value: 'annual',
                                child: Text(context.l10n.text('annual')),
                              ),
                            ],
                            onChanged: _saving.contains(wash['id'].toString())
                                ? null
                                : (value) {
                                    if (value != null) {
                                      _setWash(wash, {
                                        'subscription_plan': value,
                                      });
                                    }
                                  },
                          ),
                  ]),
                  const SizedBox(height: 8),
                  AdminWashActions(
                    washName:
                        wash['name']?.toString() ?? context.l10n.text('wash'),
                    active: wash['is_active'] != false,
                    busy: _saving.contains(wash['id'].toString()),
                    onAction: (action) => _manageWash(wash, action),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _complaintList(List<Map<String, dynamic>> complaints) {
    if (complaints.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(40),
          child: Text(context.l10n.text('no_complaints_found')),
        ),
      );
    }
    return Column(
      children: [
        for (final complaint in complaints)
          Card(
            child: ListTile(
              leading: const Icon(Icons.report_gmailerrorred_outlined),
              title: Text(
                complaint['subject']?.toString() ??
                    complaint['title']?.toString() ??
                    context.l10n.text('wash_complaint'),
              ),
              subtitle: Text(
                [
                  complaint['message'],
                  complaint['description'],
                  complaint['wash_name'],
                  if(complaint['created_at']!=null) shortDate(complaint['created_at']),
                ].where((value) => value != null).join('\n'),
              ),
              trailing: _isResolved(complaint)
                  ? Chip(label: Text(context.l10n.text('resolved')))
                  : TextButton(
                      onPressed: () => _resolveComplaint(complaint),
                      child: Text(context.l10n.text('resolve')),
                    ),
            ),
          ),
      ],
    );
  }

  bool _isResolved(Map<String, dynamic> complaint) {
    final status = complaint['status']?.toString().toLowerCase();
    return complaint['resolved'] == true ||
        complaint['is_resolved'] == true ||
        status == 'resolved' ||
        status == 'closed';
  }

  Future<void> _manageWash(
    Map<String, dynamic> wash,
    AdminWashAction action,
  ) async {
    final id = wash['id']?.toString();
    if (id == null || !_saving.add(id)) return;
    setState(() {});
    try {
      final result = await widget.client
          .rpc(
            'admin_manage_wash',
            params: {
              'p_wash_id': id,
              'p_expected_name': wash['name'],
              'p_action': action.name,
            },
          )
          .timeout(_initialQueryTimeout);
      if (!mounted) return;
      final status = result?.toString() ?? '';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.l10n.text(adminWashResultKey(status)))),
      );
      // Refresh success and stale-record failures. Related-history failures
      // leave the original wash visible, allowing the safe archive option.
      if (const {
        'deleted',
        'archived',
        'restored',
        'changed',
        'not_found',
      }.contains(status)) {
        await _refresh();
      }
    } on PostgrestException catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(context.l10n.text(adminWashErrorKey(error.code))),
          ),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.l10n.text('wash_action_failed'))),
        );
      }
    } finally {
      _saving.remove(id);
      if (mounted) setState(() {});
    }
  }

  Future<void> _setWash(
    Map<String, dynamic> wash,
    Map<String, dynamic> changes,
  ) async {
    final id = wash['id'].toString();
    if (!_saving.add(id)) return;
    setState(() {});
    try {
      final ok = await guardWashUpdate(
        () => widget.client
            .from('washes')
            .update(changes)
            .eq('id', wash['id'])
            .select('id')
            .single(),
        onError: (error) {
          if (mounted) _showError(error);
        },
      );
      if (ok && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.l10n.text('saved_successfully'))),
        );
        await _refresh();
      }
    } finally {
      _saving.remove(id);
      if (mounted) setState(() {});
    }
  }

  Future<void> _resolveComplaint(Map<String, dynamic> complaint) async {
    final Map<String, dynamic> changes;
    if (complaint.containsKey('is_resolved')) {
      changes = {'is_resolved': true};
    } else if (complaint.containsKey('resolved')) {
      changes = {'resolved': true};
    } else if (complaint.containsKey('status')) {
      changes = {'status': 'resolved'};
    } else if (complaint.containsKey('resolved_at')) {
      changes = {'resolved_at': DateTime.now().toUtc().toIso8601String()};
    } else {
      _showError(
        StateError(context.l10n.text('complaint_resolution_field_missing')),
      );
      return;
    }
    final id = complaint['id'];
    if (id == null) {
      _showError(StateError(context.l10n.text('complaint_id_missing')));
      return;
    }
    try {
      await widget.client.from('wash_complaints').update(changes).eq('id', id).select('id').single();
      await _refresh();
    } catch (error) {
      if (mounted) _showError(error);
    }
  }

  void _showError(Object error) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(error.toString())));
  }
}

class _AdminData {
  const _AdminData({required this.washes, required this.complaints});

  final List<Map<String, dynamic>> washes;
  final List<Map<String, dynamic>> complaints;
}

class _AdminError extends StatelessWidget {
  const _AdminError({required this.error, required this.onRetry});

  final Object error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(error.toString(), textAlign: TextAlign.center),
          TextButton(
            onPressed: onRetry,
            child: Text(context.l10n.text('retry')),
          ),
        ],
      ),
    ),
  );
}
