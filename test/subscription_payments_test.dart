import 'dart:convert';
import 'dart:ui' show Size;

import 'package:beniyika/app_localizations.dart';
import 'package:beniyika/oto_theme.dart';
import 'package:beniyika/subscription_payments.dart';
import 'package:flutter_localizations/flutter_localizations.dart' as fl;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart' as ui;
import 'package:supabase_flutter/supabase_flutter.dart';

class SubscriptionFixture {
  Map<String,dynamic>? quote;
  bool configured=true, available=true;
  String? lastStatus;
  String ownerStatus='trial';
  String? paidUntil;
  int submits=0, reviews=0, configWrites=0;
  final calls=<Map<String,dynamic>>[];
  // Synthetic display values only. Never a real beneficiary or usable IBAN.
  final config=<String,dynamic>{
    'monthly_price':120,'annual_price':1200,'beneficiary':'SYNTHETIC FIXTURE',
    'iban':'TR000000000000000000000000','support_phone':null,
  };
  Future<http.Response> call(http.Request request) async {
    expect(request.url.host,'example.test');
    final name=request.url.path.split('/').last;
    final decoded=request.body.isEmpty?null:jsonDecode(request.body);
    final body=decoded is Map?Map<String,dynamic>.from(decoded):<String,dynamic>{};
    calls.add({'rpc':name,...body});
    Object? result;
    switch(name){
      case 'get_owner_subscription':
        result={'config':configured?config:null,'quote':quote,'status':ownerStatus,'plan':paidUntil==null?'trial':'monthly',
          'trial_until':'2030-01-08T00:00:00Z','paid_until':paidUntil,'can_request':available,
          'last_status':lastStatus};
      case 'create_subscription_quote':
        expect(body.keys.toSet(),{'p_wash_id','p_plan'});
        quote ??= {'id':'fake-quote','wash_id':'fake-wash','wash_name':'Sample wash',
          'plan':body['p_plan'],'amount':body['p_plan']=='monthly'?120:1200,
          'beneficiary':config['beneficiary'],'iban':config['iban'],'status':'draft','support_phone':null};
        result=quote;
      case 'submit_subscription_transfer':
        expect(body,{'p_quote_id':'fake-quote'});
        submits++;
        quote={...quote!,'status':'pending','submitted_at':'2030-01-01T12:00:00Z'};
        result=quote;
      case 'discard_subscription_quote':
        quote=null;
        result=null;
      case 'get_admin_subscriptions':
        result={'config':configured?config:null,'requests':quote?['status']=='pending'?[quote]:[]};
      case 'admin_subscription_config':
        configWrites++;
        expect(body['p_support_phone'],'');
        result=null;
      case 'review_subscription_transfer':
        reviews++;
        expect(body['p_quote_id'],'fake-quote');
        lastStatus=body['p_accept']==true?'approved':'rejected';
        quote={...quote!,'status':lastStatus};
        result=quote;
      default:
        throw StateError('Unexpected synthetic RPC $name');
    }
    return http.Response(jsonEncode(result),200,headers:{'content-type':'application/json'},request:request);
  }
}

Future<void> mount(WidgetTester tester,SubscriptionFixture fixture,ui.Locale locale,
  ui.Widget Function(SupabaseClient) screen) async {
  tester.view.physicalSize=const Size(320,800);
  tester.view.devicePixelRatio=1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final c=(await tester.runAsync(() async{
    final client=SupabaseClient('https://example.test','test-key',httpClient:MockClient(fixture.call));
    await Future<void>.delayed(const Duration(milliseconds:100));
    return client;
  }))!;
  addTearDown(()=>tester.runAsync(c.dispose));
  await tester.pumpWidget(ui.MaterialApp(locale:locale,
    theme:buildOtoWashTheme(locale.languageCode=='ar'?'Cairo':'Montserrat'),
    localizationsDelegates:const [AppLocalizations.delegate,
      ...ui.GlobalMaterialLocalizations.delegates,fl.GlobalWidgetsLocalizations.delegate],
    supportedLocales:AppLocalizations.supportedLocales,home:screen(c)));
  await tester.pumpAndSettle();
}

void main(){
  testWidgets('settings tile refreshes on navigation return and while still visible', (tester) async {
    final f=SubscriptionFixture();
    const locale=ui.Locale('en');
    const l=AppLocalizations(locale);
    await mount(tester,f,locale,(c)=>ui.Scaffold(body:ui.Builder(builder:(context) =>
      SubscriptionStatusTile(client:c,washId:'fake-wash',onOpen:() async {
        await ui.Navigator.of(context).push<void>(ui.MaterialPageRoute(builder:(_)=>
          OwnerSubscriptionPage(client:c,washId:'fake-wash')));
      }),
    )));
    expect(find.textContaining('2030'),findsOneWidget);
    await tester.tap(find.text(l.text('sub_activate')));
    await tester.pumpAndSettle();
    expect(find.byType(OwnerSubscriptionPage),findsOneWidget);
    f.ownerStatus='active';
    f.paidUntil='2031-02-01T00:00:00Z';
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.textContaining('2031'),findsOneWidget);
    f.paidUntil='2032-02-01T00:00:00Z';
    await tester.pump(const Duration(minutes:1));
    await tester.pumpAndSettle();
    expect(find.textContaining('2032'),findsOneWidget);
    expect(tester.takeException(),isNull);
    await tester.pumpWidget(const ui.SizedBox.shrink());
  });

  testWidgets('owner Arabic: two plans, immutable displayed quote, one transfer report and pending state', (tester) async{
    final f=SubscriptionFixture();
    const locale=ui.Locale('ar');
    const l=AppLocalizations(locale);
    await mount(tester,f,locale,(c)=>OwnerSubscriptionPage(client:c,washId:'fake-wash'));
    expect(find.byKey(const ui.ValueKey('subscription-plan-monthly')),findsOneWidget);
    expect(find.byKey(const ui.ValueKey('subscription-plan-annual')),findsOneWidget);
    await tester.tap(find.byKey(const ui.ValueKey('subscription-plan-monthly')));
    await tester.pumpAndSettle();
    expect(find.text('SYNTHETIC FIXTURE'),findsOneWidget);
    expect(find.text('TR000000000000000000000000'),findsOneWidget);
    expect(find.text(l.text('sub_support')),findsNothing);
    f.config['support_phone']='000';
    await tester.pump(const Duration(seconds:20));
    await tester.pumpAndSettle();
    expect(find.text(l.text('sub_support')),findsOneWidget);
    f.config['support_phone']=null;
    await tester.pump(const Duration(seconds:20));
    await tester.pumpAndSettle();
    expect(find.text(l.text('sub_support')),findsNothing);
    final transfer=find.byKey(const ui.ValueKey('subscription-transfer-submitted'));
    await tester.ensureVisible(transfer);
    await tester.tap(transfer);
    await tester.pumpAndSettle();
    expect(f.submits,1);
    expect(find.text(l.text('sub_pending')),findsOneWidget);
    expect(transfer,findsNothing);
    expect(tester.takeException(),isNull);
    await tester.pumpWidget(const ui.SizedBox.shrink());
  });

  testWidgets('owner inactive or unconfigured: no plan or transfer actions', (tester) async{
    final f=SubscriptionFixture()..available=false;
    const locale=ui.Locale('tr');
    const l=AppLocalizations(locale);
    await mount(tester,f,locale,(c)=>OwnerSubscriptionPage(client:c,washId:'fake-wash'));
    expect(find.text(l.text('sub_inactive')),findsOneWidget);
    expect(find.byKey(const ui.ValueKey('subscription-plan-monthly')),findsNothing);
    expect(f.submits,0);
    await tester.pumpWidget(const ui.SizedBox.shrink());
  });

  testWidgets('administrator: manually confirm displayed bank receipt, cancel causes no action', (tester) async{
    final f=SubscriptionFixture()..quote={'id':'fake-quote','wash_name':'Sample wash','plan':'annual',
      'amount':1200,'status':'pending','submitted_at':'2030-01-01T12:00:00Z',
      'beneficiary':'SYNTHETIC FIXTURE','iban':'TR000000000000000000000000'};
    const locale=ui.Locale('en');
    const l=AppLocalizations(locale);
    await mount(tester,f,locale,(c)=>AdminSubscriptionsPage(client:c));
    expect(find.text('Sample wash'),findsOneWidget,reason:'RPC calls: ${f.calls}; visible text: ${tester.widgetList<ui.Text>(find.byType(ui.Text)).map((w)=>w.data).toList()}');
    final confirm=find.widgetWithText(ui.FilledButton,l.text('sub_confirm_activation'));
    await tester.ensureVisible(confirm);
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    expect(find.textContaining(l.text('sub_confirm_bank')),findsOneWidget);
    expect(f.reviews,0);
    await tester.tap(find.text(l.text('cancel')));
    await tester.pumpAndSettle();
    expect(f.reviews,0);
    await tester.tap(confirm);
    await tester.pumpAndSettle();
    final dialog=find.byType(ui.AlertDialog);
    await tester.tap(find.descendant(of:dialog,matching:find.widgetWithText(ui.FilledButton,l.text('sub_confirm_activation'))));
    await tester.pumpAndSettle();
    expect(f.reviews,1);
    expect(f.lastStatus,'approved');
    expect(find.text(l.text('sub_no_pending')),findsOneWidget);
    expect(tester.takeException(),isNull);
    await tester.pumpWidget(const ui.SizedBox.shrink());
  });

  testWidgets('administrator can reject a pending transfer without approval', (tester) async{
    final f=SubscriptionFixture()..quote={'id':'fake-quote','wash_name':'Sample wash','plan':'monthly',
      'amount':120,'status':'pending','submitted_at':'2030-01-01T12:00:00Z',
      'beneficiary':'SYNTHETIC FIXTURE','iban':'TR000000000000000000000000'};
    const locale=ui.Locale('ar');
    const l=AppLocalizations(locale);
    await mount(tester,f,locale,(c)=>AdminSubscriptionsPage(client:c));
    final reject=find.widgetWithText(ui.TextButton,l.text('sub_reject'));
    await tester.ensureVisible(reject);
    await tester.tap(reject);
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of:find.byType(ui.AlertDialog),
      matching:find.widgetWithText(ui.FilledButton,l.text('sub_reject'))));
    await tester.pumpAndSettle();
    expect(f.reviews,1);
    expect(f.lastStatus,'rejected');
    expect(find.text(l.text('sub_no_pending')),findsOneWidget);
    expect(tester.takeException(),isNull);
    await tester.pumpWidget(const ui.SizedBox.shrink());
  });
}
