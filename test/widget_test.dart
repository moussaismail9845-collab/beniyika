import 'dart:ui' show Size;

import 'package:beniyika/app_language.dart';
import 'package:beniyika/app_localizations.dart';
import 'package:beniyika/dashboard_common.dart';
import 'package:beniyika/main.dart';
import 'package:beniyika/owner_dashboard.dart' show CashReportSummary;
import 'package:flutter/services.dart' show TextEditingValue, TextSelection;
import 'package:flutter/widgets.dart'
    show Directionality, Locale, TextDirection;
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  test('plate input is uppercased and whitespace is removed', () {
    expect(normalizePlate(' 34 ab 123 '), '34AB123');
    final formatted = const PlateNumberTextInputFormatter().formatEditUpdate(
      TextEditingValue.empty,
      const TextEditingValue(
        text: 'ab 12',
        selection: TextSelection.collapsed(offset: 5),
      ),
    );
    expect(formatted.text, 'AB12');
    expect(formatted.selection, const TextSelection.collapsed(offset: 4));
  });

  test(
    'ticket statuses, payment methods, and owner permissions are localized',
    () {
      const keys = [
        'booked',
        'waiting',
        'washing',
        'ready',
        'delivered',
        'cancelled',
        'active',
        'trial',
        'expired',
        'pending',
        'in_progress',
        'resolved',
        'cash',
        'card',
        'debt',
        'can_discount',
        'can_view_cash',
        'not_rated_yet',
      ];
      const english = AppLocalizations(Locale('en'));

      for (final locale in AppLocalizations.supportedLocales) {
        final localizations = AppLocalizations(locale);
        for (final key in keys) {
          final label = localizations.text(key);
          expect(label, isNotEmpty, reason: '$key is missing for $locale');
          if (locale.languageCode != 'en') {
            expect(
              label,
              isNot(english.text(key)),
              reason: '$key is not translated for $locale',
            );
          }
        }
        expect(localizations.text('points'), isNotEmpty);
      }
    },
  );

  test(
    'cash report summary includes debt and uses an exclusive date range',
    () {
      final summary = CashReportSummary.fromRows(
        start: DateTime(2026, 6, 12),
        end: DateTime(2026, 6, 13),
        tickets: [
          {
            'completed_at': DateTime(2026, 6, 12).toIso8601String(),
            'price': 60,
            'payment_method': 'cash',
          },
          {
            'completed_at': DateTime(2026, 6, 12, 12).toIso8601String(),
            'price': 20,
            'payment_method': 'card',
          },
          {
            'completed_at': DateTime(2026, 6, 12, 18).toIso8601String(),
            'price': 70,
            'payment_method': 'debt',
          },
          {
            'completed_at': DateTime(2026, 6, 13).toIso8601String(),
            'price': 900,
            'payment_method': 'cash',
          },
        ],
        expenses: [
          {
            'created_at': DateTime(2026, 6, 12, 23).toIso8601String(),
            'amount': 100,
          },
          {
            'created_at': DateTime(2026, 6, 13).toIso8601String(),
            'amount': 900,
          },
        ],
      );

      expect(summary.sales, 150);
      expect(summary.cash, 60);
      expect(summary.card, 20);
      expect(summary.collected, 80);
      expect(summary.unpaidDebt, 70);
      expect(summary.expenses, 100);
      expect(summary.net, -20);
      expect(summary.carsCount, 3);
    },
  );

  test('cash report labels are translated for all supported locales', () {
    const keys = [
      'today',
      'this_month',
      'cars_count',
      'total_sales',
      'collected',
      'unpaid_debt',
      'total_expenses',
      'net',
    ];
    const english = AppLocalizations(Locale('en'));

    for (final locale in AppLocalizations.supportedLocales) {
      final localizations = AppLocalizations(locale);
      for (final key in keys) {
        final label = localizations.text(key);
        expect(label, isNotEmpty, reason: '$key is missing for $locale');
        if (locale.languageCode != 'en') {
          expect(
            label,
            isNot(english.text(key)),
            reason: '$key is not translated for $locale',
          );
        }
      }
    }
  });

  test('past appointment message is translated for every supported locale', () {
    final englishMessage = const AppLocalizations(Locale('en'))
        .text('appointment_time_past');

    for (final locale in AppLocalizations.supportedLocales) {
      final message = AppLocalizations(locale).text('appointment_time_past');
      expect(message, isNotEmpty);
      if (locale.languageCode != 'en') {
        expect(message, isNot(englishMessage));
      }
    }
  });

  test('daily closing duplicate message is translated for every locale', () {
    final englishMessage = const AppLocalizations(Locale('en'))
        .text('daily_closing_exists');

    for (final locale in AppLocalizations.supportedLocales) {
      final message = AppLocalizations(locale).text('daily_closing_exists');
      expect(message, isNotEmpty);
      if (locale.languageCode != 'en') {
        expect(message, isNot(englishMessage));
      }
    }
  });

  testWidgets('shows the detected-language sign-in form', (
    WidgetTester tester,
  ) async {
    final client = SupabaseClient(
      'https://example.supabase.co',
      'test-key',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );
    await tester.pumpWidget(MyApp(client: client));
    await tester.pumpAndSettle();

    expect(find.text('Beni Yıka'), findsOneWidget);
    expect(find.text('Welcome back'), findsOneWidget);
    expect(find.text('Email address'), findsOneWidget);
    expect(find.text('Sign in'), findsOneWidget);
    expect(find.byTooltip('Language'), findsOneWidget);
    expect(find.text('How it works'), findsOneWidget);
  });

  testWidgets('renders the wide sign-in layout without overflow', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final client = SupabaseClient(
      'https://example.supabase.co',
      'test-key',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );

    await tester.pumpWidget(MyApp(client: client));
    await tester.pumpAndSettle();
    expect(find.text('Beni Yıka'), findsOneWidget);
  });

  testWidgets('Arabic locale uses right-to-left layout', (
    WidgetTester tester,
  ) async {
    selectedAppLocale.value = const Locale('ar');
    addTearDown(() => selectedAppLocale.value = null);
    final client = SupabaseClient(
      'https://example.supabase.co',
      'test-key',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );

    await tester.pumpWidget(MyApp(client: client));
    await tester.pumpAndSettle();

    final signIn = find.text('تسجيل الدخول');
    expect(signIn, findsOneWidget);
    expect(Directionality.of(tester.element(signIn)), TextDirection.rtl);
  });
}
