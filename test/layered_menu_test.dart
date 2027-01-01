import 'package:beniyika/app_language.dart';
import 'package:beniyika/oto_theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  for (final light in [false, true]) {
    testWidgets(
      'A child choice dims the parent sheet then restores it, light=$light',
      (tester) async {
        tester.view.physicalSize = const Size(320, 620);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final theme = buildOtoWashTheme('Cairo', light: light);
        String? chosen;
        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => showModalBottomSheet<void>(
                    context: context,
                    builder: (sheet) => SizedBox(
                      height: 400,
                      child: Column(
                        children: [
                          TextButton(
                            onPressed: () async {
                              chosen = await showChoicePanel(
                                sheet,
                                title: 'المظهر',
                                current: 'ar',
                                choices: {'ar': 'العربية', 'tr': 'Türkçe'},
                              );
                            },
                            child: const Text('open'),
                          ),
                          DropdownButtonFormField<String>(
                            initialValue: 'a',
                            items: const [
                              DropdownMenuItem(value: 'a', child: Text('A')),
                              DropdownMenuItem(value: 'b', child: Text('B')),
                            ],
                            onChanged: (v) => chosen = v,
                          ),
                        ],
                      ),
                    ),
                  ),
                  child: const Text('settings'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('settings'));
        await tester.pumpAndSettle();
        final barriers = find.byWidgetPredicate(
          (w) => w is ModalBarrier && w.color == theme.dialogTheme.barrierColor,
        );
        expect(barriers, findsOneWidget);
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
        expect(find.byIcon(Icons.check), findsOneWidget);
        expect(barriers, findsNWidgets(2));
        expect(find.byKey(const ValueKey('menu-dim')), findsNothing);
        await tester.tapAt(const Offset(15, 40));
        await tester.pumpAndSettle();
        expect(chosen, isNull);
        expect(barriers, findsOneWidget);
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Türkçe'));
        await tester.pumpAndSettle();
        expect(chosen, 'tr');
        for (var i = 0; i < 2; i++) {
          await tester.tap(find.text('A'));
          await tester.pumpAndSettle();
          // Native dropdowns must not add a global scrim over their own content.
          expect(find.byKey(const ValueKey('menu-dim')), findsNothing);
          expect(barriers, findsOneWidget);
          expect(find.text('B').last.hitTestable(), findsOneWidget);
          if (i == 0) {
            await tester.binding.handlePopRoute();
          } else {
            await tester.tap(find.text('B').last);
          }
          await tester.pumpAndSettle();
          expect(find.byKey(const ValueKey('menu-dim')), findsNothing);
          expect(chosen, i == 0 ? 'tr' : 'b');
        }
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(find.text('open'), findsNothing);
        expect(barriers, findsNothing);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
