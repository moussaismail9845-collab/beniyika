import 'dart:convert';
import 'dart:ui' show Size;

import 'package:beniyika/app_language.dart';
import 'package:beniyika/app_localizations.dart';
import 'package:beniyika/customer_dashboard.dart';
import 'package:beniyika/oto_theme.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_localizations/flutter_localizations.dart' as fl;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart' as ui;
import 'package:supabase_flutter/supabase_flutter.dart';

const customer = '11111111-1111-4111-8111-111111111111';
const alpha = '22222222-2222-4222-8222-222222222222';
const closed = '33333333-3333-4333-8333-333333333333';
const empty = '44444444-4444-4444-8444-444444444444';
const token = '55555555-5555-4555-8555-555555555555';

/// Every HTTP request is intercepted. No account, API or data exists outside
/// this fixture. The actual production widgets and Supabase SDK run in CI.
class CustomerFixture {
  final List<Map<String, dynamic>> washes = [
    {'id': alpha, 'name':'Alpha Wash', 'city':'Gaziantep', 'address':'Demo Street',
      'phone':'', 'is_open':true, 'rating':4.8,'rating_count':19},
    {'id': closed, 'name':'Closed Wash', 'city':'Gaziantep', 'address':'Demo Street',
      'is_open':false,'rating':4.0,'rating_count':4},
    {'id': empty, 'name':'Empty Wash', 'city':'Kilis', 'address':'Demo Street',
      'is_open':true,'rating':5.0,'rating_count':0},
  ];
  final List<Map<String, dynamic>> requests = [];
  final List<Map<String, dynamic>> inserted = [];
  final List<Map<String, dynamic>> favorites = [];
  final List<Map<String, dynamic>> tickets = [
    {
      'id': '66666666-6666-4666-8666-666666666666',
      'customer_id':customer,'wash_id':alpha,'plate_number':'27 ACTIVE',
      'car_info':'Toyota Corolla','car_size':'sedan',
      'status':'washing','service_name':'Basic Wash','price':120,
      'created_at':'2026-12-01T10:00:00Z',
      'track_token':token,
    },
    {
      'id':'77777777-7777-4777-8777-777777777777',
      'customer_id':customer,'wash_id':alpha,'plate_number':'27 CANCELLED',
      'car_info':'Toyota Corolla','car_size':'sedan',
      'status':'cancelled','service_name':'Basic Wash','price':120,
      'created_at':'2026-11-01T10:00:00Z',
    },
    {
      'id':'88888888-8888-4888-8888-888888888888',
      'customer_id':customer,'wash_id':alpha,'plate_number':'27 OLD',
      'car_info':'Toyota Corolla','car_size':'sedan',
      'status':'delivered','service_name':'Basic Wash','price':120,
      'created_at':'2026-11-01T09:00:00Z','completed_at':'2026-11-01T10:00:00Z',
      'payment_method':'cash','rating':null,
    },
  ];

  http.Response reply(http.Request request, Object value, {int status=200}) =>
    http.Response(jsonEncode(value),status,
      headers:{'content-type':'application/json'}, request:request);

  Future<http.Response> call(http.Request request) async {
    expect(request.url.host,'example.test',reason:'No production requests permitted');
    final path = request.url.path.split('/').last;
    final params = request.url.queryParameters;
    final body = request.body.isEmpty ? <String,dynamic>{} :
      Map<String,dynamic>.from(jsonDecode(request.body) as Map);
    requests.add({'path':path,'method':request.method,'params':params,'body':body});
    if(path=='get_marketplace_washes') {
      final search=body['p_search']?.toString().toLowerCase()??'';
      final city=body['p_city'];
      final offset=body['p_offset'] as int? ?? 0;
      final limit=body['p_limit'] as int? ?? 13;
      return reply(request,washes.where((w)=>
        w['name'].toString().toLowerCase().contains(search) &&
        (city==null || w['city']==city)).skip(offset).take(limit).toList());
    }
    if(path=='customer_favorites') {
      if(request.method=='POST') {favorites.add(body);return reply(request,[],status:201);}
      if(request.method=='DELETE') {
        favorites.removeWhere((f)=>'eq.${f['wash_id']}'==params['wash_id']);
        return reply(request,[]);
      }
      return reply(request,favorites);
    }
    if(path=='wash_services') {
      return reply(request,params['wash_id']=='eq.$empty'? [] : [
        {'name':'Basic Wash','price':120,'price_sedan':120,'price_suv':150,
         'pickup_delivery_fee':50},
      ]);
    }
    if(path=='wash_tickets') {
      if(request.method=='POST') {
        expect(body['customer_id'],customer);
        inserted.add(body);
        tickets.insert(0,{...body,'id':'99999999-9999-4999-8999-999999999999',
          'created_at':DateTime.now().toUtc().toIso8601String(),'track_token':token});
        return reply(request,{'track_token':token},status:201);
      }
      expect(params['customer_id'],'eq.$customer');
      if(params['select']=='track_token') return reply(request,{'track_token':token});
      Iterable<Map<String,dynamic>> rows=tickets;
      if(params['or']?.contains('status.in.')==true) {
        rows=rows.where((r)=>['washing','booked','waiting','ready'].contains(r['status']));
      } else if(params['status']!=null) {
        rows=rows.where((r)=>['delivered','cancelled'].contains(r['status']));
      }
      final selection=params['select']??'*';
      final limit=int.tryParse(params['limit']??'101')??101;
      return reply(request,rows.take(limit).map((row)=>selection=='*'?row:
        {for(final key in selection.split(',')) key:row[key]}).toList());
    }
    throw StateError('Unexpected mock request: ${request.method} ${request.url}');
  }
}

Future<SupabaseClient> mountCustomer(
  WidgetTester tester, CustomerFixture fixture, ui.Locale locale, double width,
) async {
  tester.view.physicalSize=Size(width,800);
  tester.view.devicePixelRatio=1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(()=>selectedAppLocale.value=null);
  final client=(await tester.runAsync(() async {
    final c=SupabaseClient('https://example.test','test-key',
      httpClient:MockClient(fixture.call));
    await Future<void>.delayed(const Duration(milliseconds:100));
    return c;
  }))!;
  addTearDown(() async {await tester.runAsync(client.dispose);});
  final user=User(id:customer,appMetadata:const {},
    userMetadata:const {'full_name':'Synthetic Customer','phone':'05550000000'},
    aud:'authenticated',createdAt:'2026-12-01T00:00:00Z');
  await tester.pumpWidget(ui.MaterialApp(locale:locale,
    theme:buildOtoWashTheme(locale.languageCode=='ar'?'Cairo':'Montserrat'),
    localizationsDelegates:const [AppLocalizations.delegate,
      ...ui.GlobalMaterialLocalizations.delegates,fl.GlobalWidgetsLocalizations.delegate],
    supportedLocales:AppLocalizations.supportedLocales,
    home:CustomerDashboard(client:client,user:user)));
  await tester.pumpAndSettle();
  return client;
}

Future<void> finish(WidgetTester tester) async {
  await tester.pumpWidget(const ui.SizedBox.shrink());
  await tester.pump(const Duration(seconds:16));
  expect(tester.takeException(),isNull);
}

Future<void> search(WidgetTester tester,String value) async {
  final field=find.byType(ui.TextField).first;
  await tester.ensureVisible(field);
  await tester.enterText(field,value);
  await tester.pump(const Duration(milliseconds:400));
  await tester.pumpAndSettle();
  tester.testTextInput.hide();
  await tester.pumpAndSettle();
}

Finder actionInWash(String name, String label) {
  final card=find.ancestor(of:find.text(name),matching:find.byType(ui.Card)).first;
  return find.descendant(of:card,matching:find.widgetWithText(ui.FilledButton,label));
}

void main() {
  for(final locale in [const ui.Locale('ar'),const ui.Locale('tr')]) {
    final l10n=AppLocalizations(locale);
    final width=locale.languageCode=='ar'?320.0:360.0;

    testWidgets('customer ${locale.languageCode}: search, city switch, favorite, history and settings',
      (tester) async {
      final fixture=CustomerFixture();
      await mountCustomer(tester,fixture,locale,width);
      expect(find.textContaining('27 ACTIVE'),findsOneWidget);
      fixture.tickets.first['status']='ready';
      await tester.pump(const Duration(seconds:16));
      await tester.pumpAndSettle();
      expect(find.text(l10n.text('ready')),findsWidgets);
      debugPrint('AUDIT ${locale.languageCode}: polling changes active ticket to ready from fixture');
      await search(tester,'Alpha');
      expect(find.text('Alpha Wash'),findsWidgets);
      expect(find.text('Closed Wash'),findsNothing);
      expect(fixture.requests.any((r)=>r['path']=='get_marketplace_washes' &&
        (r['body'] as Map)['p_search']=='Alpha'),isTrue);
      final city=find.byType(ui.Switch).first;
      await tester.ensureVisible(city);
      await tester.tap(city);
      await tester.pumpAndSettle();
      expect(fixture.requests.any((r)=>r['path']=='get_marketplace_washes' &&
        (r['body'] as Map)['p_city']==null),isTrue);
      final favorite=find.byWidgetPredicate((w)=>w is ui.IconButton &&
        w.tooltip==l10n.text('pin_favorite'));
      await tester.ensureVisible(favorite);
      await tester.tap(favorite);
      await tester.pumpAndSettle();
      expect(fixture.favorites.single['wash_id'],alpha);
      final remove=find.byWidgetPredicate((w)=>w is ui.IconButton &&
        w.tooltip==l10n.text('remove_favorite'));
      expect(remove,findsOneWidget);
      await tester.tap(remove);
      await tester.pumpAndSettle();
      expect(fixture.favorites,isEmpty);

      await search(tester,'Closed');
      final disabled=actionInWash('Closed Wash',l10n.text('book'));
      await tester.ensureVisible(disabled);
      expect(tester.widget<ui.FilledButton>(disabled).onPressed,isNull);
      expect(fixture.inserted,isEmpty);
      debugPrint('AUDIT ${locale.languageCode}: closed wash has disabled booking; no write');

      await tester.tap(find.text(l10n.text('wash_history')).last);
      await tester.pumpAndSettle();
      expect(find.textContaining('27 CANCELLED'),findsOneWidget);
      expect(find.textContaining('27 OLD'),findsOneWidget);
      final historyRate=find.widgetWithText(ui.FilledButton,l10n.text('rate_wash'));
      expect(historyRate,findsNothing);
      debugPrint('AUDIT ${locale.languageCode}: history shows cancelled and old delivered tickets; no review button for old unrated delivery');
      await tester.tap(find.text(l10n.text('settings')).last);
      await tester.pumpAndSettle();
      expect(find.text(l10n.text('language')),findsOneWidget);
      expect(find.text(l10n.text('change_password')),findsOneWidget);
      expect(find.text(l10n.text('sign_out')),findsOneWidget);
      expect(fixture.inserted,isEmpty);
      await finish(tester);
    });

    testWidgets('customer ${locale.languageCode}: actual booking route with service and date sends one fixture request',
      (tester) async {
      final fixture=CustomerFixture();
      await mountCustomer(tester,fixture,locale,width);
      await search(tester,'Alpha');
      final open=actionInWash('Alpha Wash',l10n.text('book'));
      await tester.ensureVisible(open);
      await tester.tap(open);
      await tester.pumpAndSettle();
      expect(find.byType(BookAppointmentPage),findsOneWidget);
      final submit=find.widgetWithText(ui.FilledButton,l10n.text('book'));
      expect(submit.hitTestable(),findsOneWidget);
      expect(tester.widget<ui.FilledButton>(submit).onPressed,isNull);
      final recent=find.widgetWithText(ui.ActionChip,'27 ACTIVE');
      await tester.ensureVisible(recent);
      await tester.tap(recent);
      await tester.pumpAndSettle();
      expect(find.text('Toyota'),findsOneWidget);
      expect(find.text('Corolla'),findsOneWidget);
      final service=find.widgetWithText(ui.CheckboxListTile,'Basic Wash');
      await tester.ensureVisible(service);
      await tester.tap(service);
      await tester.pumpAndSettle();
      final date=find.widgetWithText(ui.OutlinedButton,l10n.text('choose_appointment_time'));
      await tester.ensureVisible(date);
      await tester.tap(date);
      await tester.pumpAndSettle();
      final dateConfirm=find.descendant(of:find.byType(ui.DatePickerDialog),
        matching:find.byType(ui.TextButton)).last;
      await tester.tap(dateConfirm);
      await tester.pumpAndSettle();
      final timeConfirm=find.descendant(of:find.byType(ui.TimePickerDialog),
        matching:find.byType(ui.TextButton)).last;
      await tester.tap(timeConfirm);
      await tester.pumpAndSettle();
      expect(tester.widget<ui.FilledButton>(submit).onPressed,isNotNull);
      expect(submit.hitTestable(),findsOneWidget);
      await tester.tap(submit);
      // The marketplace retains its booking spinner while the success/link
      // modal is open; waiting for *all* animations to stop would time out.
      // Wait explicitly for the actual expected UI, with a bounded deadline.
      final tracking=find.text(l10n.text('tracking_link'));
      for(var frame=0;frame<30 && tracking.evaluate().isEmpty;frame++) {
        await tester.pump(const Duration(milliseconds:100));
      }
      expect(tracking,findsOneWidget,reason:'Booking requests: ${fixture.requests.where((r)=>r[\'path\']==\'wash_tickets\').toList()}');
      await tester.pump(const Duration(milliseconds:350));
      expect(fixture.inserted,hasLength(1));
      final booking=fixture.inserted.single;
      expect(booking['wash_id'],alpha);
      expect(booking['plate_number'],'27 ACTIVE');
      expect(booking['car_size'],'sedan');
      expect(booking['service_names'],['Basic Wash']);
      expect(booking['price'],120);
      expect(booking['status'],'booked');
      expect(booking['client_request_id'],isNotEmpty);
      expect(find.text(l10n.text('tracking_link')),findsOneWidget);
      debugPrint('AUDIT ${locale.languageCode}: completed form sends one mock booking with correct service/price and displays tracking link');
      await tester.tapAt(const ui.Offset(4, 4));
      await tester.pumpAndSettle();
      await finish(tester);
    });

    testWidgets('customer ${locale.languageCode}: a wash with no services cannot be booked',
      (tester) async {
      final fixture=CustomerFixture();
      await mountCustomer(tester,fixture,locale,width);
      await search(tester,'Empty');
      final open=actionInWash('Empty Wash',l10n.text('book'));
      await tester.ensureVisible(open);
      await tester.tap(open);
      await tester.pumpAndSettle();
      expect(find.byType(BookAppointmentPage),findsOneWidget);
      expect(find.byType(ui.CheckboxListTile),findsNothing);
      final submit=find.widgetWithText(ui.FilledButton,l10n.text('book'));
      expect(tester.widget<ui.FilledButton>(submit).onPressed,isNull);
      expect(fixture.inserted,isEmpty);
      debugPrint('AUDIT ${locale.languageCode}: empty service list opens booking but submit remains disabled');
      await finish(tester);
    });
  }
}
