import 'dart:async';

import 'package:beniyika/app_localizations.dart';
import 'package:beniyika/pwa_install.dart';
import 'package:flutter_localizations/flutter_localizations.dart' as fl;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  Future<void> mount(
    WidgetTester tester,
    PwaInstallAction action, {
    Locale locale = const Locale('en'),
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        locale: locale,
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          ...GlobalMaterialLocalizations.delegates,
          fl.GlobalWidgetsLocalizations.delegate,
        ],
        home: Scaffold(body: Center(child: action)),
      ),
    );
    await tester.pumpAndSettle();
  }

  test('PWA installation labels are translated in every supported locale', () {
    for (final locale in AppLocalizations.supportedLocales) {
      final l10n = AppLocalizations(locale);
      expect(l10n.text('app_title'), startsWith('OtoWashio – '));
      expect(l10n.text('pwa_install'), contains('OtoWashio'));
      expect(l10n.text('signup_subtitle'), contains('OtoWashio'));
      for (final key in [
        'pwa_install',
        'pwa_install_action',
        'pwa_manual_install',
        'pwa_close',
      ]) {
        expect(l10n.text(key), isNot(key));
        if (locale.languageCode != 'en') {
          expect(
            l10n.text(key),
            isNot(const AppLocalizations(Locale('en')).text(key)),
          );
        }
      }
    }
  });

  testWidgets(
    'labeled first-screen action is visible in Arabic and taps once',
    (tester) async {
      var requests = 0;
      await mount(
        tester,
        PwaInstallAction(
          enabled: true,
          showLabel: true,
          requestInstall: () async {
            requests++;
            return 'installed';
          },
        ),
        locale: const Locale('ar'),
      );
      expect(find.text('ثبت التطبيق'), findsOneWidget);
      expect(find.byIcon(Icons.install_mobile), findsOneWidget);
      await tester.tap(find.text('ثبت التطبيق'));
      await tester.pumpAndSettle();
      expect(requests, 1);
      expect(find.text('ثبت التطبيق'), findsNothing);
    },
  );

  testWidgets('labeled action is entirely hidden on native and standalone', (
    tester,
  ) async {
    await mount(tester, const PwaInstallAction(showLabel: true));
    expect(find.text('Install app'), findsNothing);
    expect(find.byIcon(Icons.install_mobile), findsNothing);
    await mount(
      tester,
      PwaInstallAction(
        key: const ValueKey('installed-labeled'),
        enabled: true,
        showLabel: true,
        isInstalled: () => true,
      ),
    );
    expect(find.text('Install app'), findsNothing);
    expect(find.byIcon(Icons.install_mobile), findsNothing);
  });

  testWidgets('native or already installed app hides the action', (
    tester,
  ) async {
    await mount(tester, const PwaInstallAction());
    expect(find.byIcon(Icons.install_mobile), findsNothing);
    await mount(
      tester,
      PwaInstallAction(
        key: const ValueKey('installed'),
        enabled: true,
        isInstalled: () => true,
      ),
    );
    expect(find.byIcon(Icons.install_mobile), findsNothing);
  });

  testWidgets('manual installation fallback is localized', (tester) async {
    const locale = Locale('ar');
    final l10n = AppLocalizations(locale);
    await mount(
      tester,
      PwaInstallAction(
        enabled: true,
        requestInstall: () async => 'unavailable',
      ),
      locale: locale,
    );
    expect(
      tester.widget<IconButton>(find.byType(IconButton)).tooltip,
      l10n.text('pwa_install'),
    );
    await tester.tap(find.byType(IconButton));
    await tester.pumpAndSettle();
    expect(find.text(l10n.text('pwa_manual_install')), findsOneWidget);
    await tester.tap(find.text(l10n.text('pwa_close')));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('pending installation is guarded and acceptance hides action', (
    tester,
  ) async {
    var requests = 0;
    final result = Completer<String>();
    await mount(
      tester,
      PwaInstallAction(
        enabled: true,
        requestInstall: () {
          requests++;
          return result.future;
        },
      ),
    );
    final action = find.byType(IconButton);
    await tester.tap(action);
    await tester.pump();
    expect(tester.widget<IconButton>(action).onPressed, isNull);
    expect(requests, 1);
    result.complete('installed');
    await tester.pumpAndSettle();
    expect(action, findsNothing);
  });

  testWidgets('dismissed prompt does not display a second dialog', (
    tester,
  ) async {
    await mount(
      tester,
      PwaInstallAction(enabled: true, requestInstall: () async => 'dismissed'),
    );
    await tester.tap(find.byType(IconButton));
    await tester.pumpAndSettle();
    expect(find.byType(IconButton), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('external installation hides action and listener is disposed', (
    tester,
  ) async {
    bool installed = false;
    bool disposed = false;
    late void Function() notify;
    await mount(
      tester,
      PwaInstallAction(
        enabled: true,
        isInstalled: () => installed,
        watchInstalled: (callback) {
          notify = callback;
          return () => disposed = true;
        },
      ),
    );
    expect(find.byType(IconButton), findsOneWidget);
    installed = true;
    notify();
    await tester.pump();
    expect(find.byType(IconButton), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(disposed, isTrue);
  });
}
