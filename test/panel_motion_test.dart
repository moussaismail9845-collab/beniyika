import 'package:beniyika/panel_motion.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final rtl in [true, false]) {
    testWidgets(
      'tab direction, interrupted transition and reduced motion, RTL=$rtl',
      (tester) async {
        final key = GlobalKey();
        Widget render(int index, {bool reduced = false}) => MediaQuery(
          data: MediaQueryData(disableAnimations: reduced),
          child: Directionality(
            textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
            child: PanelMotion(
              index: index,
              child: IndexedStack(
                index: index,
                children: [
                  SizedBox(key: key),
                  const SizedBox(),
                ],
              ),
            ),
          ),
        );
        await tester.pumpWidget(render(0));
        final state = key.currentContext;
        double opacity() => tester
            .widget<FadeTransition>(find.byType(FadeTransition))
            .opacity
            .value;
        double x() => tester
            .widget<SlideTransition>(find.byType(SlideTransition))
            .position
            .value
            .dx;
        expect(opacity(), 1);
        await tester.pumpWidget(render(1));
        expect(x(), greaterThan(0));
        expect(opacity(), lessThan(1));
        await tester.pump(const Duration(milliseconds: 60));
        expect(opacity(), greaterThan(.35));
        await tester.pumpWidget(render(0));
        expect(x(), lessThan(0));
        await tester.pumpAndSettle();
        expect(identical(key.currentContext, state), isTrue);
        expect(opacity(), 1);
        await tester.pumpWidget(render(1, reduced: true));
        expect(x(), 0);
        expect(opacity(), 1);
      },
    );
  }
}
