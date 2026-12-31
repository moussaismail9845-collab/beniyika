import 'dart:ui' show Size;
import 'package:beniyika/app_language.dart';
import 'package:beniyika/app_localizations.dart';
import 'package:beniyika/dashboard_common.dart';
import 'package:beniyika/oto_theme.dart';
import 'package:flutter_localizations/flutter_localizations.dart' as fl;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' as ui;
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  test('settings and staff permission labels are translated in all locales', () {
    for (final locale in AppLocalizations.supportedLocales) {
      final l10n = AppLocalizations(locale);
      for (final key in ['settings', 'account_settings', 'business_settings',
          'staff_permission_can_delete', 'staff_permission_can_discount', 'staff_permission_can_view_cash']) {
        expect(l10n.text(key), isNot(key));
        if (locale.languageCode == 'ar') {
          expect(l10n.text(key), matches(RegExp(r'[\u0600-\u06ff]')));
        }
      }
    }
  });
  testWidgets('account settings separates business controls and account actions', (tester) async {
    tester.view.physicalSize = const Size(320, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(() => selectedAppLocale.value = null);
    final client = (await tester.runAsync(() async {
      final c = SupabaseClient('https://example.test', 'test-key');
      await Future<void>.delayed(const Duration(milliseconds: 100));
      return c;
    }))!;
    var business = 0;
    var logout = 0;
    const locale = ui.Locale('ar');
    const l10n = AppLocalizations(locale);
    await tester.pumpWidget(ui.MaterialApp(
      locale: locale, theme: buildOtoWashTheme('Cairo'),
      localizationsDelegates: const [AppLocalizations.delegate, ...ui.GlobalMaterialLocalizations.delegates, fl.GlobalWidgetsLocalizations.delegate],
      supportedLocales: AppLocalizations.supportedLocales,
      home: ui.Scaffold(body: AccountSettingsPanel(client: client, onBusinessSettings: () => business++,
        onSignOut: () async { logout++; })),
    ));
    await tester.pumpAndSettle();
    expect(find.text(l10n.text('business_settings')), findsOneWidget);
    expect(find.text(l10n.text('account_settings')), findsOneWidget);
    await tester.tap(find.byWidgetPredicate((w) => w is ui.ListTile && w.leading is ui.Icon && (w.leading as ui.Icon).icon == ui.Icons.local_car_wash_outlined));
    expect(business, 1);
    await tester.tap(find.text(l10n.text('language')));
    await tester.pumpAndSettle();
    final english = AppLocalizations.languageNames['en']!;
    await tester.tap(find.text(english));
    await tester.pumpAndSettle();
    expect(selectedAppLocale.value?.languageCode, 'en');
    expect(find.text(l10n.text('change_password')), findsOneWidget);
    await tester.tap(find.text(l10n.text('sign_out')));
    await tester.pumpAndSettle();
    expect(logout, 1);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const ui.SizedBox.shrink());
  });
}
