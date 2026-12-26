import 'dart:ui' show Size;

import 'package:beniyika/app_language.dart';
import 'package:beniyika/app_localizations.dart';
import 'package:beniyika/main.dart';
import 'package:flutter/widgets.dart'
    show Directionality, Locale, TextDirection;
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  test('past appointment message is translated for every supported locale', () {
    final englishMessage = const AppLocalizations(
      Locale('en'),
    ).text('appointment_time_past');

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
