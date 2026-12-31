import 'dart:convert';
import 'dart:ui' show Size;

import 'package:beniyika/admin_dashboard.dart';
import 'package:beniyika/app_language.dart';
import 'package:beniyika/app_localizations.dart';
import 'package:beniyika/dashboard_common.dart';
import 'package:beniyika/oto_theme.dart';
import 'package:flutter/foundation.dart' show FlutterError, debugPrint;
import 'package:flutter_localizations/flutter_localizations.dart' as fl;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart' as ui;
import 'package:supabase_flutter/supabase_flutter.dart';

// Audit-only local fixtures. No production account, session, or network.
// All database-looking requests use a MockClient and mutate only these maps.
class _AdminFixture {
  final List<Map<String, dynamic>> washes = [
    {
      'id': '11111111-1111-4111-8111-111111111111',
      'name': 'North Shine Oto Wash',
      'city': 'Gaziantep',
      'phone': '+90 532 111 22 33',
      'logo_url': null,
      'is_open': true,
      'subscription_status': 'active',
      'subscription_plan': 'monthly',
      'trial_ends_at': null,
      'is_active': true,
    },
    {
      'id': '22222222-2222-4222-8222-222222222222',
      'name': 'Garden Trial Wash',
      'city': 'Kilis',
      'phone': '+90 532 222 33 44',
      'logo_url': null,
      'is_open': true,
      'subscription_status': 'trial',
      'subscription_plan': 'trial',
      'trial_ends_at': DateTime.now().toUtc().add(const Duration(days: 2, hours: 2)).toIso8601String(),
      'is_active': true,
    },
    {
      'id': '33333333-3333-4333-8333-333333333333',
      'name': 'Archived Test Wash',
      'city': 'Ankara',
      'phone': '+90 532 333 44 55',
      'logo_url': null,
      'is_open': false,
      'subscription_status': 'active',
      'subscription_plan': 'annual',
      'trial_ends_at': null,
      'is_active': false,
    },
    {
      'id': '44444444-4444-4444-8444-444444444444',
      'name': 'Expired Test Wash',
      'city': 'Bursa',
      'phone': '+90 532 444 55 66',
      'logo_url': null,
      'is_open': false,
      'subscription_status': 'expired',
      'subscription_plan': 'monthly',
      'trial_ends_at': DateTime.now().toUtc().subtract(const Duration(days: 3)).toIso8601String(),
      'is_active': false,
    },
  ];
  final List<Map<String, dynamic>> complaints = [
    {
      'id': '55555555-5555-4555-8555-555555555555',
      'wash_id': '11111111-1111-4111-8111-111111111111',
      'subject': 'Fixture complaint',
      'message': 'Synthetic customer concern',
      'status': 'open',
      'created_at': '2026-12-30T10:00:00Z',
    },
  ];
  final List<Map<String, dynamic>> washUpdates = [];
  final List<Map<String, dynamic>> complaintUpdates = [];
  final List<Map<String, dynamic>> managementCalls = [];
  final List<String> unexpected = [];
  final List<String> reads = [];

  http.Response _json(http.Request request, Object? data, [int status = 200]) =>
      http.Response(jsonEncode(data), status, request: request,
        headers: const {'content-type': 'application/json'});

  Future<http.Response> call(http.Request request) async {
    if (request.url.host != 'example.test') {
      throw StateError('Unexpected host: ${request.url.host}');
    }
    final path = request.url.path;
    if (path.endsWith('/rpc/get_admin_washes_with_activity')) {
      reads.add('washes');
      return _json(request, washes);
    }
    if (request.method == 'GET' && path.endsWith('/wash_complaints')) {
      reads.add('complaints');
      return _json(request, complaints);
    }
    if (request.method == 'PATCH' && path.endsWith('/washes')) {
      final id = request.url.queryParameters['id']?.replaceFirst('eq.', '');
      final row = washes.singleWhere((w) => w['id'] == id);
      final changes = jsonDecode(request.body) as Map<String, dynamic>;
      washUpdates.add({'id': id, ...changes});
      row.addAll(changes);
      return _json(request, {'id': id});
    }
    if (request.method == 'PATCH' && path.endsWith('/wash_complaints')) {
      final id = request.url.queryParameters['id']?.replaceFirst('eq.', '');
      final row = complaints.singleWhere((w) => w['id'] == id);
      final changes = jsonDecode(request.body) as Map<String, dynamic>;
      complaintUpdates.add({'id': id, ...changes});
      row.addAll(changes);
      return _json(request, []);
    }
    if (path.endsWith('/rpc/admin_manage_wash')) {
      final args = jsonDecode(request.body) as Map<String, dynamic>;
      managementCalls.add(args);
      final row = washes.singleWhere((w) => w['id'] == args['p_wash_id']);
      if (row['name'] != args['p_expected_name']) return _json(request, 'changed');
      if (args['p_action'] == 'archive') {
        row['is_active'] = false;
        row['is_open'] = false;
        return _json(request, 'archived');
      }
      if (args['p_action'] == 'restore') {
        row['is_active'] = true;
        return _json(request, 'restored');
      }
      // Even this fake endpoint will never delete a record in this audit.
      return _json(request, 'related_records');
    }
    unexpected.add('${request.method} $path');
    return _json(request, {'code': 'AUDIT', 'message': 'Unexpected fixture request'}, 400);
  }
}

Future<void> _mount(
  WidgetTester tester, _AdminFixture fixture, {
  required double width, required ui.Locale locale,
}) async {
  tester.view.physicalSize = Size(width, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final previousLocale = selectedAppLocale.value;
  addTearDown(() => selectedAppLocale.value = previousLocale);
  final client = (await tester.runAsync(() async {
    final result = SupabaseClient('https://example.test', 'test-key',
      httpClient: MockClient(fixture.call));
    await Future<void>.delayed(const Duration(milliseconds: 100));
    return result;
  }))!;
  addTearDown(() async { await tester.runAsync(client.dispose); });
  final user = User(id: '00000000-0000-4000-8000-000000000001',
    appMetadata: const {}, userMetadata: const {'role': 'admin', 'country_code': 'TR'},
    aud: 'authenticated', createdAt: '2026-12-01T00:00:00Z');
  final handler = FlutterError.onError;
  FlutterError.onError = (details) {
    if (details.toString().contains('overflowed')) debugPrint('AUDIT_RENDER: $details');
    handler?.call(details);
  };
  addTearDown(() => FlutterError.onError = handler);
  await tester.pumpWidget(ui.MaterialApp(
    locale: locale,
    theme: buildOtoWashTheme(locale.languageCode == 'ar' ? 'Cairo' : 'Montserrat'),
    localizationsDelegates: const [
      AppLocalizations.delegate,
      ...ui.GlobalMaterialLocalizations.delegates,
      fl.GlobalWidgetsLocalizations.delegate,
    ],
    supportedLocales: AppLocalizations.supportedLocales,
    home: AdminDashboard(client: client, user: user),
  ));
  await tester.pumpAndSettle();
}

Finder _search(AppLocalizations l10n) => find.byWidgetPredicate(
  (w) => w is ui.TextField && w.decoration?.hintText == l10n.text('search_admin_washes'),
);

Finder _scrollable() => find.descendant(
  of: find.byType(ui.ListView), matching: find.byType(ui.Scrollable),
).first;

Future<void> _reveal(WidgetTester tester, Finder finder, {double delta = 150}) async {
  if (finder.evaluate().isEmpty) {
    await tester.scrollUntilVisible(finder, delta, scrollable: _scrollable());
  }
  await tester.ensureVisible(finder.first);
  await tester.pumpAndSettle();
}

Future<void> _searchFor(WidgetTester tester, AppLocalizations l10n, String value) async {
  final field = _search(l10n);
  await _reveal(tester, field, delta: -150);
  await tester.enterText(field, value);
  await tester.pumpAndSettle();
}

Future<void> _shutdown(WidgetTester tester, _AdminFixture fixture) async {
  expect(fixture.unexpected, isEmpty);
  await tester.pumpWidget(const ui.SizedBox.shrink());
  expect(tester.takeException(), isNull);
}

void main() {
  for (final layout in [(320.0, const ui.Locale('ar')), (360.0, const ui.Locale('tr'))]) {
    testWidgets('AUDIT practical admin phone layout ${layout.$1} ${layout.$2.languageCode}', (tester) async {
      final fixture = _AdminFixture();
      await _mount(tester, fixture, width: layout.$1, locale: layout.$2);
      final heading = find.text('North Shine Oto Wash');
      await _reveal(tester, heading);
      final nameRect = tester.getRect(heading);
      debugPrint('AUDIT_LAYOUT locale=${layout.$2.languageCode} width=${layout.$1} wash-name width=${nameRect.width.toStringAsFixed(1)} height=${nameRect.height.toStringAsFixed(1)}');
      // A one-character-wide name column is unreadable even without a RenderFlex exception.
      expect(nameRect.width, greaterThanOrEqualTo(80), reason: 'Wash identity needs readable horizontal space at phone width.');
      expect(nameRect.left, greaterThanOrEqualTo(0));
      expect(nameRect.right, lessThanOrEqualTo(layout.$1 + .1));
      expect(fixture.reads, containsAll(['washes', 'complaints']));
      expect(fixture.washUpdates, isEmpty);
      expect(fixture.managementCalls, isEmpty);
      await _shutdown(tester, fixture);
    }, timeout: const Timeout(Duration(minutes: 2)));
  }

  testWidgets('AUDIT actual admin search, active filter, subscription and guarded wash actions', (tester) async {
    const locale = ui.Locale('ar');
    const l10n = AppLocalizations(locale);
    final fixture = _AdminFixture();
    await _mount(tester, fixture, width: 414, locale: locale);
    final activeChip = find.widgetWithText(ui.ChoiceChip, l10n.text('active'));
    await _reveal(tester, activeChip);
    await tester.tap(activeChip);
    await tester.pumpAndSettle();
    final archived = find.text('Archived Test Wash');
    await _reveal(tester, archived);
    expect(archived, findsOneWidget);
    debugPrint('AUDIT_OBSERVED Archived wash appears under active subscription filter.');
    await _searchFor(tester, l10n, 'North');
    final heading = find.text('North Shine Oto Wash');
    await _reveal(tester, heading);
    expect(heading, findsOneWidget);
    expect(archived, findsNothing);
    final activation = find.byType(ui.Switch);
    expect(activation, findsOneWidget);
    await _reveal(tester, activation);
    await tester.tap(activation);
    await tester.pumpAndSettle();
    expect(fixture.washUpdates.last['is_open'], isFalse);
    final plan = find.byWidgetPredicate((w) => w is ui.DropdownButton<String> && w.value == 'monthly');
    await _reveal(tester, plan);
    await tester.tap(plan);
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.text('annual')).last);
    await tester.pumpAndSettle();
    expect(fixture.washUpdates.last['subscription_plan'], 'annual');

    final deletion = find.text(l10n.text('wash_delete_action'));
    await _reveal(tester, deletion);
    await tester.tap(deletion);
    await tester.pumpAndSettle();
    expect(find.textContaining('North Shine Oto Wash'), findsWidgets);
    await tester.tap(find.widgetWithText(ui.TextButton, l10n.text('wash_action_cancel')));
    await tester.pumpAndSettle();
    expect(fixture.managementCalls, isEmpty);

    final archive = find.text(l10n.text('wash_archive_action'));
    await _reveal(tester, archive);
    await tester.tap(archive);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ui.FilledButton, l10n.text('wash_archive_action')));
    await tester.pumpAndSettle();
    expect(fixture.managementCalls.single['p_expected_name'], 'North Shine Oto Wash');
    expect(fixture.managementCalls.single['p_action'], 'archive');
    final restore = find.text(l10n.text('wash_restore_action'));
    await _reveal(tester, restore);
    expect(restore, findsOneWidget);
    expect(fixture.washes.first['is_active'], isFalse);
    expect(fixture.washes.first['is_open'], isFalse);
    debugPrint('AUDIT_WORKFLOW activation+plan updated in fake API; delete cancel produced no request; archive produced one named RPC; restore appears while active filter remains.');

    final subscription = find.byWidgetPredicate((w) => w is ui.DropdownButton<String> && w.value == 'active');
    await _reveal(tester, subscription);
    await tester.tap(subscription);
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.text('trial')).last);
    await tester.pumpAndSettle();
    expect(fixture.washUpdates.last['subscription_status'], 'trial');
    expect(fixture.washUpdates.last['is_active'], isTrue);
    expect(fixture.washUpdates.last['trial_ends_at'], isNotNull);
    debugPrint('AUDIT_OBSERVED archived wash reactivated by selecting trial without explicit Restore RPC in fake backend.');
    expect(fixture.managementCalls, hasLength(1));
    await _shutdown(tester, fixture);
  }, timeout: const Timeout(Duration(minutes: 2)));

  testWidgets('AUDIT actual admin complaint resolution on Turkish phone', (tester) async {
    const locale = ui.Locale('tr');
    const l10n = AppLocalizations(locale);
    final fixture = _AdminFixture();
    await _mount(tester, fixture, width: 414, locale: locale);
    final complaintsTab = find.text(l10n.text('complaints'));
    await _reveal(tester, complaintsTab);
    await tester.tap(complaintsTab);
    await tester.pumpAndSettle();
    final complaint = find.text('Fixture complaint');
    await _reveal(tester, complaint);
    expect(complaint, findsOneWidget);
    final resolve = find.text(l10n.text('resolve'));
    await _reveal(tester, resolve);
    await tester.tap(resolve);
    await tester.pumpAndSettle();
    expect(fixture.complaintUpdates.single['status'], 'resolved');
    debugPrint('AUDIT_COMPLAINT mock PATCH resolved; resolved indicator count=${find.text(l10n.text('resolved')).evaluate().length}');
    expect(find.text(l10n.text('resolved')), findsOneWidget);
    await _shutdown(tester, fixture);
  }, timeout: const Timeout(Duration(minutes: 2)));

  testWidgets('AUDIT actual admin account settings on Turkish phone', (tester) async {
    const locale = ui.Locale('tr');
    const l10n = AppLocalizations(locale);
    final fixture = _AdminFixture();
    await _mount(tester, fixture, width: 414, locale: locale);
    await tester.tap(find.byKey(const ui.ValueKey('account-settings-action')));
    await tester.pumpAndSettle();
    expect(find.byType(AccountSettingsPanel), findsOneWidget);
    for (final key in ['language','change_password','sign_out']) {
      expect(find.text(l10n.text(key)), findsOneWidget);
    }
    await tester.tap(find.text(l10n.text('language')));
    await tester.pumpAndSettle();
    final arabic = find.text(AppLocalizations.languageNames['ar']!);
    expect(arabic, findsOneWidget);
    await tester.tap(arabic);
    await tester.pumpAndSettle();
    expect(selectedAppLocale.value, const ui.Locale('ar'));
    // Fixed locale in this harness allows testing the callback without rebooting app/auth.
    await tester.tap(find.text(l10n.text('change_password')));
    await tester.pumpAndSettle();
    expect(find.byType(ui.TextFormField), findsWidgets);
    await tester.tap(find.widgetWithText(ui.TextButton, l10n.text('cancel')));
    await tester.pumpAndSettle();
    expect(find.byType(AccountSettingsPanel), findsOneWidget);
    tester.state<ui.NavigatorState>(find.byType(ui.Navigator).first).pop();
    await tester.pumpAndSettle();
    expect(fixture.washUpdates, isEmpty);
    expect(fixture.managementCalls, isEmpty);
    debugPrint('AUDIT_WORKFLOW settings language callback and password cancel completed; no auth requests.');
    await _shutdown(tester, fixture);
  }, timeout: const Timeout(Duration(minutes: 2)));
}
