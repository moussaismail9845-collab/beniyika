import 'package:beniyika/dashboard_common.dart';

import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:beniyika/app_localizations.dart';
import 'package:beniyika/owner_dashboard.dart';
import 'package:beniyika/owner_excel.dart';
import 'package:beniyika/plate_reader.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('shared links contain only a wash id and never session parameters', () {
    const id = '00000000-0000-0000-0000-000000000011';
    final url = washBookingLink(
      Uri.parse('https://example.invalid/beniyika/?track=abc#access_token=xyz'),
      id,
    );
    expect(url.toString(), 'https://example.invalid/beniyika/?wash=$id');
    expect(linkedWashId(url), id);
    expect(
      linkedWashId(Uri.parse('https://example.invalid/?wash=oops')),
      isNull,
    );
  });
  test('camera plates require valid province and conventional layout', () {
    expect(cameraPlateCandidate('TR34ABC123'), '34 ABC 123');
    expect(cameraPlateCandidate('06 a-1234'), '06 A 1234');
    for (final invalid in [
      '00AB123',
      '82ABC123',
      '06ABCD1234',
      '34A',
      '34ABC123 06A1234',
      '',
    ]) {
      expect(cameraPlateCandidate(invalid), isNull);
    }
  });
  test(
    'cash is summed in kurus and unpaid cash does not count as received',
    () {
      final d = DateTime.utc(2027);
      final report = CashReportSummary.fromRows(
        tickets: [
          for (final p in [0.10, 0.20])
            {
              'completed_at': d,
              'payment_method': 'cash',
              'payment_status': 'paid',
              'price': p,
            },
          {
            'completed_at': d,
            'payment_method': 'cash',
            'payment_status': 'unpaid',
            'price': 30,
          },
        ],
        expenses: [
          {'amount': 0.10, 'created_at': d},
        ],
        start: d,
        end: d.add(const Duration(days: 1)),
      );
      expect(report.cash, 0.30);
      expect(report.sales, 30.30);
      expect(report.net, 0.20);
    },
  );
  for (final locale in AppLocalizations.supportedLocales) {
    test('intake labels and XLSX data for ${locale.languageCode}', () {
      final l = AppLocalizations(locale);
      for (final key in [
        'scan_plate',
        'check_plate',
        'last_service',
        'this_week',
        'excel_private',
        'estimated_ready',
        'excel_method',
        'excel_paid',
        'excel_unpaid',
        'excel_settlement',
      ]) {
        expect(l.text(key), isNot(key));
      }
      final data = ownerWorkbook(
        l,
        [
          {
            'customer_name': '=1+1 & <test>',
            'customer_phone': '05320001234',
            'total_debt': 250.55,
          },
        ],
        [],
        [],
      );
      final a = ZipDecoder().decodeBytes(data, verify: true);
      final xml = utf8.decode(
        a.findFile('xl/worksheets/sheet1.xml')!.content as List<int>,
      );
      expect(xml, contains('05320001234'));
      expect(xml, contains('=1+1 &amp; &lt;test&gt;'));
      expect(xml, isNot(contains('<f>')));
      expect(xml, contains('<v>250.55</v>'));
      expect(a.files.length, 7);
    });
  }
}
