import 'package:beniyika/admin_wash_actions.dart';
import 'package:beniyika/app_localizations.dart';
import 'package:flutter_localizations/flutter_localizations.dart' as fl;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  Future<void> mount(
    WidgetTester tester, {
    required Future<void> Function(AdminWashAction) action,
    bool active = true,
    bool busy = false,
    Locale locale = const Locale('en'),
  }) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        locale: locale,
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          ...GlobalMaterialLocalizations.delegates,
          fl.GlobalWidgetsLocalizations.delegate,
        ],
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(16),
            child: AdminWashActions(
              washName: 'Test wash Gaziantep',
              active: active,
              busy: busy,
              onAction: action,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  test(
    'management labels exist in every locale; safe response/error mapping',
    () {
      const locales = AppLocalizations.supportedLocales;
      const keys = [
        'wash_action_cancel',
        'wash_archive_action',
        'wash_restore_action',
        'wash_delete_action',
        'wash_archive_confirm',
        'wash_restore_confirm',
        'wash_delete_confirm',
        'wash_archived',
        'wash_restored',
        'wash_deleted',
        'wash_related_records',
        'wash_changed',
        'wash_action_forbidden',
        'wash_action_failed',
      ];
      for (final locale in locales) {
        final l10n = AppLocalizations(locale);
        for (final key in keys) {
          expect(l10n.text(key), isNot(key));
          if (locale.languageCode != 'en') {
            expect(
              l10n.text(key),
              isNot(const AppLocalizations(Locale('en')).text(key)),
            );
          }
        }
        expect(l10n.text('wash_delete_confirm'), contains('{name}'));
      }
      expect(adminWashResultKey('related_records'), 'wash_related_records');
      expect(adminWashResultKey('not_found'), 'wash_changed');
      expect(adminWashResultKey('deleted'), 'wash_deleted');
      expect(adminWashResultKey('unexpected'), 'wash_action_failed');
      expect(adminWashErrorKey('42501'), 'wash_action_forbidden');
      expect(adminWashErrorKey('500'), 'wash_action_failed');
    },
  );

  testWidgets(
    'delete requires explicit confirmation naming the wash; cancel is safe',
    (tester) async {
      final calls = <AdminWashAction>[];
      await mount(tester, action: (a) async => calls.add(a));
      await tester.tap(find.text('Delete wash'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Test wash Gaziantep'), findsOneWidget);
      expect(find.textContaining('cannot be undone'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(calls, isEmpty);
      await tester.tap(find.text('Delete wash'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Delete wash'));
      await tester.pumpAndSettle();
      expect(calls, [AdminWashAction.delete]);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('archive and restore are distinct, named, confirmed actions', (
    tester,
  ) async {
    final calls = <AdminWashAction>[];
    await mount(tester, action: (a) async => calls.add(a));
    await tester.tap(find.text('Archive wash'));
    await tester.pumpAndSettle();
    expect(find.textContaining('preserving its records'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Archive wash'));
    await tester.pumpAndSettle();
    expect(calls, [AdminWashAction.archive]);
    await mount(tester, active: false, action: (a) async => calls.add(a));
    await tester.tap(find.text('Restore wash'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Restore wash'));
    await tester.pumpAndSettle();
    expect(calls, [AdminWashAction.archive, AdminWashAction.restore]);
  });

  testWidgets('busy action is disabled and Arabic narrow-screen layout fits', (
    tester,
  ) async {
    final calls = <AdminWashAction>[];
    await mount(
      tester,
      locale: const Locale('ar'),
      busy: true,
      action: (a) async => calls.add(a),
    );
    expect(find.text('حذف المغسلة'), findsOneWidget);
    expect(find.text('أرشفة المغسلة'), findsOneWidget);
    for (final button in tester.widgetList<TextButton>(
      find.byType(TextButton),
    )) {
      expect(button.onPressed, isNull);
    }
    expect(calls, isEmpty);
    expect(tester.takeException(), isNull);
  });
}
