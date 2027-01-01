import 'package:flutter_test/flutter_test.dart';
import 'package:beniyika/owner_dashboard.dart';
import 'package:beniyika/owner_offline_queue.dart';
import 'package:beniyika/dashboard_common.dart';
import 'package:beniyika/oto_theme.dart';
import 'package:material_ui/material_ui.dart' as ui;

void main() {
  test('discount rounds every service to cents before adding delivery', () {
    expect(priceAfterDiscount(100, 20), 80);
    expect(priceAfterDiscount(10.05, 50), 5.03);
    expect(priceAfterDiscount(80, 0), 80);
  });
  test(
    'a prior debt belongs to collection day without creating a new sale',
    () {
      final d = DateTime.utc(2026, 11, 1);
      CashReportSummary day(int n) => CashReportSummary.fromRows(
        tickets: [
          {
            'price': 150,
            'payment_method': 'cash',
            'completed_at': d,
            'debt_collected_at': d.add(const Duration(days: 1)),
          },
          {'price': 50, 'payment_method': 'free_loyalty', 'completed_at': d},
        ],
        expenses: [
          {'amount': 25, 'created_at': d.add(const Duration(days: 1))},
        ],
        start: d.add(Duration(days: n)),
        end: d.add(Duration(days: n + 1)),
      );
      expect(day(0).cash, 0);
      expect(day(0).sales, 150);
      expect(day(0).unpaidDebt, 150);
      expect(day(1).cash, 150);
      expect(day(1).net, 125);
      expect(day(1).sales, 0);
      expect(day(1).carsCount, 0);
    },
  );
  test('plate comparison handles case, spaces and dashes', () {
    expect(plateKey('27 oLd-444'), plateKey('27OLD444'));
  });
  test('day palette uses dark readable text on a light surface', () {
    final theme = buildOtoWashTheme('Cairo', light: true);
    expect(theme.brightness, ui.Brightness.light);
    final scheme = theme.colorScheme;
    for (final fg in [
      scheme.onSurface,
      scheme.onSurfaceVariant,
      scheme.secondary,
    ]) {
      expect(
        (scheme.surface.computeLuminance() + 0.05) /
            (fg.computeLuminance() + 0.05),
        greaterThan(4.5),
      );
    }
  });
}
