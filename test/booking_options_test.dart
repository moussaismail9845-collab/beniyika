import 'dart:convert';

import 'package:beniyika/app_localizations.dart';
import 'package:beniyika/booking_labels.dart';
import 'package:beniyika/booking_options.dart';
import 'package:beniyika/customer_dashboard.dart';
import 'package:beniyika/dashboard_common.dart';
import 'package:material_ui/material_ui.dart'
    show MaterialApp, GlobalMaterialLocalizations;
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const wash = {'id': 'test-wash', 'name': 'Demo Wash', 'slot_minutes': 30};
const standard = <String, dynamic>{
  'name': 'Basic',
  'price': 100,
  'price_suv': 120,
  'discount_percent': 20,
  'pickup_delivery_fee': 25,
};
const extra = <String, dynamic>{
  'name': 'Wax',
  'price': 10.05,
  'discount_percent': 50,
  'pickup_delivery_fee': 20,
};
const previous = <String, dynamic>{
  'car_size': 'suv',
  'plate_number': '34 ABA 123',
  'price': 12,
  'service_name': 'Basic',
  'service_names': [],
};

void main() {
  test(
    'only estimate the duration of a complete and unambiguous selection',
    () {
      final basic = {...standard, 'estimated_minutes': 30};
      final wax = {...extra, 'estimated_minutes': 15};
      expect(estimatedBookingMinutes([basic, wax], {'Basic', 'Wax'}), 45);
      expect(estimatedBookingMinutes([basic, extra], {'Basic', 'Wax'}), isNull);
      expect(estimatedBookingMinutes([basic, basic], {'Basic'}), isNull);
      expect(estimatedBookingMinutes([basic], {'Basic', 'Wax'}), isNull);
    },
  );
  test('sum rounded discounted lines and only one pickup fee', () {
    final full = BookingQuote([standard, extra], {'Basic', 'Wax'}, 'suv', true);
    expect(full.total, 126.03);
    expect(full.baseCents, 13005);
    expect(full.netCents, 10103);
    expect(BookingQuote([standard], {'Basic'}, 'sedan', false).total, 80);
    expect(
      full.matches(
        BookingQuote([extra, standard], {'Basic', 'Wax'}, 'suv', true),
      ),
      isTrue,
    );
    expect(
      full.matches(BookingQuote([standard], {'Basic', 'Wax'}, 'suv', true)),
      isFalse,
    );
  });
  test('rebook matches old single service, multi-service and empty values', () {
    expect(previousPackages(previous), {'Basic'});
    expect(
      previousPackages({
        ...previous,
        'service_names': ['Wax', 'Basic', 'Wax'],
      }),
      {'Basic', 'Wax'},
    );
    expect(previousPackages({}), isEmpty);
  });
  test(
    'Istanbul day rollover, skip past slots and bound empty-day queries',
    () async {
      final now = DateTime.utc(2027, 1, 1, 22);
      final days = <String>[];
      final slot = await firstSlot(now, (day) async {
        days.add(day);
        return days.length == 1
            ? ['2027-01-01T21:00:00Z']
            : ['2027-01-03T09:00:00+03:00'];
      });
      expect(days, ['2027-01-02', '2027-01-03']);
      expect(slot!.toUtc(), DateTime.utc(2027, 1, 3, 6));
      expect(await firstSlot(now, (_) async => []), isNull);
      await expectLater(firstSlot(now, (_) async => null), throwsStateError);
      await expectLater(
        firstSlot(now, (_) async => throw Exception()),
        throwsException,
      );
    },
  );
  for (final locale in AppLocalizations.supportedLocales) {
    testWidgets(
      'repeat, changed price and slot conflict on 320px ${locale.languageCode}',
      (tester) async {
        tester.view.physicalSize = const Size(320, 760);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final slot = DateTime.now().toUtc().add(const Duration(hours: 2));
        var taken = false;
        var reads = 0;
        var submits = 0;
        final client = (await tester.runAsync(() async {
          final client = SupabaseClient(
            'https://example.test',
            'test-key',
            httpClient: MockClient((req) async {
              final times = req.url.path.endsWith('/available_visit_times');
              if (times) reads++;
              return http.Response(
                jsonEncode(
                  times
                      ? [
                          slot
                              .add(Duration(minutes: taken ? 30 : 0))
                              .toIso8601String(),
                        ]
                      : [
                          {...standard, 'price_suv': 150},
                        ],
                ),
                200,
                headers: {'content-type': 'application/json'},
                request: req,
              );
            }),
          );
          await Future<void>.delayed(const Duration(milliseconds: 150));
          return client;
        }))!;
        addTearDown(() async {
          await tester.runAsync(client.dispose);
        });
        final l = AppLocalizations(locale);
        await tester.pumpWidget(
          MaterialApp(
            locale: locale,
            localizationsDelegates: const [
              AppLocalizations.delegate,
              ...GlobalMaterialLocalizations.delegates,
            ],
            supportedLocales: AppLocalizations.supportedLocales,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: const TextScaler.linear(1.3)),
              child: child!,
            ),
            home: BookAppointmentPage(
              client: client,
              wash: wash,
              previous: previous,
              services: const [standard],
              recentTickets: const [],
              user: User(
                id: 'test',
                appMetadata: const {},
                userMetadata: const {'full_name': 'Demo'},
                aud: 'authenticated',
                createdAt: '2027-01-01T00:00:00Z',
              ),
              onSubmit: (draft, id) async {
                expect(draft.price, 120);
                submits++;
                taken = true;
                throw StateError('VISIT_UNAVAILABLE');
              },
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('₺96.00'), findsWidgets);
        expect(find.textContaining('₺12.00'), findsNothing);
        final choice = find.text(shortDate(slot));
        expect(
          choice,
          findsOneWidget,
          reason:
              'reads=$reads ${tester.widgetList<Text>(find.byType(Text)).map((v) => v.data).toList()}',
        );
        await tester.ensureVisible(choice);
        await tester.pumpAndSettle();
        await tester.tap(choice);
        await tester.pumpAndSettle();
        final confirm = find.text(l.text('book'));
        tester.view.viewInsets = const FakeViewPadding(bottom: 320);
        await tester.pumpAndSettle();
        expect(confirm.hitTestable(), findsOneWidget);
        expect(
          tester
              .getSize(find.byKey(const ValueKey('booking-primary-action')))
              .height,
          greaterThanOrEqualTo(48),
        );
        tester.view.resetViewInsets();
        await tester.pumpAndSettle();
        await tester.tap(confirm);
        await tester.pumpAndSettle();
        expect(submits, 0);
        expect(find.textContaining('₺120.00'), findsWidgets);
        expect(find.text(l.bookingText('changed')), findsWidgets);
        await tester.pump(const Duration(seconds: 5));
        await tester.pumpAndSettle();
        await tester.tap(confirm);
        await tester.pumpAndSettle();
        expect(submits, 1);
        expect(reads, greaterThanOrEqualTo(2));
        expect(find.text(l.text('slot_taken')), findsWidgets);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }
}
