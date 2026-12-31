import 'package:beniyika/customer_dashboard.dart';
import 'package:beniyika/app_localizations.dart';
import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';
import 'package:geocoding/geocoding.dart';

void main() {
  test('web skips unsupported native reverse geocoding', () async {
    var called = false;
    final city = await customerCityFromCoordinates(
      latitude: 37.0662,
      longitude: 37.3833,
      supportsReverseGeocoding: false,
      reverseGeocode: (_, _) async {
        called = true;
        throw StateError('native geocoding not available');
      },
    );
    expect(city, isNull);
    expect(called, isFalse);
  });

  test('native geocoding trims locality, falls back to district', () async {
    final city = await customerCityFromCoordinates(
      latitude: 37.0662,
      longitude: 37.3833,
      supportsReverseGeocoding: true,
      reverseGeocode: (_, _) async => [
        const Placemark(
          locality: ' Gaziantep ',
          subAdministrativeArea: 'Other',
        ),
      ],
    );
    expect(city, 'Gaziantep');
    final district = await customerCityFromCoordinates(
      latitude: 37.0662,
      longitude: 37.3833,
      supportsReverseGeocoding: true,
      reverseGeocode: (_, _) async => [
        const Placemark(locality: ' ', subAdministrativeArea: ' Şahinbey '),
      ],
    );
    expect(district, 'Şahinbey');
  });

  test('native reverse lookup failure permits GPS-only fallback', () async {
    final city = await customerCityFromCoordinates(
      latitude: 37.0662,
      longitude: 37.3833,
      supportsReverseGeocoding: true,
      reverseGeocode: (_, _) async => throw StateError('lookup failed'),
    );
    expect(city, isNull);
  });

  test('location refresh failure has a translation for every locale', () {
    const english = AppLocalizations(Locale('en'));
    for (final locale in AppLocalizations.supportedLocales) {
      final label = AppLocalizations(locale).text('location_update_failed');
      expect(label, isNot('location_update_failed'));
      if (locale.languageCode != 'en') {
        expect(label, isNot(english.text('location_update_failed')));
      }
    }
  });
}
