import 'dart:convert';
import 'dart:ui' show Size;

import 'package:beniyika/app_localizations.dart';
import 'package:beniyika/customer_dashboard.dart';
import 'package:beniyika/dashboard_common.dart';
import 'package:beniyika/oto_theme.dart';
import 'package:flutter/foundation.dart' show FlutterError, debugPrint;
import 'package:flutter_localizations/flutter_localizations.dart' as fl;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart' as ui;
import 'package:supabase_flutter/supabase_flutter.dart';

double contrast(ui.Color first, ui.Color second) {
  final a = first.computeLuminance();
  final b = second.computeLuminance();
  return ((a > b ? a : b) + .05) / ((a < b ? a : b) + .05);
}

void main() {
  test(
    'draws-style dark surfaces preserve accessible action and status contrast',
    () {
      final theme = buildOtoWashTheme('Montserrat');
      expect(theme.brightness, ui.Brightness.dark);
      expect(theme.scaffoldBackgroundColor, dashboardSand);
      expect(theme.cardTheme.color, dashboardPanel);
      expect(
        theme.filledButtonTheme.style?.backgroundColor?.resolve({}),
        dashboardGold,
      );
      expect(
        theme.filledButtonTheme.style?.minimumSize?.resolve({}),
        const Size(48, 48),
      );
      for (final color in [
        dashboardText,
        dashboardMuted,
        dashboardBlue,
        dashboardGold,
        dashboardDanger,
        dashboardSuccess,
        for (final stage in ['waiting', 'washing', 'ready'])
          ticketStatusForeground(stage),
      ]) {
        expect(
          contrast(color, dashboardPanel),
          greaterThanOrEqualTo(4.5),
          reason: '$color must be readable on a dark panel',
        );
      }
      expect(contrast(dashboardNavy, dashboardGold), greaterThanOrEqualTo(4.5));
    },
  );

  testWidgets(
    'wash cards give booking primary prominence and group secondary actions at phone width',
    (tester) async {
      final handler = FlutterError.onError;
      FlutterError.onError = (details) {
        debugPrint(details.toString());
        handler?.call(details);
      };
      addTearDown(() => FlutterError.onError = handler);
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final client = (await tester.runAsync(() async {
        final result = SupabaseClient(
          'https://example.test',
          'test-key',
          httpClient: MockClient((request) async {
            final rows = request.url.path.endsWith('/get_marketplace_washes')
                ? [
                    {
                      'id': '22222222-2222-4222-8222-222222222222',
                      'name': 'OtoWash Test',
                      'city': 'Gaziantep',
                      'address': 'Demo street',
                      'is_open': true,
                      'is_busy': true,
                      'rating': 4.8,
                      'rating_count': 19,
                    },
                  ]
                : [];
            return http.Response(
              jsonEncode(rows),
              200,
              request: request,
              headers: {'content-type': 'application/json'},
            );
          }),
        );
        await Future<void>.delayed(const Duration(milliseconds: 100));
        return result;
      }))!;
      addTearDown(() async {
        await tester.runAsync(client.dispose);
      });
      const locales = [ui.Locale('ar'), ui.Locale('tr'), ui.Locale('de')];
      for (final locale in locales) {
        final user = User(
          id: '11111111-1111-4111-8111-111111111111',
          appMetadata: const {},
          userMetadata: const {},
          aud: 'authenticated',
          createdAt: '2026-12-31T00:00:00Z',
        );
        await tester.pumpWidget(
          ui.MaterialApp(
            key: ui.ValueKey(locale),
            theme: buildOtoWashTheme(
              locale.languageCode == 'ar' ? 'Cairo' : 'Montserrat',
            ),
            locale: locale,
            localizationsDelegates: const [
              AppLocalizations.delegate,
              ...ui.GlobalMaterialLocalizations.delegates,
              fl.GlobalWidgetsLocalizations.delegate,
            ],
            supportedLocales: AppLocalizations.supportedLocales,
            home: CustomerDashboard(client: client, user: user),
          ),
        );
        await tester.pumpAndSettle();
        final l10n = AppLocalizations(locale);
        final call = find.widgetWithText(ui.OutlinedButton, l10n.text('call'));
        final directions = find.widgetWithText(
          ui.OutlinedButton,
          l10n.text('directions'),
        );
        final book = find.widgetWithText(ui.FilledButton, l10n.text('book'));
        expect(book, findsOneWidget);
        expect(call, findsOneWidget);
        expect(directions, findsOneWidget);
        await tester.ensureVisible(book);
        await tester.pumpAndSettle();
        final bookRect = tester.getRect(book);
        final callRect = tester.getRect(call);
        final directionsRect = tester.getRect(directions);
        expect(bookRect.width, greaterThan(callRect.width));
        expect(bookRect.width, greaterThan(directionsRect.width));
        expect(bookRect.height, greaterThanOrEqualTo(48));
        expect(callRect.height, greaterThanOrEqualTo(48));
        expect(directionsRect.height, greaterThanOrEqualTo(48));
        expect(bookRect.top, greaterThanOrEqualTo(callRect.bottom));
        expect(bookRect.top, greaterThanOrEqualTo(directionsRect.bottom));
        expect(tester.takeException(), isNull, reason: 'overflow in $locale');
        await tester.pumpWidget(const ui.SizedBox.shrink());
        await tester.pump(const Duration(seconds: 16));
      }
    },
  );
}
