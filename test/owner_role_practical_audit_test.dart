import 'dart:async';
import 'dart:convert';
import 'dart:ui' show Size;

import 'package:beniyika/app_localizations.dart';
import 'package:beniyika/oto_theme.dart';
import 'package:beniyika/owner_dashboard.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_localizations/flutter_localizations.dart' as fl;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart' as ui;
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
// These two package versions are already pinned transitively by Supabase.
// ignore: depend_on_referenced_packages
import 'package:stream_channel/stream_channel.dart';
// ignore: depend_on_referenced_packages
import 'package:web_socket_channel/web_socket_channel.dart';

// Test-only harness. The invalid host can never be a production Supabase
// endpoint; both HTTP and Realtime transports are replaced in memory.
const _owner = 'audit-owner-fixture';
const _wash = 'audit-wash-fixture';
const _host = 'owner-audit.invalid';

class _MemorySink implements WebSocketSink {
  _MemorySink(this.onFrame, this.onClose);
  final void Function(dynamic) onFrame;
  final void Function() onClose;
  final _done = Completer<void>();
  @override
  Future<void> get done => _done.future;
  @override
  void add(dynamic data) => onFrame(data);
  @override
  void addError(Object error, [StackTrace? stackTrace]) {}
  @override
  Future<void> addStream(Stream<dynamic> stream) async {
    await for (final data in stream) {
      add(data);
    }
  }
  @override
  Future<void> close([int? closeCode, String? closeReason]) async {
    if (_done.isCompleted) return;
    onClose();
    _done.complete();
  }
}

class _MemorySocket extends StreamChannelMixin<dynamic>
    implements WebSocketChannel {
  _MemorySocket() {
    sink = _MemorySink(_receive, () {
      if (!_incoming.isClosed) unawaited(_incoming.close());
    });
  }
  final _incoming = StreamController<dynamic>();
  String? _topic;
  dynamic _joinRef;
  @override
  late final WebSocketSink sink;
  @override
  Stream<dynamic> get stream => _incoming.stream;
  @override
  Future<void> get ready => Future<void>.value();
  @override
  int? get closeCode => null;
  @override
  String? get closeReason => null;
  @override
  String? get protocol => null;

  void _receive(dynamic frame) {
    final decoded = frame is String ? jsonDecode(frame) : frame;
    if (decoded is! List || decoded.length != 5 || _incoming.isClosed) return;
    final joinRef = decoded[0];
    final ref = decoded[1];
    final topic = decoded[2] as String;
    final event = decoded[3];
    final response = <String, dynamic>{};
    if (event == 'phx_join') {
      _topic = topic;
      _joinRef = joinRef;
      final payload = decoded[4] as Map;
      final config = payload['config'] as Map?;
      final changes = config?['postgres_changes'] as List? ?? const [];
      response['postgres_changes'] = [
        for (var i = 0; i < changes.length; i++)
          {...Map<String, dynamic>.from(changes[i] as Map), 'id': i + 1},
      ];
    } else if (event != 'heartbeat' && event != 'phx_leave' && event != 'access_token') {
      return;
    }
    _incoming.add(jsonEncode([
      joinRef, ref, topic, 'phx_reply',
      {'status': 'ok', 'response': response},
    ]));
  }

  void changed(Map<String, dynamic> row, Map<String, dynamic>? old) {
    if (_topic == null || _incoming.isClosed) return;
    _incoming.add(jsonEncode([
      _joinRef, null, _topic, 'postgres_changes',
      {
        'ids': [1],
        'data': {
          'schema': 'public', 'table': 'wash_tickets',
          'type': old == null ? 'INSERT' : 'UPDATE',
          'commit_timestamp': DateTime.now().toUtc().toIso8601String(),
          'columns': [
            for (final key in row.keys) {'name': key, 'type': 'text'},
          ],
          'record': row, 'old_record': old ?? <String, dynamic>{}, 'errors': null,
        },
      },
    ]));
  }
}

class _Fixture {
  final sockets = <_MemorySocket>[];
  final writes = <Map<String, dynamic>>[];
  final unexpected = <String>[];
  final requests = <String>[];
  late final List<Map<String, dynamic>> tickets = [
    _ticket('audit-wait','27WAIT111','waiting','Toyota Corolla'),
    _ticket('audit-wash-active','27WASH222','washing','Kia Sportage'),
    _ticket('audit-ready','27READY333','ready','Toyota Yaris'),
    _ticket('audit-book','27BOOK555','booked','Renault Clio'),
    _ticket('audit-history','27 OLD 444','delivered','Kia Rio'),
  ];

  Map<String,dynamic> _ticket(String id,String plate,String status,String model) => {
    'id':id,'wash_id':_wash,'plate_number':plate,'status':status,
    'car_info':model,'price':100,'service_name':'Fixture wash',
    'created_at':'2026-12-30T09:00:00Z',
    'started_at': status=='washing'||status=='ready'||status=='delivered'?'2026-12-30T09:05:00Z':null,
    'ready_at': status=='ready'||status=='delivered'?'2026-12-30T09:30:00Z':null,
    'completed_at':status=='delivered'?'2026-12-30T09:40:00Z':null,
    'scheduled_time':status=='booked'?'2027-01-01T09:00:00Z':null,
    'is_appointment':status=='booked','payment_method':status=='delivered'?'cash':null,
    'customer_name':status=='delivered'?'Fixture returning customer':null,
    'customer_phone':status=='delivered'?'05321234567':null,
    'inquiry_unread':false,'review_unread':false,
  };

  final wash = <String,dynamic>{
    'id':_wash,'owner_id':_owner,'name':'Fixture owner wash',
    'city':'Fixture city','address':'Fixture address','phone':'05321234567',
    'subscription_status':'active','subscription_plan':'monthly',
    'is_open':true,'is_busy':false,'loyalty_target':5,
  };

  Map<String,dynamic> get user => {
    'id':_owner,'aud':'authenticated','role':'authenticated','email':'fixture@owner-audit.invalid',
    'created_at':'2026-12-30T00:00:00Z','updated_at':'2026-12-30T00:00:00Z',
    'app_metadata':{'provider':'email','providers':['email']},
    'user_metadata':{'full_name':'Fixture owner','role':'owner'},
  };

  String _segment(Object value) => base64Url.encode(utf8.encode(jsonEncode(value))).replaceAll('=','');
  Map<String,dynamic> _session() {
    final expires = DateTime.now().add(const Duration(days:1)).millisecondsSinceEpoch ~/ 1000;
    final token = '${_segment({'alg':'HS256','typ':'JWT'})}.${_segment({'sub':_owner,'aud':'authenticated','exp':expires,'role':'authenticated'})}.fixture';
    return {'access_token':token,'refresh_token':'fixture-refresh','token_type':'bearer',
      'expires_in':86400,'expires_at':expires,'user':user};
  }

  http.Response _response(http.Request request,Object? body, [int status=200]) => http.Response(
    jsonEncode(body),status,request:request,headers:{'content-type':'application/json'});

  List<Map<String,dynamic>> _filter(http.Request request) {
    final q=request.url.queryParameters;
    var rows=tickets.where((row)=>row['wash_id']==_wash).toList();
    final plate=q['plate_number'];
    if(plate?.startsWith('eq.')==true) rows=rows.where((r)=>r['plate_number']==plate!.substring(3)).toList();
    final requestId=q['client_request_id'];
    if(requestId?.startsWith('eq.')==true) rows=rows.where((r)=>r['client_request_id']==requestId!.substring(3)).toList();
    final status=q['status'];
    if(status?.startsWith('eq.')==true) rows=rows.where((r)=>r['status']==status!.substring(3)).toList();
    if(status?.startsWith('in.')==true) {
      rows=rows.where((r)=>const ['waiting','washing','ready'].contains(r['status'])).toList();
    }
    if(q.containsKey('or')) {
      rows=rows.where((r)=>r['status']!='delivered').toList();
    }
    final offset=int.tryParse(q['offset']??'0')??0;
    final limit=int.tryParse(q['limit']??'1000')??1000;
    return rows.skip(offset).take(limit).map((r)=>Map<String,dynamic>.from(r)).toList();
  }

  Future<http.Response> handle(http.Request request) async {
    if(request.url.host!=_host) throw StateError('Unexpected network host: ${request.url.host}');
    final path=request.url.path;
    requests.add('${request.method} $path?${request.url.query}');
    if(path=='/auth/v1/token' && request.method=='POST') return _response(request,_session());
    if(path=='/rest/v1/rpc/get_owner_wash_dashboard') return _response(request,[wash]);
    if(path=='/rest/v1/rpc/advance_ticket_status') {
      final data=Map<String,dynamic>.from(jsonDecode(request.body) as Map);
      final row=tickets.firstWhere((r)=>r['id']==data['p_ticket_id']);
      final old=Map<String,dynamic>.from(row);
      row['status']=data['p_new_status'];
      if(row['status']=='washing') row['started_at']=DateTime.now().toUtc().toIso8601String();
      writes.add({'kind':'transition',...data});
      for(final socket in sockets) { socket.changed(row,old); }
      return _response(request,null);
    }
    if(path=='/rest/v1/wash_services' && request.method=='GET') {
      return _response(request,[
        {'id':'fixture-service','wash_id':_wash,'name':'Fixture wash',
          'price':100,'price_sedan':100,'price_suv':150,'price_pickup':180,'discount_percent':0},
      ]);
    }
    if(path=='/rest/v1/expenses' && request.method=='GET') return _response(request,[]);
    if(path=='/rest/v1/vehicles' && request.method=='GET') {
      final exact=request.url.queryParameters['plate_number']=='eq.27 OLD 444';
      return _response(request,exact ? [
        {'wash_id':_wash,'plate_number':'27 OLD 444','car_brand':'Kia Rio','car_model':'Rio',
          'customer_name':'Fixture returning customer','customer_phone':'05321234567',
          'loyalty_points':2,'total_debt':0}
      ] : []);
    }
    if(path=='/rest/v1/wash_tickets') {
      if(request.method=='GET') return _response(request,_filter(request));
      if(request.method=='POST') {
        final data=Map<String,dynamic>.from(jsonDecode(request.body) as Map);
        writes.add({'kind':'insert',...data});
        final row={'id':'audit-new-ticket',...data,'track_token':'00000000-0000-4000-8000-000000000001'};
        tickets.add(row);
        for(final socket in sockets) { socket.changed(row,null); }
        return _response(request,null,201);
      }
    }
    unexpected.add('${request.method} $path');
    return _response(request,{'code':'AUDIT_UNKNOWN','message':'Unexpected fixture route $path'},404);
  }

  Future<SupabaseClient> open() async {
    final client=SupabaseClient(
      'https://$_host','fixture-public-key',
      authOptions:const AuthClientOptions(autoRefreshToken:false),
      httpClient:MockClient(handle),
      realtimeClientOptions:RealtimeClientOptions(
        transport:(url,headers) {
          if(Uri.parse(url).host!=_host) throw StateError('Unexpected Realtime host');
          final socket=_MemorySocket(); sockets.add(socket); return socket;
        },
        disconnectOnEmptyChannelsAfter:Duration.zero,
      ),
    );
    await client.auth.signInWithPassword(email:'fixture@owner-audit.invalid',password:'fixture-only');
    // The Supabase JSON worker is initialized asynchronously; allow it to
    // finish in the real async zone before mounting fake-clock widgets.
    await Future<void>.delayed(const Duration(milliseconds:150));
    return client;
  }
}

Future<SupabaseClient> _openOwner(WidgetTester tester,_Fixture fixture,ui.Locale locale,{double textScale=1}) async {
  SharedPreferencesAsyncPlatform.instance=InMemorySharedPreferencesAsync.empty();
  final client=(await tester.runAsync(fixture.open))!;
  expect(client.auth.currentUser?.id,_owner);
  await tester.pumpWidget(ui.MaterialApp(
    locale:locale,supportedLocales:AppLocalizations.supportedLocales,
    localizationsDelegates:const [AppLocalizations.delegate,...ui.GlobalMaterialLocalizations.delegates,fl.GlobalWidgetsLocalizations.delegate],
    theme:buildOtoWashTheme(locale.languageCode=='ar'?'Cairo':'Montserrat'),
    home:ui.Builder(builder:(context)=>ui.MediaQuery(data:ui.MediaQuery.of(context).copyWith(disableAnimations:true,textScaler:ui.TextScaler.linear(textScale)),child:OwnerDashboard(client:client,user:client.auth.currentUser!))),
  ));
  for(var frame=0;frame<20;frame++) {
    await tester.pump(const Duration(milliseconds:100));
    if(find.byType(ui.NavigationBar).evaluate().isNotEmpty) break;
    await tester.runAsync(() async { await Future<void>.delayed(const Duration(milliseconds:10)); });
  }
  await tester.pumpAndSettle();
  if(find.byType(ui.NavigationBar).evaluate().isEmpty) {
    ui.debugPrint('AUDIT fixture bootstrap: requests=${fixture.requests}; unexpected=${fixture.unexpected}; visible=${tester.widgetList<ui.Text>(find.byType(ui.Text)).map((t)=>t.data).toList()}');
  }
  return client;
}

Future<void> _closeOwner(WidgetTester tester,SupabaseClient client) async {
  await tester.pumpWidget(const ui.SizedBox());
  await tester.pump();
  await client.realtime.disconnect();
  await tester.pump();
}

void main() {
  for(final locale in [const ui.Locale('tr'),const ui.Locale('ar')]) {
    testWidgets('owner role interaction: ${locale.languageCode} list, search, transition, registration and contacts', (tester) async {
      tester.view.physicalSize=const Size(360,760);
      tester.view.devicePixelRatio=1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final fixture=_Fixture();
      final l10n=AppLocalizations(locale);
      final client=await _openOwner(tester,fixture,locale);
      var checkpoint='initial board';
      final originalError=ui.FlutterError.onError;
      ui.FlutterError.onError=(details){
        if(details.exceptionAsString().contains('RenderFlex overflowed')) {
          ui.debugPrint('AUDIT ${locale.languageCode} layout at $checkpoint: ${details.toString()}');
        }
        originalError?.call(details);
      };
      try {
        final board=find.byType(ActiveBoard);
        expect(board,findsOneWidget);
        final waiting=find.byKey(const ui.ValueKey('audit-wait'));
        expect(waiting,findsOneWidget);
        expect(find.byKey(const ui.ValueKey('audit-history')),findsNothing);
        final search=find.descendant(of:board,matching:find.byType(ui.TextField)).first;
        await tester.enterText(search,'27 OLD 444');
        await tester.pumpAndSettle();
        expect(find.text(l10n.text('no_matching_vehicles')),findsOneWidget);
        ui.debugPrint('AUDIT ${locale.languageCode}: historical delivered car not in active-only search (observed UX gap)');
        await tester.enterText(search,'27WAIT111');
        await tester.pumpAndSettle();
        expect(waiting,findsOneWidget);
        checkpoint='stage action';
        await tester.tap(find.descendant(of:waiting,matching:find.text(l10n.text('compact_start'))));
        await tester.pumpAndSettle();
        expect(fixture.writes.where((w)=>w['kind']=='transition').single['p_new_status'],'washing');
        expect(find.descendant(of:waiting,matching:find.text(l10n.text('compact_ready'))),findsOneWidget);
        await tester.enterText(search,'');
        await tester.pumpAndSettle();
        final addVehicle=find.byKey(const ui.ValueKey('active-add-vehicle'));
        // The success SnackBar currently overlaps this fixed button. Record
        // the real tap obstruction rather than merely tapping through it.
        expect(addVehicle.hitTestable(),findsNothing);
        ui.debugPrint('AUDIT ${locale.languageCode}: stage success SnackBar blocks immediate Add vehicle (observed UX gap)');
        await tester.pump(const Duration(seconds:5));
        await tester.pumpAndSettle();
        expect(addVehicle.hitTestable(),findsOneWidget);
        checkpoint='open add form';
        await tester.tap(addVehicle);
        await tester.pumpAndSettle();
        final plate=find.byKey(const ui.ValueKey('owner_walkin_plate'));
        final contact=find.byKey(const ui.ValueKey('owner_walkin_customer_name'));
        final phone=find.byKey(const ui.ValueKey('owner_walkin_customer_phone'));
        final price=find.byKey(const ui.ValueKey('owner_walkin_price'));
        expect(plate,findsOneWidget);
        final plateField=tester.widget<ui.TextField>(find.descendant(of:plate,matching:find.byType(ui.TextField)));
        // Gap measurement: current deployed field doesn't autofocus.
        expect(plateField.focusNode?.hasFocus,false);
        ui.debugPrint('AUDIT ${locale.languageCode}: plate is not focused when Add opens (observed extra tap)');
        await tester.ensureVisible(plate);
        checkpoint='unformatted returning plate';
        await tester.enterText(plate,'27OLD444');
        await tester.pump(const Duration(milliseconds:800));
        await tester.pumpAndSettle();
        expect(tester.widget<ui.TextFormField>(contact).controller!.text,isEmpty);
        ui.debugPrint('AUDIT ${locale.languageCode}: plate separator change misses historical contact (observed exact-match gap)');
        checkpoint='exact returning plate';
        await tester.enterText(plate,'27 OLD 444');
        await tester.pump(const Duration(milliseconds:800));
        await tester.pumpAndSettle();
        expect(tester.widget<ui.TextFormField>(contact).controller!.text,'Fixture returning customer');
        expect(tester.widget<ui.TextFormField>(phone).controller!.text,'05321234567');
        checkpoint='service selection';
        final service=find.byType(ui.DropdownButtonFormField<String>).last;
        await tester.ensureVisible(service);
        await tester.tap(service);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Fixture wash').last);
        await tester.pumpAndSettle();
        expect(tester.widget<ui.TextFormField>(price).controller!.text,'100.00');
        checkpoint='add and sync';
        final addOnly=find.text(l10n.text('add_only'));
        await tester.ensureVisible(addOnly);
        await tester.tap(addOnly);
        await tester.pumpAndSettle();
        expect(fixture.writes.where((w)=>w['kind']=='insert'),hasLength(1));
        final inserted=fixture.writes.singleWhere((w)=>w['kind']=='insert');
        expect(inserted['customer_name'],'Fixture returning customer');
        expect(inserted['customer_phone'],'05321234567');
        expect(inserted['price'],100);
        expect(inserted['car_size'],'sedan');
        expect(find.byKey(const ui.ValueKey('audit-new-ticket')),findsOneWidget);
        expect(fixture.unexpected,isEmpty);
        ui.debugPrint('AUDIT ${locale.languageCode}: exact plate fills name/phone, picks sedan price 100, queues exactly one insertion and renders new card (workflow passed)');
        expect(tester.takeException(),isNull);
      } finally {
        ui.FlutterError.onError=originalError;
        await _closeOwner(tester,client);
      }
    });

    testWidgets('owner navigation readable at 320px ${locale.languageCode}', (tester) async {
      tester.view.physicalSize=const Size(320,700);
      tester.view.devicePixelRatio=1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final allClipped=<String>[];
      for(final scale in [1.0,1.3]) {
      final fixture=_Fixture();
      final client=await _openOwner(tester,fixture,locale,textScale:scale);
      try {
        final l10n=AppLocalizations(locale);
        final nav=find.byType(ui.NavigationBar);
        expect(nav,findsOneWidget);
        final clipped=<String>[];
        for(final key in ['active_vehicles','appointments','cash_reports','settings']) {
          final label=l10n.text(key);
          final finder=find.descendant(of:nav,matching:find.text(label));
          expect(finder,findsOneWidget);
          final paragraph=tester.renderObject<RenderParagraph>(finder);
          final boxes=paragraph.getBoxesForSelection(ui.TextSelection(baseOffset:0,extentOffset:label.length));
          final bounds=tester.getRect(nav);
          final targetBounds=tester.getRect(finder);
          final outside=boxes.any((box){
            final top=paragraph.localToGlobal(ui.Offset(box.left,box.top));
            final bottom=paragraph.localToGlobal(ui.Offset(box.right,box.bottom));
            return box.left < -1 || box.right > paragraph.size.width+1 || box.bottom > paragraph.size.height+1 || top.dx<targetBounds.left-1 || bottom.dx>targetBounds.right+1 || top.dy<bounds.top-1 || bottom.dy>bounds.bottom+1;
          });
          if(paragraph.didExceedMaxLines||outside) clipped.add(label);
          ui.debugPrint('AUDIT ${locale.languageCode} navigation scale=$scale "$label": width=${tester.getRect(finder).width}, clipped=${paragraph.didExceedMaxLines||outside}');
        }
        allClipped.addAll(clipped.map((label)=>'$scale: $label'));
        expect(tester.takeException(),isNull);
      } finally {
        await _closeOwner(tester,client);
      }
      }
      expect(allClipped,isEmpty,reason:'Owner navigation labels clipped at 320px');
    });
  }
}
