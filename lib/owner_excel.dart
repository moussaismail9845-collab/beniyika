import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import 'app_localizations.dart';
import 'dashboard_common.dart';

export 'owner_excel_stub.dart'
    if (dart.library.js_interop) 'owner_excel_web.dart';

const _office =
    'http://schemas.openxmlformats.org/officeDocument/2006/relationships';
const _sheet = 'http://schemas.openxmlformats.org/spreadsheetml/2006/main';
const _rels = 'http://schemas.openxmlformats.org/package/2006/relationships';

// Write strings as inline text (never formulas), even for values beginning
// with =, +, @ or -. This also preserves phone/plate leading zeros.
String _text(Object? value) => const HtmlEscape().convert(
  (value?.toString() ?? '').replaceAll(
    RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F\uFFFE\uFFFF]'),
    '',
  ),
);

String _timestamp(Object? value) {
  final instant = dateTime(value);
  if (instant == null) return '';
  return instant
      .toUtc()
      .add(const Duration(hours: 3))
      .toIso8601String()
      .substring(0, 19)
      .replaceFirst('T', ' ');
}

String _table(Iterable<List<Object?>> rows, bool rtl) {
  final xml = StringBuffer(
    '<worksheet xmlns="$_sheet"><sheetViews><sheetView workbookViewId="0" rightToLeft="${rtl ? 1 : 0}"><pane ySplit="1" topLeftCell="A2" activePane="bottomLeft" state="frozen"/></sheetView></sheetViews><cols><col min="1" max="9" width="23" customWidth="1"/></cols><sheetData>',
  );
  var n = 0;
  for (final row in rows) {
    xml.write('<row r="${++n}">');
    for (var i = 0; i < row.length; i++) {
      final address = '${String.fromCharCode(65 + i)}$n';
      final value = row[i];
      xml.write(
        value is num && value.isFinite
            ? '<c r="$address"><v>$value</v></c>'
            : '<c r="$address" t="inlineStr"><is><t xml:space="preserve">${_text(value)}</t></is></c>',
      );
    }
    xml.write('</row>');
  }
  return (xml..write('</sheetData></worksheet>')).toString();
}

Uint8List ownerWorkbook(
  AppLocalizations locale,
  List<Map<String, dynamic>> vehicles,
  List<Map<String, dynamic>> tickets,
  List<Map<String, dynamic>> expenses,
) {
  final archive = Archive();
  void add(String path, String xml) {
    final bytes = utf8.encode(xml);
    archive.addFile(ArchiveFile(path, bytes.length, bytes));
  }

  final t = locale.text;
  final titles = [t('directory'), t('washed_cars'), t('expenses')];
  final rtl = locale.locale.languageCode == 'ar';
  add(
    '[Content_Types].xml',
    '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>${[1, 2, 3].map((i) => '<Override PartName="/xl/worksheets/sheet$i.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>').join()}</Types>',
  );
  add(
    '_rels/.rels',
    '<Relationships xmlns="$_rels"><Relationship Id="rId1" Type="$_office/officeDocument" Target="xl/workbook.xml"/></Relationships>',
  );
  add(
    'xl/workbook.xml',
    '<workbook xmlns="$_sheet" xmlns:r="$_office"><sheets>${[1, 2, 3].map((i) => '<sheet name="${_text(titles[i - 1])}" sheetId="$i" r:id="rId$i"/>').join()}</sheets></workbook>',
  );
  add(
    'xl/_rels/workbook.xml.rels',
    '<Relationships xmlns="$_rels">${[1, 2, 3].map((i) => '<Relationship Id="rId$i" Type="$_office/worksheet" Target="worksheets/sheet$i.xml"/>').join()}</Relationships>',
  );
  add(
    'xl/worksheets/sheet1.xml',
    _table([
      [
        t('plate_number'),
        t('customer'),
        t('phone'),
        t('car_brand_model'),
        t('unpaid_debt'),
      ],
      for (final v in vehicles)
        [
          v['plate_number'],
          v['customer_name'],
          v['customer_phone']?.toString(),
          [v['car_brand'], v['car_model']].whereType<String>().join(' '),
          v['total_debt'],
        ],
    ], rtl),
  );
  add(
    'xl/worksheets/sheet2.xml',
    _table([
      [
        "${t('washed_cars')} (UTC+3)",
        t('plate_number'),
        t('service_name'),
        "${t('price')} (TRY)",
        t('excel_method'),
        t('status_label').replaceAll('{status}', ''),
        "${t('excel_settlement')} (UTC+3)",
      ],
      for (final v in tickets)
        [
          _timestamp(v['completed_at'] ?? v['created_at']),
          v['plate_number'],
          ticketServiceLabel(v),
          v['price'],
          paymentMethodLabel(locale, v['payment_method']),
          switch (v['payment_status']) {
            'paid' => t('excel_paid'),
            'unpaid' => t('excel_unpaid'),
            _ => '—',
          },
          _timestamp(v['debt_collected_at']),
        ],
    ], rtl),
  );
  add(
    'xl/worksheets/sheet3.xml',
    _table([
      ['UTC+3', t('expense'), "${t('amount')} (TRY)"],
      for (final v in expenses)
        [_timestamp(v['created_at']), v['title'], v['amount']],
    ], rtl),
  );
  return Uint8List.fromList(ZipEncoder().encode(archive)!);
}
