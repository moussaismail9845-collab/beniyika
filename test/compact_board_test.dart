import 'dart:async';
import 'dart:ui' show Size;
import 'package:beniyika/app_localizations.dart';
import 'package:beniyika/owner_dashboard.dart';
import 'package:beniyika/oto_theme.dart';
import 'package:beniyika/dashboard_common.dart' show ticketStatusColor;
import 'package:beniyika/workflow_widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart' as fl;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' as ui;
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  test('owner tabs follow the requested order without exposing staff-only restricted pages', () {
    expect(ownerNavigationTabs(isStaff: false, allowCash: true), [0, 1, 3, 2]);
    expect(ownerNavigationTabs(isStaff: true, allowCash: true), [0, 1, 2]);
    expect(ownerNavigationTabs(isStaff: true, allowCash: false), [0, 1]);
  });
  test('delivery phone accepts local Turkish and international formats', () {
    expect(deliveryWhatsAppNumber('0532 123 45 67'), '905321234567');
    expect(deliveryWhatsAppNumber('+90 532 123 45 67'), '905321234567');
    expect(deliveryWhatsAppNumber('00905321234567'), '905321234567');
    expect(deliveryWhatsAppNumber('٠٥٣٢١٢٣٤٥٦٧'), '905321234567');
    for (final value in [null, '', 'abc1234', '++905321234567']) {
      expect(deliveryWhatsAppNumber(value), isNull);
    }
  });
  testWidgets('compact board keeps cars visible and follows only successful stage changes', (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final client = (await tester.runAsync(() async {
      final c = SupabaseClient('https://example.test', 'test-key');
      await Future<void>.delayed(const Duration(milliseconds: 100));
      return c;
    }))!;
    final tickets = List.generate(5, (i) => <String, dynamic>{
      'id': 'ticket-$i', 'plate_number': '27 AB 00$i', 'car_info': 'Kia Sportage',
      'status': i < 2 ? 'waiting' : i < 4 ? 'washing' : 'ready',
      'created_at': '2026-12-31T10:00:00Z', 'started_at': '2026-12-31T10:05:00Z',
      'ready_at': '2026-12-31T10:15:00Z',
    });
    var succeed = false;
    for (final locale in [const ui.Locale('ar'), const ui.Locale('en')]) {
      tickets[0]['status'] = 'waiting';
      succeed = false;
      await tester.pumpWidget(ui.MaterialApp(
        key: ui.ValueKey(locale), locale: locale, theme: buildOtoWashTheme(locale.languageCode == 'ar' ? 'Cairo' : 'Montserrat'),
        localizationsDelegates: const [AppLocalizations.delegate, ...ui.GlobalMaterialLocalizations.delegates, fl.GlobalWidgetsLocalizations.delegate],
        supportedLocales: AppLocalizations.supportedLocales,
        home: ui.Scaffold(body: ui.Builder(builder: (context) => ui.MediaQuery(
          data: ui.MediaQuery.of(context).copyWith(disableAnimations: true),
          child: ui.StatefulBuilder(builder: (context, setState) => ActiveBoard(
            wash: const {'id':'wash'}, tickets: tickets, client: client, onAdd: () {},
            onChangeStatus: (ticket, status, {paymentMethod}) async {
              if (!succeed) return false;
              setState(() => ticket['status'] = status);
              return true;
            },
          )),
        ))),
      ));
      await tester.pumpAndSettle();
      final all = find.byKey(const ui.ValueKey('active-filter-all'));
      final wait = find.byKey(const ui.ValueKey('active-filter-waiting'));
      final washing = find.byKey(const ui.ValueKey('active-filter-washing'));
      final ready = find.byKey(const ui.ValueKey('active-filter-ready'));
      bool selected(Finder f) => tester.widget<ui.ChoiceChip>(f).selected;
      final first = find.byKey(const ui.ValueKey('ticket-0'));
      Finder action() => find.descendant(of: first, matching: find.byType(ui.FilledButton));
      ui.Color? actionColor() => tester.widget<ui.FilledButton>(action()).style?.backgroundColor?.resolve({});
      expect(selected(all), isTrue);
      expect(actionColor(), ticketStatusColor('waiting'));
      expect(tester.getSize(first).height, lessThan(100));
      expect(find.byKey(const ui.ValueKey('ticket-3')).hitTestable(), findsOneWidget);
      await tester.tap(wait);
      await tester.pumpAndSettle();
      await tester.tap(action());
      await tester.pumpAndSettle();
      expect(selected(wait), isTrue);
      expect(actionColor(), ticketStatusColor('waiting'));
      succeed = true;
      await tester.tap(action());
      await tester.pumpAndSettle();
      expect(selected(washing), isTrue);
      expect(actionColor(), ticketStatusColor('washing'));
      expect(first, findsOneWidget);
      await tester.tap(action());
      await tester.pumpAndSettle();
      expect(selected(ready), isTrue);
      expect(actionColor(), ticketStatusColor('ready'));
      expect(first, findsOneWidget);
      expect(tester.takeException(), isNull);
    }
    await tester.pumpWidget(const ui.SizedBox.shrink());
  });
  testWidgets('both delivery choices use one shared pending guard', (tester) async {
    final gate = Completer<void>();
    final events = <bool>[];
    const locale = ui.Locale('ar');
    const l10n = AppLocalizations(locale);
    await tester.pumpWidget(ui.MaterialApp(
      locale: locale, localizationsDelegates: const [AppLocalizations.delegate, ...ui.GlobalMaterialLocalizations.delegates, fl.GlobalWidgetsLocalizations.delegate],
      supportedLocales: AppLocalizations.supportedLocales,
      home: ui.Scaffold(body: DeliveryActionButtons(whatsappAvailable: true, onDelivery: (share) async {
        events.add(share);
        if (events.length == 1) await gate.future;
      })),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.text('delivery_only')));
    await tester.pump();
    expect(events, [false]);
    final controls = tester.widgetList<WorkflowActionButton>(find.byType(WorkflowActionButton));
    expect(controls.every((w) => w.action == null), isTrue);
    gate.complete();
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.text('delivery_whatsapp')));
    await tester.pumpAndSettle();
    expect(events, [false, true]);
  });
}
