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
  testWidgets('cash overview and close-day action stay visible, cancel never writes', (tester) async {
    tester.view.physicalSize = const Size(320, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    var writes = 0;
    final client = (await tester.runAsync(() async {
      final c = SupabaseClient('https://example.test', 'test-key', httpClient: MockClient((request) async {
        if (request.method != 'GET' && request.method != 'HEAD') writes++;
        return http.Response('[]', 200, request: request, headers: {'content-type': 'application/json'});
      }));
      await Future<void>.delayed(const Duration(milliseconds: 100));
      return c;
    }))!;
    const locale = ui.Locale('ar');
    const l10n = AppLocalizations(locale);
    ui.Widget app(bool owner) => ui.MaterialApp(
      key: ui.ValueKey(owner),
      locale: locale, theme: buildOtoWashTheme('Cairo'),
      localizationsDelegates: const [AppLocalizations.delegate, ...ui.GlobalMaterialLocalizations.delegates, fl.GlobalWidgetsLocalizations.delegate],
      supportedLocales: AppLocalizations.supportedLocales,
      home: ui.Scaffold(body: CashReportsTab(client: client, wash: const {'id':'test'}, canManageCash: owner, visible: true)),
    );
    await tester.pumpWidget(app(true));
    await tester.pumpAndSettle();
    final close = find.text(l10n.text('close_day'));
    expect(close.hitTestable(), findsOneWidget);
    await tester.tap(find.byKey(const ui.ValueKey('cash-tab-2')));
    await tester.pumpAndSettle();
    expect(close.hitTestable(), findsOneWidget);
    // PostgREST may decode results outside the widget test's fake clock.
    await tester.runAsync(() async {
      await tester.tap(close);
      await Future<void>.delayed(const Duration(milliseconds: 500));
    });
    // The close action intentionally animates a busy indicator until the
    // confirmation dialog is dismissed, so do not wait for all animations.
    for (var frame = 0; frame < 30; frame++) {
      await tester.pump(const Duration(milliseconds: 100));
      if (find.byType(ui.AlertDialog).evaluate().isNotEmpty) break;
    }
    await tester.pump(const Duration(milliseconds: 300));
    final dialog = find.byType(ui.AlertDialog);
    expect(dialog, findsOneWidget);
    expect((tester.widget<ui.AlertDialog>(dialog).title as ui.Text).data, l10n.text('daily_closing'));
    await tester.tap(find.descendant(of: dialog, matching: find.text(l10n.text('cancel'))));
    await tester.pumpAndSettle();
    expect(writes, 0);
    await tester.pumpWidget(app(false));
    await tester.pumpAndSettle();
    expect(close, findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const ui.SizedBox.shrink());
  });
}
