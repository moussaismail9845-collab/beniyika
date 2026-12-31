import 'dart:convert';
import 'dart:ui' show Size;
import 'package:beniyika/app_localizations.dart';
import 'package:beniyika/owner_dashboard.dart';
import 'package:beniyika/oto_theme.dart';
import 'package:flutter_localizations/flutter_localizations.dart' as fl;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart' as ui;
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  test('service amounts preserve zero and localized decimals, reject invalid amounts', () {
    expect(parseServiceAmount('0'), 0);
    expect(parseServiceAmount('٠'), 0);
    expect(parseServiceAmount('١٢٫٥'), 12.5);
    expect(parseServiceAmount('12,50'), 12.5);
    for (final value in ['', ' ', '-1', 'NaN', 'Infinity', 'junk']) {
      expect(parseServiceAmount(value), isNull);
    }
  });
  testWidgets('service heading opens add dialog; class-only edit preserves legacy fallback and zero', (tester) async {
    tester.view.physicalSize = const Size(360, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final writes = <Map<String, dynamic>>[];
    final client = (await tester.runAsync(() async {
      final result = SupabaseClient('https://example.test', 'test-key', httpClient: MockClient((request) async {
        if (request.method == 'PATCH' || request.method == 'POST') {
          writes.add(jsonDecode(request.body) as Map<String, dynamic>);
          return http.Response('[]', 200, request: request, headers: {'content-type': 'application/json'});
        }
        return http.Response(jsonEncode([{
          'id':'11111111-1111-4111-8111-111111111111', 'name':'Legacy', 'price':125,
          'price_sedan':null, 'price_suv':0, 'price_pickup':null, 'pickup_delivery_fee':12, 'discount_percent':5,
        }]), 200, request: request, headers: {'content-type': 'application/json'});
      }));
      await Future<void>.delayed(const Duration(milliseconds: 100));
      return result;
    }))!;
    const locale = ui.Locale('ar');
    const l10n = AppLocalizations(locale);
    await tester.pumpWidget(ui.MaterialApp(
      locale: locale, theme: buildOtoWashTheme('Cairo'),
      localizationsDelegates: const [AppLocalizations.delegate, ...ui.GlobalMaterialLocalizations.delegates, fl.GlobalWidgetsLocalizations.delegate],
      supportedLocales: AppLocalizations.supportedLocales,
      home: ui.Scaffold(body: ui.SingleChildScrollView(child: ServicePackageEditor(client: client, washId:'22222222-2222-4222-8222-222222222222'))),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.text('services_package_prices')));
    await tester.pumpAndSettle();
    expect(find.text(l10n.text('add_wash_service')), findsOneWidget);
    expect(find.text(l10n.text('base_price')), findsNothing);
    await tester.tap(find.text(l10n.text('cancel')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.text('existing_services')));
    await tester.pumpAndSettle();
    expect(find.text('Legacy'), findsOneWidget);
    await tester.tap(find.byWidgetPredicate((w) => w is ui.IconButton && w.icon is ui.Icon && (w.icon as ui.Icon).icon == ui.Icons.edit_outlined));
    await tester.pumpAndSettle();
    Finder field(String key) => find.byWidgetPredicate((w) => w is ui.TextField && w.decoration?.labelText == l10n.text(key));
    String value(String key) => tester.widget<ui.TextField>(field(key)).controller!.text;
    expect(value('sedan'), '125');
    expect(value('suv'), '0');
    expect(value('pickup'), '125');
    await tester.enterText(field('sedan'), '');
    await tester.tap(find.text(l10n.text('save')));
    await tester.pumpAndSettle();
    expect(find.text(l10n.text('service_price_invalid')), findsWidgets);
    expect(writes, isEmpty);
    await tester.enterText(field('sedan'), '٠');
    await tester.tap(find.text(l10n.text('save')));
    await tester.pumpAndSettle();
    expect(writes, hasLength(1));
    expect(writes.single['price'], 0);
    expect(writes.single['price_sedan'], 0);
    expect(writes.single['price_suv'], 0);
    expect(writes.single['price_pickup'], 125);
    expect(writes.single['pickup_delivery_fee'], 12);
    expect(writes.single['discount_percent'], 5);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const ui.SizedBox.shrink());
  });
}
