import 'dart:ui' show Size;
import 'package:beniyika/admin_dashboard.dart';
import 'package:beniyika/app_language.dart';
import 'package:beniyika/app_localizations.dart';
import 'package:beniyika/dashboard_common.dart';
import 'package:beniyika/oto_theme.dart';
import 'package:beniyika/pwa_install.dart';
import 'package:flutter_localizations/flutter_localizations.dart' as fl;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' as ui;
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  testWidgets('admin title and all header actions fit 320/360 RTL and LTR', (tester) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final client = (await tester.runAsync(() async {
      final result = SupabaseClient('https://example.test', 'test-key');
      await Future<void>.delayed(const Duration(milliseconds: 100));
      return result;
    }))!;
    var refreshed = 0;
    for (final width in [320.0, 360.0, 800.0]) {
      for (final locale in [const ui.Locale('ar'), const ui.Locale('en')]) {
        tester.view.physicalSize = Size(width, 800);
        await tester.pumpWidget(ui.MaterialApp(
          key: ui.ValueKey('${width}-${locale.languageCode}'),
          locale: locale,
          theme: buildOtoWashTheme(locale.languageCode == 'ar' ? 'Cairo' : 'Montserrat'),
          localizationsDelegates: const [AppLocalizations.delegate, ...ui.GlobalMaterialLocalizations.delegates, fl.GlobalWidgetsLocalizations.delegate],
          supportedLocales: AppLocalizations.supportedLocales,
          home: ui.Builder(builder: (context) => ui.Scaffold(
            appBar: buildAdminAppBar(context, client: client, onRefresh: () async { refreshed++; }),
          )),
        ));
        await tester.pumpAndSettle();
        final l10n = AppLocalizations(locale);
        final title = find.text(l10n.text('admin_dashboard'));
        expect(title, findsOneWidget);
        final rect = tester.getRect(title);
        expect(rect.left, greaterThanOrEqualTo(0));
        expect(rect.right, lessThanOrEqualTo(width + .1));
        final more = find.byKey(const ui.ValueKey('admin-more-actions'));
        final refresh = find.byWidgetPredicate((w) => w is ui.IconButton && w.tooltip == l10n.text('refresh'));
        if (width < 600) {
          expect(more, findsOneWidget);
          expect(refresh, findsNothing);
          await tester.tap(more);
          await tester.pumpAndSettle();
        } else {
          expect(more, findsNothing);
        }
        expect(refresh, findsOneWidget);
        expect(find.byType(PwaInstallAction), findsOneWidget);
        expect(find.byType(LanguageSwitcher), findsOneWidget);
        expect(find.byType(ChangePasswordAction), findsOneWidget);
        expect(find.byWidgetPredicate((w) => w is ui.IconButton && w.tooltip == l10n.text('sign_out')), findsOneWidget);
        final prior = refreshed;
        await tester.tap(refresh);
        await tester.pumpAndSettle();
        expect(refreshed, prior + 1);
        if (width < 600) expect(refresh, findsNothing);
        expect(tester.takeException(), isNull);
      }
    }
    await tester.pumpWidget(const ui.SizedBox.shrink());
  });
}
