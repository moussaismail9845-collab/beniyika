import 'dart:async';
import 'dart:ui' show Size, PointerDeviceKind;

import 'package:beniyika/app_language.dart';
import 'package:beniyika/app_localizations.dart';
import 'package:beniyika/dashboard_common.dart';
import 'package:beniyika/main.dart';
import 'package:beniyika/oto_theme.dart';
import 'package:beniyika/workflow_widgets.dart';
import 'package:beniyika/customer_dashboard.dart' show BookAppointmentPage, lowestWashServicePrice;
import 'package:material_ui/material_ui.dart' as flutter;
import 'package:beniyika/owner_dashboard.dart'
    show CashReportSummary, WashNameBanner;
import 'package:material_ui/material_ui.dart'
    show
        AppBar,
        Center,
        EdgeInsets,
        MaterialApp,
        Padding,
        PreferredSize,
        Scaffold,
        SizedBox,
        Text,
        TextFormField;
import 'package:material_ui/material_ui.dart'
    as material
    show Color, Colors, Theme;
import 'package:flutter/widgets.dart'
    show Directionality, Locale, TextDirection;
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  test('public logo URLs resolve only to the expected storage bucket path', () {
    expect(
      publicStorageObjectPath(
        'https://example.supabase.co/storage/v1/object/public/wash-logos/wash-1/old.jpg',
        'wash-logos',
      ),
      'wash-1/old.jpg',
    );
    expect(
      publicStorageObjectPath(
        'https://example.supabase.co/storage/v1/object/public/other/logo.jpg',
        'wash-logos',
      ),
      isNull,
    );
    expect(
      publicStorageObjectPath('https://cdn.example.com/logo.jpg', 'wash-logos'),
      isNull,
    );
  });

  test('logo replacement cleanup warnings are translated for every locale', () {
    const keys = ['old_logo_delete_failed', 'logo_cleanup_failed'];
    const english = AppLocalizations(Locale('en'));
    for (final locale in AppLocalizations.supportedLocales) {
      final l10n = AppLocalizations(locale);
      for (final key in keys) {
        expect(
          l10n.text(key),
          isNotEmpty,
          reason: '$key is missing for $locale',
        );
        if (locale.languageCode != 'en') {
          expect(l10n.text(key), isNot(english.text(key)));
        }
      }
    }
  });

  test('digital invoice includes payment and ticket details', () {
    final invoice = digitalInvoiceMessage(
      const AppLocalizations(Locale('tr')),
      washName: 'OtoWashio',
      customerName: 'Ayşe',
      plate: '34ABC123',
      serviceName: 'İç dış yıkama',
      paymentMethod: 'cash',
      date: '27.12.2026 10:00',
      total: '₺250.00',
    );

    expect(invoice, contains('DİJİTAL FATURA'));
    expect(invoice, contains('Ayşe'));
    expect(invoice, contains('34ABC123'));
    expect(invoice, contains('İç dış yıkama'));
    expect(invoice, contains('Nakit'));
    expect(invoice, contains('₺250.00'));
    expect(invoice, isNot(contains('{')));
  });

  test('invoice message and payment labels exist in every locale', () {
    const keys = [
      'invoice_message_template',
      'invoice_payment_cash',
      'invoice_payment_card',
      'invoice_payment_debt',
      'invoice_payment_loyalty',
    ];
    for (final locale in AppLocalizations.supportedLocales) {
      final l10n = AppLocalizations(locale);
      for (final key in keys) {
        expect(
          l10n.text(key),
          isNotEmpty,
          reason: '$key is missing for $locale',
        );
      }
    }
  });

  test('password recovery redirect includes the GitHub Pages app path', () {
    expect(
      passwordRecoveryRedirectUrl,
      'https://moussaismail9845-collab.github.io/beniyika/',
    );
  });

  test('car-brand suggestions match prefixes and allow unmatched input', () {
    expect(carBrandOptions('to'), containsAll(['Togg', 'Tofaş', 'Toyota']));
    expect(carBrandOptions('BMW'), ['BMW']);
    expect(carBrandOptions('yo'), isEmpty);
    expect(carBrandOptions('unknown custom brand'), isEmpty);
  });

  test('vehicle suggestions support first letters, models and multiword brands', () {
    expect(carBrandModelOptions('to'), contains('Toyota'));
    expect(carBrandModelOptions('Toyota'), contains('Toyota Corolla'));
    expect(carBrandModelOptions('Toyota co'), contains('Toyota Corolla'));
    expect(carBrandModelOptions('Land R'), contains('Land Rover'));
    expect(carBrandModelOptions('Land Rover D'), contains('Land Rover Defender'));
    expect(carBrandModelOptions('skoda oct'), contains('Škoda Octavia'));
    expect(carBrandModelOptions('invented model'), isEmpty);
    expect(suggestedCarSize('Toyota Corolla'), 'sedan');
    expect(suggestedCarSize('Kia Rio'), 'sedan');
    expect(suggestedCarSize('Kia Sportage'), 'suv');
    expect(suggestedCarSize('Toyota Hilux'), 'pickup');
    expect(suggestedCarSize('Toyota RAV4'), 'suv');
    expect(suggestedCarSize('Custom vehicle'), isNull);
    expect(matchesVehicleSearch({'plate_number':'27 AB 123'}, '27ab123'), isTrue);
  });

  test('elapsed stages stop at each recorded transition and at delivery', () {
    final start = DateTime.utc(2026, 12, 31, 10);
    final ticket = <String, dynamic>{
      'status':'delivered',
      'created_at':start.toIso8601String(),
      'started_at':start.add(const Duration(minutes:12)).toIso8601String(),
      'ready_at':start.add(const Duration(minutes:37)).toIso8601String(),
      'completed_at':start.add(const Duration(minutes:45)).toIso8601String(),
    };
    final times = ticketStageDurations(ticket, now:start.add(const Duration(days:1)));
    expect(times['waiting']?.inMinutes, 12);
    expect(times['washing']?.inMinutes, 25);
    expect(times['ready']?.inMinutes, 8);
    expect(times['total_duration']?.inMinutes, 45);
    expect(ticketStageDurations({'status':'booked','created_at':start}, now:start), isEmpty);
    expect(ticketStageDurations({'status':'delivered','created_at':start}, now:start)['total_duration'], isNull);
    final washing = ticketStageDurations({
      'status':'washing','created_at':start,'started_at':start.add(const Duration(minutes:10)),
    }, now:start.add(const Duration(minutes:20)));
    expect(washing['waiting']?.inMinutes, 10);
    expect(washing['washing']?.inMinutes, 10);
    expect(washing['ready'], isNull);
  });

  test('pickup return uses actual wash stage duration and excludes invalid legacy timing', () {
    final start = DateTime.utc(2026, 12, 31, 10);
    final ticket = <String, dynamic>{
      'status':'returning', 'created_at':start.toIso8601String(),
      'started_at':start.add(const Duration(minutes:5)).toIso8601String(),
      'ready_at':start.add(const Duration(minutes:25)).toIso8601String(),
    };
    final times=ticketStageDurations(ticket,now:start.add(const Duration(minutes:40)));
    expect(times['washing']?.inMinutes,20);
    expect(times['ready']?.inMinutes,15);
    expect(times['total_duration']?.inMinutes,40);
    final legacy={'status':'delivered','created_at':start,'completed_at':start.add(const Duration(hours:20))};
    expect(ticketStageDurations(legacy,now:start)['total_duration'],isNull);
    final average=averageStageDurations([
      {...ticket,'status':'delivered','completed_at':start.add(const Duration(minutes:40)).toIso8601String()},
      legacy,
    ]);
    expect(average['washing']?.inMinutes,20);
    expect(average['total_duration']?.inMinutes,40);
  });

  testWidgets('actual booking form fits narrow phone in English and Arabic with fixed action', (tester) async {
    tester.view.physicalSize=const Size(360,760);
    tester.view.devicePixelRatio=1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final user=User(id:'test-user',appMetadata:const {},userMetadata:const {'full_name':'Musa'},
        aud:'authenticated',createdAt:'2026-12-31T00:00:00Z');
    for (final locale in [const Locale('en'),const Locale('ar')]) {
      await tester.pumpWidget(MaterialApp(
        key:flutter.ValueKey(locale),
        locale:locale,
        localizationsDelegates:const [AppLocalizations.delegate,...flutter.GlobalMaterialLocalizations.delegates],
        supportedLocales:AppLocalizations.supportedLocales,
        home:BookAppointmentPage(
          wash:const {'name':'Test wash'},
          services:const [{'name':'Standard wash','price':100,'price_sedan':100,'price_suv':130}],
          user:user,
          recentTickets:const [{'plate_number':'27 AB 123','car_info':'Toyota Corolla','car_size':'sedan'}],
          onSubmit:(draft, requestId) async => 'test-token',
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.text(AppLocalizations(locale).text('booking_continue')).hitTestable(),findsOneWidget);
      await tester.tap(find.text('27 AB 123'));
      await tester.pumpAndSettle();
      expect(find.text('Toyota'), findsOneWidget);
      expect(find.text('Corolla'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.drag(find.byType(flutter.ListView).first,const flutter.Offset(0,-600));
      await tester.pumpAndSettle();
      expect(find.text(AppLocalizations(locale).text('booking_continue')).hitTestable(),findsOneWidget);
      await tester.ensureVisible(find.text('Standard wash'));
      await tester.tap(find.text('Standard wash'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const flutter.ValueKey('booking-primary-action')));
      await tester.pumpAndSettle();
      expect(find.text(AppLocalizations(locale).text('book')).hitTestable(), findsOneWidget);
      expect(find.text('27 AB 123'), findsOneWidget);
      expect(find.text('Standard wash'), findsOneWidget);
      await tester.tap(find.text(AppLocalizations(locale).text('booking_edit_selection')));
      await tester.pumpAndSettle();
      expect(find.text(AppLocalizations(locale).text('booking_continue')).hitTestable(),findsOneWidget);
      expect(tester.widget<flutter.CheckboxListTile>(find.byType(flutter.CheckboxListTile).first).value, isTrue);
      expect(tester.takeException(),isNull);
    }
  });

  test('marketplace minimum uses current discounted tariffs and does not invent a price', () {
    expect(lowestWashServicePrice([
      {'price': 100, 'price_sedan': 100, 'price_suv': 150, 'discount_percent': 20},
      {'price': 90, 'price_pickup': 110},
    ]), 80);
    expect(lowestWashServicePrice([{'price': 90, 'price_sedan': 0}]), 0);
    expect(lowestWashServicePrice([{'price': null}]), isNull);
  });

  test('vehicle size selects correct class price and retains zero and fallback', () {
    final service = {'price': 90, 'price_sedan': 100, 'price_suv': 130, 'price_pickup': 150};
    expect(servicePriceForVehicleSize(service, suggestedCarSize('Kia Rio')), 100);
    expect(servicePriceForVehicleSize(service, suggestedCarSize('Kia Sportage')), 130);
    expect(servicePriceForVehicleSize(service, 'pickup'), 150);
    expect(servicePriceForVehicleSize(service, null), 90);
    expect(servicePriceForVehicleSize({'price': 90, 'price_suv': 0}, 'suv'), 0);
    expect(servicePriceForVehicleSize({'price': 90}, 'suv'), 90);
  });

  test('tracking WhatsApp link contains only server token and valid recipient', () {
    const l10n = AppLocalizations(Locale('en'));
    const token = '00000000-0000-4000-8000-000000000001';
    expect(normalizedTrackingPhone('0532 123 45 67'), '905321234567');
    expect(normalizedTrackingPhone('+49 151 12345678'), '4915112345678');
    expect(normalizedTrackingPhone('abc'), isNull);
    final uri = trackingWhatsAppUri(l10n, {'customer_phone': '0532 123 45 67', 'track_token': token, 'customer_name': 'Private Person', 'plate_number': 'Private Plate'});
    expect(uri?.host, 'wa.me');
    expect(uri?.path, '/905321234567');
    expect(uri?.queryParameters['text'], contains('https://moussaismail9845-collab.github.io/beniyika/?track=$token'));
    expect(uri?.queryParameters['text'], isNot(contains('Private Person')));
    expect(uri?.queryParameters['text'], isNot(contains('Private Plate')));
    expect(trackingWhatsAppUri(l10n, {'customer_phone': '123', 'track_token': token}), isNull);
    expect(trackingWhatsAppUri(l10n, {'customer_phone': '05321234567', 'track_token': 'invalid'}), isNull);
  });

  test('request keys are valid random version four UUIDs', () {
    final ids = List.generate(100, (_) => newClientRequestId());
    expect(ids.toSet(), hasLength(100));
    expect(ids.every((id) => RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$').hasMatch(id)), isTrue);
  });

  testWidgets('separate vehicle make and model select reliably with mouse and touch', (tester) async {
    for (final locale in [const Locale('en'), const Locale('ar')]) {
      final controller = flutter.TextEditingController();
      String? chosen;
      await tester.pumpWidget(MaterialApp(
        key: flutter.ValueKey(locale), locale: locale,
        localizationsDelegates: const [AppLocalizations.delegate, ...flutter.GlobalMaterialLocalizations.delegates],
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(body: VehicleIdentityField(controller: controller, onSelected: (v) => chosen = v)),
      ));
      await tester.pumpAndSettle();
      final make = find.byKey(const flutter.ValueKey('vehicle_identity_input'));
      final model = find.byKey(const flutter.ValueKey('vehicle_model_input'));
      await tester.tap(make);
      await tester.enterText(make, 'Ki');
      await tester.pumpAndSettle();
      final gesture = await tester.startGesture(tester.getCenter(find.text('Kia')), kind: PointerDeviceKind.mouse);
      await tester.pump();
      expect(find.text('Kia'), findsOneWidget);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(controller.text, 'Kia');
      expect(find.text('Sportage'), findsOneWidget);
      expect(find.text('Corolla'), findsNothing);
      await tester.enterText(model, 'Spo');
      await tester.pumpAndSettle();
      expect(find.text('Rio'), findsNothing);
      await tester.tap(find.text('Sportage'), kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      expect(controller.text, 'Kia Sportage');
      expect(chosen, 'Kia Sportage');
      expect(suggestedCarSize(chosen!), 'suv');
      await tester.tap(make);
      await tester.enterText(make, 'Toy');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Toyota'));
      await tester.pumpAndSettle();
      expect(controller.text, 'Toyota');
      expect(find.text('Sportage'), findsNothing);
      await tester.ensureVisible(find.text('Corolla'));
      await tester.tap(find.text('Corolla'));
      await tester.pumpAndSettle();
      expect(controller.text, 'Toyota Corolla');
      expect(suggestedCarSize(chosen!), 'sedan');
      controller.text = 'Land Rover Defender';
      await tester.pumpAndSettle();
      expect(find.text('Land Rover'), findsOneWidget);
      expect(find.text('Defender'), findsOneWidget);
      controller.text = 'Unknown Coach Mark 2';
      await tester.pumpAndSettle();
      expect(controller.text, 'Unknown Coach Mark 2');
      await tester.tap(make);
      await tester.enterText(make, 'Custom Make');
      await tester.tap(model);
      await tester.enterText(model, 'Custom Model');
      await tester.pumpAndSettle();
      expect(controller.text, 'Custom Make Custom Model');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const flutter.SizedBox());
      controller.dispose();
    }
  });

  testWidgets('vehicle options stay above mobile keyboard with side-by-side fields', (tester) async {
    tester.view.physicalSize = const Size(360, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);
    for (final locale in [const Locale('tr'), const Locale('ar')]) {
      tester.view.resetViewInsets();
      final controller = flutter.TextEditingController();
      await tester.pumpWidget(MaterialApp(key: flutter.ValueKey(locale), locale: locale,
        localizationsDelegates: const [AppLocalizations.delegate, ...flutter.GlobalMaterialLocalizations.delegates],
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(appBar: AppBar(title: const Text('Test')),
          body: flutter.Column(children: [
            flutter.Expanded(child: flutter.SingleChildScrollView(key: const flutter.ValueKey('keyboard_form_scroll'),
              padding: const flutter.EdgeInsets.all(16), child: flutter.Column(children: [
                const flutter.SizedBox(height: 250),
                VehicleIdentityField(controller: controller, onSelected: (_) {}),
                const flutter.SizedBox(height: 400),
              ]))),
            const flutter.SizedBox(height: 100, child: Text('Fixed footer')),
          ]))));
      await tester.pumpAndSettle();
      final make = find.byKey(const flutter.ValueKey('vehicle_identity_input'));
      final model = find.byKey(const flutter.ValueKey('vehicle_model_input'));
      final viewport = find.byKey(const flutter.ValueKey('keyboard_form_scroll'));
      expect((tester.getRect(make).top - tester.getRect(model).top).abs(), lessThan(1));
      await tester.ensureVisible(make);
      await tester.tap(make);
      await tester.enterText(make, 'Ki');
      tester.view.viewInsets = const FakeViewPadding(bottom: 340);
      await tester.pumpAndSettle();
      final kia = find.text('Kia');
      expect(kia.hitTestable(), findsOneWidget);
      expect(tester.getRect(kia).bottom, lessThanOrEqualTo(tester.getRect(viewport).bottom + 1));
      await tester.tap(kia);
      await tester.pumpAndSettle();
      final sportage = find.text('Sportage');
      expect(sportage.hitTestable(), findsOneWidget);
      expect(tester.getRect(sportage).bottom, lessThanOrEqualTo(tester.getRect(viewport).bottom + 1));
      await tester.tap(sportage);
      await tester.pumpAndSettle();
      expect(controller.text, 'Kia Sportage');
      expect(tester.takeException(), isNull);
      tester.view.resetViewInsets();
      await tester.pumpWidget(const flutter.SizedBox());
      controller.dispose();
    }
  });

  testWidgets('action button ignores a second tap while the first is running', (tester) async {
    final completion = Completer<void>();
    var calls=0;
    await tester.pumpWidget(MaterialApp(home:Scaffold(body:WorkflowActionButton(
      label:'Save', icon:flutter.Icons.check, action:() async { calls++; await completion.future; },
    ))));
    await tester.tap(find.text('Save'));
    await tester.tap(find.text('Save'));
    await tester.pump();
    expect(calls, 1);
    expect(find.byType(flutter.CircularProgressIndicator), findsOneWidget);
    completion.complete();
    await tester.pumpAndSettle();
    expect(find.byType(flutter.CircularProgressIndicator), findsNothing);
  });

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

  test('password recovery labels are translated for every locale', () {
    const keys = [
      'forgot_password',
      'password_reset_sent',
      'change_password',
      'recovery_password_title',
      'new_password',
      'confirm_new_password',
      'password_mismatch',
      'update_password',
      'password_updated',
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

  test('payment method labels are translated for every supported locale', () {
    const keys = ['payment_cash', 'payment_card', 'payment_debt'];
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
      expect(paymentMethodLabel(localizations, 'cash'), isNotEmpty);
      expect(paymentMethodLabel(localizations, 'card'), isNotEmpty);
      expect(paymentMethodLabel(localizations, 'debt'), isNotEmpty);
    }

    expect(paymentMethodLabel(english, 'unknown'), 'unknown');
    expect(paymentMethodLabel(english, null), '—');
  });

  testWidgets('password change validates confirmation before updating', (
    WidgetTester tester,
  ) async {
    final client = SupabaseClient(
      'https://example.supabase.co',
      'test-key',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: [AppLocalizations.delegate],
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          appBar: AppBar(actions: [ChangePasswordAction(client: client)]),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byType(ChangePasswordAction));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).first, 'newpass1');
    await tester.enterText(find.byType(TextFormField).last, 'newpass2');
    await tester.tap(find.text('Update password'));
    await tester.pumpAndSettle();

    expect(find.text('Passwords do not match.'), findsOneWidget);
  });

  testWidgets('wash name banner fits long Turkish names and selects fonts', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(360, 220);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    const latinName = 'İstanbul Büyükşehir Belediyesi Oto Yıkama Merkezi';
    await tester.pumpWidget(
      MaterialApp(
        theme: buildOtoWashTheme('Montserrat'),
        home: Scaffold(
          appBar: AppBar(
            title: null,
            bottom: const PreferredSize(
              preferredSize: Size.fromHeight(72),
              child: SizedBox(
                height: 72,
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: 16),
                  child: Center(child: WashNameBanner(name: latinName)),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    final latinText = tester.widget<Text>(find.text(latinName));
    expect(latinText.style?.fontFamily, 'PlayfairDisplay');
    expect(latinText.style?.fontSize, lessThan(28));
    expect(latinText.maxLines, 2);
    expect(latinText.style?.color, dashboardGold);

    const arabicName = 'مغسلة النخبة';
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          appBar: AppBar(
            title: null,
            bottom: const PreferredSize(
              preferredSize: Size.fromHeight(72),
              child: SizedBox(
                height: 72,
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: 16),
                  child: Center(child: WashNameBanner(name: arabicName)),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    expect(
      tester.widget<Text>(find.text(arabicName)).style?.fontFamily,
      'ReemKufi',
    );
    expect(tester.takeException(), isNull);
  });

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

  test('status and action colors meet WCAG AA contrast', () {
    final statusColors = [
      dashboardWaitingBlue,
      dashboardWaitingAmber,
      dashboardWashingPurple,
      dashboardReadyGreen,
      dashboardDebtRed,
    ];
    for (final color in statusColors) {
      expect(
        _contrastRatio(material.Colors.white, color),
        greaterThanOrEqualTo(4.5),
      );
    }
    expect(
      _contrastRatio(dashboardNavy, dashboardGold),
      greaterThanOrEqualTo(4.5),
    );
    expect(
      _contrastRatio(dashboardMuted, dashboardSand),
      greaterThanOrEqualTo(4.5),
    );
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

    expect(find.text('OtoWashio'), findsOneWidget);
    expect(find.text('Welcome back'), findsOneWidget);
    expect(find.text('Email address'), findsOneWidget);
    expect(find.text('Sign in'), findsOneWidget);
    expect(find.byTooltip('Language'), findsOneWidget);
    expect(find.text('How it works'), findsOneWidget);
    expect(find.text('Forgot password?'), findsOneWidget);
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
    expect(find.text('OtoWashio'), findsOneWidget);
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

  testWidgets('renders RTL and LTR sign-in forms on a narrow phone', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(() => selectedAppLocale.value = null);

    for (final locale in [const Locale('ar'), const Locale('en')]) {
      selectedAppLocale.value = locale;
      final client = SupabaseClient(
        'https://example.supabase.co',
        'test-key',
        authOptions: const AuthClientOptions(autoRefreshToken: false),
      );
      await tester.pumpWidget(MyApp(client: client));
      await tester.pumpAndSettle();

      final signIn = find.text(
        const {'ar': 'تسجيل الدخول', 'en': 'Sign in'}[locale.languageCode]!,
      );
      expect(signIn, findsOneWidget);
      expect(
        Directionality.of(tester.element(signIn)),
        locale.languageCode == 'ar' ? TextDirection.rtl : TextDirection.ltr,
      );
      expect(
        material.Theme.of(tester.element(signIn))
            .textTheme
            .bodyMedium
            ?.fontFamily,
        locale.languageCode == 'ar' ? 'Cairo' : 'Montserrat',
      );
      expect(tester.takeException(), isNull);
    }
  });

  test('admin wash list selects the subscription plan column', () {
    expect(adminWashSelectColumns, contains('subscription_plan'));
    expect(adminWashSelectColumns, contains('id'));
    expect(adminWashSelectColumns, contains('name'));
    expect(adminWashSelectColumns, contains('subscription_status'));
    expect(adminWashSelectColumns, contains('is_open'));
    expect(adminWashSelectColumns, contains('city'));
    expect(adminWashSelectColumns, contains('trial_ends_at'));
  });

  test('wash reads use explicit columns only and never request pins', () {
    const allowed = {
      'id', 'name', 'address', 'city', 'phone', 'owner_id', 'logo_url',
      'lat', 'lng', 'latitude', 'longitude', 'is_open', 'is_busy',
      'is_active', 'working_hours', 'created_at', 'rating', 'rating_count',
      'slot_minutes', 'slot_capacity',
      'loyalty_offer', 'loyalty_target', 'custom_debt_msg',
      'custom_ready_msg', 'staff_perms', 'subscription_plan',
      'subscription_status', 'trial_ends_at',
    };
    const forbidden = {'owner_pin', 'staff_pin'};
    expect(ownerScheduleSelectColumns.split(',').toSet(),
        {'working_hours', 'slot_minutes', 'slot_capacity'});
    expect(customerWashSelectColumns.split(','), contains('slot_minutes'));
    expect(customerWashSelectColumns.split(','), isNot(contains('slot_capacity')));
    for (final columns in [
      adminWashSelectColumns,
      customerWashSelectColumns,
      ownerScheduleSelectColumns,
      ownerWashSelectColumns,
    ]) {
      expect(columns, isNotEmpty);
      expect(columns, isNot('*'));
      expect(columns.trim(), isNot(''));
      final list = columns.split(',').map((c) => c.trim()).toList();
      expect(list, isNotEmpty);
      for (final column in list) {
        expect(column, isNotEmpty, reason: 'empty column in "$columns"');
        expect(
          allowed,
          contains(column),
          reason: 'column "$column" is not in the allowed list',
        );
        expect(
          forbidden,
          isNot(contains(column)),
          reason: 'column "$column" must never be selected directly',
        );
      }
      expect(list.toSet().length, list.length,
          reason: 'duplicate columns in "$columns"');
    }
  });

  test('owner dashboard RPC decodes only its explicit private columns', () {
    expect(ownerWashDashboardRow([]), isNull);
    final wash = ownerWashDashboardRow([
      {'id': 'wash-id', 'name': 'Test wash', 'staff_perms': {'can_delete': false},
       'custom_ready_msg': 'Private template', 'owner_pin': 'must not be retained'},
    ])!;
    expect(wash['id'], 'wash-id');
    expect(wash['custom_ready_msg'], 'Private template');
    expect(wash.containsKey('owner_pin'), isFalse);
    expect(wash.containsKey('staff_pin'), isFalse);
    expect(
      ownerWashDashboardRow([{'id': 'a'}])!.keys.toSet(),
      ownerWashSelectColumns.split(',').toSet(),
    );
    expect(() => ownerWashDashboardRow({'id': 'a'}), throwsStateError);
    expect(
      () => ownerWashDashboardRow([{'id': 'a'}, {'id': 'b'}]),
      throwsStateError,
    );
  });

  test('subscription plan label accepts only monthly and annual', () {
    const l10n = AppLocalizations(Locale('en'));
    expect(subscriptionPlanLabel(l10n, 'active', 'monthly'), 'Monthly');
    expect(subscriptionPlanLabel(l10n, 'active', 'annual'), 'Annual');
    expect(subscriptionPlanLabel(l10n, 'active', 'weekly'), 'Not set');
    expect(subscriptionPlanLabel(l10n, 'active', null), 'Not set');
    expect(subscriptionPlanLabel(l10n, 'active', ''), 'Not set');
  });

  test('trial subscription shows an undefined plan', () {
    const l10n = AppLocalizations(Locale('en'));
    expect(subscriptionPlanLabel(l10n, 'trial', 'monthly'), 'Not set');
    expect(subscriptionPlanLabel(l10n, 'trial', 'annual'), 'Not set');
    expect(subscriptionPlanLabel(l10n, 'trial', null), 'Not set');
  });

  test('subscription status changes build the expected update payloads', () {
    expect(subscriptionChangesForStatus('active'), {
      'subscription_status': 'active',
    });
    expect(subscriptionChangesForStatus('expired'), {
      'subscription_status': 'expired',
    });
    final fixedNow = DateTime.utc(2026, 1, 1, 12);
    final trial = subscriptionChangesForStatus('trial', now: fixedNow);
    expect(trial['subscription_status'], 'trial');
    expect(trial.containsKey('is_active'), isFalse);
    final endsAt = DateTime.parse(trial['trial_ends_at'] as String);
    expect(
      endsAt.difference(fixedNow).inDays,
      subscriptionTrialDays,
    );
    expect(() => subscriptionChangesForStatus('bogus'), throwsArgumentError);
  });

  test('trial duration is unified to seven days', () {
    expect(subscriptionTrialDays, 7);
    expect(
      subscriptionTrialExpiry(DateTime(2026, 1, 1)),
      DateTime(2026, 1, 8),
    );
  });

  test('wash update routes errors and reports whether a row was updated', () async {
    var errors = <Object>[];
    final failed = await guardWashUpdate(
      () async => throw StateError('no rows updated'),
      onError: errors.add,
    );
    expect(failed, isFalse);
    expect(errors, hasLength(1));
    expect((errors.single as StateError).message, 'no rows updated');

    errors = <Object>[];
    var ran = false;
    final succeeded = await guardWashUpdate(
      () async => ran = true,
      onError: errors.add,
    );
    expect(succeeded, isTrue);
    expect(ran, isTrue);
    expect(errors, isEmpty);
  });

  test('pickup delivery fee uses highest fee among selected services', () {
    const services = <Map<String, dynamic>>[
      {'name': 'Exterior', 'pickup_delivery_fee': 25},
      {'name': 'Interior', 'pickup_delivery_fee': 60},
      {'name': 'Polish', 'pickup_delivery_fee': 40},
      {'name': 'Ceramic', 'pickup_delivery_fee': 150},
    ];
    expect(maxPickupDeliveryFee(services, {}), 0);
    expect(maxPickupDeliveryFee(services, {'Exterior'}), 25);
    expect(
      maxPickupDeliveryFee(services, {'Exterior', 'Interior', 'Polish'}),
      60,
    );
    expect(
      pickupTotalPrice(
        300,
        maxPickupDeliveryFee(services, {'Exterior', 'Interior', 'Polish'}),
        pickupRequested: true,
      ),
      360,
    );
  });
}

double _contrastRatio(material.Color foreground, material.Color background) {
  final first = foreground.computeLuminance();
  final second = background.computeLuminance();
  final lighter = first > second ? first : second;
  final darker = first > second ? second : first;
  return (lighter + 0.05) / (darker + 0.05);
}
