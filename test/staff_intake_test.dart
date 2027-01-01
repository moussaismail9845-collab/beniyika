import 'dart:convert';
import 'dart:ui' show Size;

import 'package:beniyika/app_localizations.dart';
import 'package:beniyika/owner_dashboard.dart';
import 'package:beniyika/oto_theme.dart';
import 'package:flutter_localizations/flutter_localizations.dart' as fl;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart' as ui;
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  for (final locale in AppLocalizations.supportedLocales) {
    testWidgets(
      'staff intake, prefix and current offer at 320px ${locale.languageCode}',
      (tester) async {
        tester.view.physicalSize = const Size(320, 710);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        const wash = 'fixture';
        final client = (await tester.runAsync(
          () async => SupabaseClient(
            'https://intake.invalid',
            'fixture',
            authOptions: const AuthClientOptions(autoRefreshToken: false),
            httpClient: MockClient((r) async {
              Object data;
              if (r.url.path.endsWith('wash_services')) {
                data = [
                  {
                    'name': 'Premium wash',
                    'price': 125,
                    'price_suv': 200,
                    'discount_percent': 20,
                  },
                ];
              } else {
                expect(r.url.path, endsWith('rpc/lookup_vehicle'));
                final body = jsonDecode(r.body);
                expect(body['p_wash_id'], wash);
                data = body['p_plate'] == '34'
                    ? {
                        'active': false,
                        'suggestions': ['34 ABC-123'],
                      }
                    : {
                        'active': false,
                        'vehicle': {
                          'plate_number': '34 ABC-123',
                          'last_size': 'suv',
                          'last_service': 'Premium wash',
                          'customer_name': 'Ada',
                        },
                      };
              }
              return http.Response(
                jsonEncode(data),
                200,
                request: r,
                headers: {'content-type': 'application/json'},
              );
            }),
          ),
        ))!;
        await tester.pumpWidget(
          ui.MaterialApp(
            locale: locale,
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: const [
              AppLocalizations.delegate,
              ...ui.GlobalMaterialLocalizations.delegates,
              fl.GlobalWidgetsLocalizations.delegate,
            ],
            theme: buildOtoWashTheme(
              'Cairo',
              light: locale.languageCode == 'ar',
            ),
            home: ui.Builder(
              builder: (ctx) => ui.MediaQuery(
                data: ui.MediaQuery.of(ctx)
                    .copyWith(textScaler: ui.TextScaler.linear(1.3)),
                child: AddVehicleSheet(
                  client: client,
                  wash: const {'id': wash},
                  canEditPrice: false,
                  onCreated: () {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final plate = find.byKey(const ui.ValueKey('owner_walkin_plate'));
        final price = find.byKey(const ui.ValueKey('owner_walkin_price'));
        final field = tester.widget<ui.TextField>(
          find.descendant(of: plate, matching: find.byType(ui.TextField)),
        );
        expect(field.textDirection, ui.TextDirection.ltr);
        await tester.enterText(plate, '34');
        await tester.pump(const Duration(milliseconds: 210));
        await tester.pumpAndSettle();
        await tester.tap(find.text('34 ABC-123'));
        await tester.pumpAndSettle();
        expect(
          tester.widget<ui.TextFormField>(price).controller!.text,
          '160.00',
        );
        expect(
          tester
              .widget<ui.TextField>(
                find.descendant(of: price, matching: find.byType(ui.TextField)),
              )
              .readOnly,
          isTrue,
        );
        expect(find.text('Ada'), findsOneWidget);
        await tester.enterText(plate, '3');
        await tester.pumpAndSettle();
        expect(
          tester.widget<ui.TextFormField>(price).controller!.text,
          isEmpty,
        );
        expect(find.text('Ada'), findsNothing);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const ui.SizedBox());
        await tester.runAsync(client.dispose);
      },
    );
  }
}
