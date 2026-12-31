import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'app_localizations.dart';
import 'dashboard_common.dart';

const _timeout = Duration(seconds: 20);

Map<String, dynamic> _object(Object? value) =>
    value is Map ? Map<String, dynamic>.from(value) : {};

String _period(BuildContext context, Object? value) => switch(value) {
  'monthly' => context.l10n.text('monthly'),
  'annual' => context.l10n.text('annual'),
  _ => context.l10n.text('sub_unknown_plan'),
};

String _statusLabel(BuildContext context, Map<String, dynamic> state) {
  final status = state['status'];
  final paid = dateTime(state['paid_until']);
  final trial = dateTime(state['trial_until']);
  if (status == 'active' && (paid == null || paid.isAfter(DateTime.now()))) {
    return paid == null
        ? context.l10n.text('sub_legacy_active')
        : '${_period(context, state['plan'])} · ${context.l10n.text('sub_expires')} ${shortDate(paid)}';
  }
  if (status == 'trial' && trial != null && trial.isAfter(DateTime.now())) {
    return '${context.l10n.text('trial')} · ${context.l10n.text('sub_expires')} ${shortDate(trial)}';
  }
  return context.l10n.text('sub_expired');
}

/// Read-only settings row; activation is always a separate explicit workflow.
class SubscriptionStatusTile extends StatefulWidget {
  const SubscriptionStatusTile({super.key, required this.client,
    required this.washId, required this.onOpen});
  final SupabaseClient client;
  final String washId;
  final Future<void> Function() onOpen;

  @override
  State<SubscriptionStatusTile> createState() => _SubscriptionStatusTileState();
}

class _SubscriptionStatusTileState extends State<SubscriptionStatusTile> {
  late Future<Map<String, dynamic>> _state;
  Timer? _timer;
  bool _refreshing = false;

  @override
  void initState() {
    super.initState();
    _state = _load();
    _timer = Timer.periodic(const Duration(minutes: 1), (_) => unawaited(_refresh()));
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _refresh() async {
    if (!mounted || _refreshing) return;
    _refreshing = true;
    final request = _load();
    setState(() { _state = request; });
    try {
      await request;
    } catch (_) {
      // FutureBuilder handles the read failure; next poll can recover.
    } finally {
      _refreshing = false;
    }
  }

  Future<Map<String, dynamic>> _load() async => _object(await widget.client
      .rpc('get_owner_subscription', params: {'p_wash_id': widget.washId})
      .timeout(_timeout));

  @override
  void didUpdateWidget(covariant SubscriptionStatusTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.washId != widget.washId || oldWidget.client != widget.client) {
      _state = _load();
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<Map<String, dynamic>>(
    future: _state,
    builder: (context, snapshot) => Card(child: ListTile(
      leading: const Icon(Icons.credit_card),
      title: Text(context.l10n.text('sub_activate')),
      subtitle: snapshot.hasData ? Text(_statusLabel(context, snapshot.data!)) : null,
      trailing: const Icon(Icons.chevron_right),
      onTap: () async {
        await widget.onOpen();
        if (mounted) await _refresh();
      },
    )),
  );
}

class OwnerSubscriptionPage extends StatefulWidget {
  const OwnerSubscriptionPage({super.key, required this.client, required this.washId});
  final SupabaseClient client;
  final String washId;
  @override
  State<OwnerSubscriptionPage> createState() => _OwnerSubscriptionPageState();
}

class _OwnerSubscriptionPageState extends State<OwnerSubscriptionPage> {
  Map<String, dynamic>? _state;
  bool _loading = false, _busy = false, _error = false;
  Timer? _timer;

  Future<Map<String, dynamic>> _read() async => _object(await widget.client
      .rpc('get_owner_subscription', params: {'p_wash_id': widget.washId})
      .timeout(_timeout));

  @override
  void initState() {
    super.initState();
    unawaited(_load());
    _timer = Timer.periodic(const Duration(seconds: 20), (_) => unawaited(_load()));
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    if (_loading || _busy || !mounted) return;
    _loading = true;
    try {
      final data = await _read();
      if (mounted && !_busy) setState(() { _state = data; _error = false; });
    } catch (_) {
      if (mounted && !_busy) setState(() => _error = true);
    } finally { _loading = false; }
  }

  Future<void> _run(String rpc, Map<String, dynamic> args) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await widget.client.rpc(rpc, params: args).timeout(_timeout);
      final data = await _read();
      if (mounted) setState(() { _state = data; _error = false; });
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(context.l10n.text('sub_action_failed')),
        ));
        // Reload after lost responses; the server's idempotency protects retries.
        try {
          final data = await _read();
          if (mounted) setState(() => _state = data);
        } catch (_) {
          if (mounted) setState(() => _error = true);
        }
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _changePlan(String id) async {
    final confirmed = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
      title: Text(context.l10n.text('sub_change_plan')),
      content: Text(context.l10n.text('sub_change_warning')),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context,false), child: Text(context.l10n.text('cancel'))),
        FilledButton(onPressed: () => Navigator.pop(context,true), child: Text(context.l10n.text('sub_change_plan'))),
      ],
    ));
    if (confirmed == true && mounted) {
      await _run('discard_subscription_quote',{'p_quote_id':id});
    }
  }

  Widget _support(Map<String, dynamic> source) {
    final phone = source['support_phone']?.toString().trim() ?? '';
    if (phone.isEmpty) return const SizedBox.shrink();
    return OutlinedButton.icon(
      onPressed: () => launchExternal(context, Uri(scheme:'tel',path:phone)),
      icon: const Icon(Icons.call_outlined),
      label: Text(context.l10n.text('sub_support')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final state = _state;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.text('sub_activate')), actions: [
        IconButton(onPressed: _busy ? null : _load, tooltip:l10n.text('refresh'),icon:const Icon(Icons.refresh)),
      ]),
      body: state == null
          ? Center(child: _error
            ? OutlinedButton(onPressed:_load,child:Text(l10n.text('retry')))
            : const CircularProgressIndicator())
          : _content(state),
    );
  }

  Widget _content(Map<String,dynamic> state) {
    final l10n=context.l10n;
    final quote=_object(state['quote']);
    final config=_object(state['config']);
    final pending=quote['status']=='pending';
    final id=quote['id']?.toString()??'';
    return ListView(padding:const EdgeInsets.all(16),children:[
      Text(_statusLabel(context,state),style:Theme.of(context).textTheme.titleMedium),
      const SizedBox(height:8),
      if (_busy) const LinearProgressIndicator(),
      if (_error) Text(l10n.text('sub_refresh_failed')),
      if (quote.isEmpty && state['last_status']=='rejected')
        Text(l10n.text('sub_rejected'),style:TextStyle(color:Theme.of(context).colorScheme.error)),
      if (quote.isEmpty && state['last_status']=='approved')
        Text(l10n.text('sub_approved')),
      if (pending) ...[
        Card(child:Padding(padding:const EdgeInsets.all(16),child:Column(
          crossAxisAlignment:CrossAxisAlignment.start,children:[
            Text(l10n.text('sub_pending'),style:Theme.of(context).textTheme.titleMedium),
            const SizedBox(height:8),
            Text('${_period(context,quote['plan'])} · ${money(quote['amount'])} TRY'),
            Text(l10n.text('sub_pending_explanation')),
          ],
        ))),
      ] else if (quote.isNotEmpty && state['can_request']!=true) ...[
        Text(l10n.text('sub_inactive')),
        Text('${_period(context,quote['plan'])} · ${money(quote['amount'])} TRY'),
        FilledButton(onPressed:_busy?null:()=>_run('submit_subscription_transfer',{'p_quote_id':id}),child:Text(l10n.text('sub_transferred'))),
      ] else if (quote.isNotEmpty) ...[
        Card(child:Padding(padding:const EdgeInsets.all(16),child:Column(
          crossAxisAlignment:CrossAxisAlignment.stretch,children:[
            Text('${_period(context,quote['plan'])} · ${money(quote['amount'])} TRY',
              style:Theme.of(context).textTheme.titleLarge),
            const SizedBox(height:12),
            Text(l10n.text('sub_transfer_instructions')),
            const SizedBox(height:12),
            Text(l10n.text('sub_beneficiary')),
            SelectableText(quote['beneficiary']?.toString()??''),
            const SizedBox(height:8),
            Text('IBAN'),
            SelectableText(quote['iban']?.toString()??''),
            OutlinedButton.icon(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text:quote['iban']?.toString()??''));
                if(mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(l10n.text('sub_copied'))));
              },
              icon:const Icon(Icons.copy), label:Text(l10n.text('sub_copy_iban')),
            ),
            const SizedBox(height:12),
            FilledButton(
              key:const ValueKey('subscription-transfer-submitted'),
              onPressed:_busy?null:()=>_run('submit_subscription_transfer',{'p_quote_id':id}),
              child:Text(l10n.text('sub_transferred')),
            ),
            TextButton(onPressed:_busy?null:()=>_changePlan(id),child:Text(l10n.text('sub_change_plan'))),
          ],
        ))),
      ] else if (state['can_request']!=true) ...[
        Text(l10n.text('sub_inactive')),
      ] else if (config.isEmpty) ...[
        Text(l10n.text('sub_unconfigured')),
      ] else ...[
        Text(l10n.text('sub_choose_plan')),
        const SizedBox(height:12),
        for(final plan in ['monthly','annual']) ...[
          FilledButton(
            key:ValueKey('subscription-plan-$plan'),
            onPressed:_busy?null:()=>_run('create_subscription_quote',{'p_wash_id':widget.washId,'p_plan':plan}),
            child:Text('${l10n.text(plan)} · ${money(config['${plan}_price'])} TRY'),
          ),
          const SizedBox(height:8),
        ],
      ],
      const SizedBox(height:12),
      if (!_error) _support(config),
    ]);
  }
}

class AdminSubscriptionsPage extends StatefulWidget {
  const AdminSubscriptionsPage({super.key,required this.client});
  final SupabaseClient client;
  @override
  State<AdminSubscriptionsPage> createState()=>_AdminSubscriptionsPageState();
}

class _AdminSubscriptionsPageState extends State<AdminSubscriptionsPage> {
  final _monthly=TextEditingController(),_annual=TextEditingController(),
    _beneficiary=TextEditingController(),_iban=TextEditingController(),_phone=TextEditingController();
  Map<String,dynamic>? _data;
  bool _busy=false,_error=false,_polling=false;
  Timer? _timer;
  Future<Map<String,dynamic>> _read() async => _object(await widget.client
      .rpc('get_admin_subscriptions').timeout(_timeout));
  @override
  void initState(){super.initState();unawaited(_load());_timer=Timer.periodic(const Duration(seconds:20),(_)=>unawaited(_poll()));}
  @override
  void dispose(){_timer?.cancel();_monthly.dispose();_annual.dispose();_beneficiary.dispose();_iban.dispose();_phone.dispose();super.dispose();}

  Future<void> _poll() async {
    if(_busy||_polling||!mounted)return;
    _polling=true;
    try {
      final data=await _read();
      if(mounted&&!_busy)setState(()=>_data=data);
    } catch (_) { /* Keep the last successful inbox; refresh remains available. */ }
    finally {_polling=false;}
  }

  Future<void> _load({bool resetFields=true}) async {
    if(_busy)return;
    setState(()=>_busy=true);
    try {
      final data=await _read();
      if(!mounted)return;
      if(resetFields){
        final c=_object(data['config']);
        _monthly.text=c['monthly_price']?.toString()??'';
        _annual.text=c['annual_price']?.toString()??'';
        _beneficiary.text=c['beneficiary']?.toString()??'';
        _iban.text=c['iban']?.toString()??'';
        _phone.text=c['support_phone']?.toString()??'';
      }
      setState((){_data=data;_error=false;});
    }catch(_){if(mounted)setState(()=>_error=true);}
    finally{if(mounted)setState(()=>_busy=false);}
  }

  Future<void> _mutate(String name,Map<String,dynamic> params) async {
    if(_busy)return;
    setState(()=>_busy=true);
    try{
      await widget.client.rpc(name,params:params).timeout(_timeout);
      final data=await _read();
      if(mounted)setState((){_data=data;_error=false;});
    }catch(_){
      if(mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content:Text(context.l10n.text('sub_action_failed')),
        ));
      }
    }finally{if(mounted)setState(()=>_busy=false);}
  }

  Future<void> _save() async {
    final monthly=double.tryParse(_monthly.text.trim().replaceAll(',','.'));
    final annual=double.tryParse(_annual.text.trim().replaceAll(',','.'));
    if(monthly==null||annual==null||!monthly.isFinite||!annual.isFinite||
      monthly<=0||annual<=0||_beneficiary.text.trim().isEmpty||_iban.text.trim().isEmpty){
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(context.l10n.text('sub_invalid_settings'))));
      return;
    }
    await _mutate('admin_subscription_config',{
      'p_monthly':monthly,'p_annual':annual,'p_beneficiary':_beneficiary.text.trim(),
      'p_iban':_iban.text.trim(),'p_support_phone':_phone.text.trim(),
    });
  }

  Future<void> _review(Map<String,dynamic> q,bool accept) async {
    final yes=await showDialog<bool>(context:context,builder:(context)=>AlertDialog(
      title:Text(context.l10n.text(accept?'sub_confirm_activation':'sub_reject')),
      content:Text('${q['wash_name']}\n${money(q['amount'])} TRY · ${_period(context,q['plan'])}\n\n${context.l10n.text(accept?'sub_confirm_bank':'sub_reject_warning')}'),
      actions:[
        TextButton(onPressed:()=>Navigator.pop(context,false),child:Text(context.l10n.text('cancel'))),
        FilledButton(onPressed:()=>Navigator.pop(context,true),child:Text(context.l10n.text(accept?'sub_confirm_activation':'sub_reject'))),
      ],
    ));
    if(yes==true&&mounted)await _mutate('review_subscription_transfer',{'p_quote_id':q['id'],'p_accept':accept});
  }

  Widget _field(TextEditingController c,String label,{TextInputType? keyboard}) =>Padding(
    padding:const EdgeInsets.only(bottom:10),child:TextField(controller:c,enabled:!_busy,keyboardType:keyboard,
      decoration:InputDecoration(labelText:label)),
  );

  @override
  Widget build(BuildContext context){
    final l10n=context.l10n;
    final data=_data;
    final rows=(data?['requests'] as List?)??const [];
    return Scaffold(appBar:AppBar(title:Text(l10n.text('sub_admin')),actions:[
      IconButton(onPressed:_busy?null:()=>_load(resetFields:false),tooltip:l10n.text('refresh'),icon:const Icon(Icons.refresh)),
    ]),body:data==null?Center(child:_error?OutlinedButton(onPressed:_load,child:Text(l10n.text('retry'))):const CircularProgressIndicator()):
      ListView(padding:const EdgeInsets.all(16),children:[
        Text(l10n.text('sub_inbox'),style:Theme.of(context).textTheme.titleLarge),
        if(_busy)const LinearProgressIndicator(),
        if(rows.isEmpty)Padding(padding:const EdgeInsets.symmetric(vertical:12),child:Text(l10n.text('sub_no_pending'))),
        for(final row in rows) _requestCard(_object(row)),
        const SizedBox(height:16),
        Text(l10n.text('sub_config'),style:Theme.of(context).textTheme.titleLarge),
        const SizedBox(height:8),
        _field(_monthly,l10n.text('sub_monthly_price'),keyboard:const TextInputType.numberWithOptions(decimal:true)),
        _field(_annual,l10n.text('sub_annual_price'),keyboard:const TextInputType.numberWithOptions(decimal:true)),
        _field(_beneficiary,l10n.text('sub_beneficiary')),
        _field(_iban,'IBAN'),
        _field(_phone,l10n.text('sub_support_optional'),keyboard:TextInputType.phone),
        FilledButton(onPressed:_busy?null:_save,child:Text(l10n.text('sub_save_config'))),
      ]));
  }

  Widget _requestCard(Map<String,dynamic> q)=>Card(child:Padding(padding:const EdgeInsets.all(12),
    child:Column(crossAxisAlignment:CrossAxisAlignment.stretch,children:[
      Text(q['wash_name']?.toString()??'',style:Theme.of(context).textTheme.titleMedium),
      Text('${_period(context,q['plan'])} · ${money(q['amount'])} TRY'),
      Text(shortDate(q['submitted_at'])),
      Text(q['beneficiary']?.toString()??''),
      SelectableText(q['iban']?.toString()??''),
      const SizedBox(height:8),
      FilledButton(onPressed:_busy?null:()=>_review(q,true),child:Text(context.l10n.text('sub_confirm_activation'))),
      TextButton(onPressed:_busy?null:()=>_review(q,false),child:Text(context.l10n.text('sub_reject'))),
    ]),
  ));
}
