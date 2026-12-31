import 'dart:async';

import 'package:beniyika/owner_offline_queue.dart';
import 'package:beniyika/owner_offline_localizations.dart';
import 'package:beniyika/app_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:beniyika/owner_dashboard.dart' show AddVehicleSheet;
import 'package:material_ui/material_ui.dart' as ui;
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'dart:ui' show Size, Locale;

import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

OwnerQueuedVehicle vehicle(
  String id, {
  String plate = '27ABC123',
  String wash = 'wash-a',
}) => OwnerQueuedVehicle(
  payload: {
    'client_request_id': id,
    'wash_id': wash,
    'customer_id': null,
    'plate_number': plate,
    'car_size': 'sedan',
    'car_info': 'Toyota Corolla',
    'service_name': 'Inside and outside',
    'price': 250.0,
    'status': 'waiting',
    'is_appointment': false,
    'created_at': '2026-12-31T12:00:00Z',
    'customer_name': 'Example',
  },
  queuedAt: DateTime.utc(2026, 12, 31, 12),
);

class FakeRemote implements OwnerQueueRemote {
  bool online = true;
  bool ownerAuthorized = true;
  bool loseReply = false;
  bool duplicateRace = false;
  bool refuse = false;
  Completer<bool>? pendingAuthorization;
  final Set<String> active = {};
  final Map<String, OwnerQueuedVehicle> saved = {};
  int attempts = 0;

  void connected() {
    if (!online) throw TimeoutException('offline');
  }

  @override
  Future<bool> authorize() async {
    connected();
    if (pendingAuthorization != null) return pendingAuthorization!.future;
    return ownerAuthorized;
  }

  @override
  Future<bool> alreadySaved(OwnerQueuedVehicle vehicle) async {
    connected();
    return saved.containsKey(vehicle.id);
  }

  @override
  Future<bool> activePlateExists(OwnerQueuedVehicle vehicle) async {
    connected();
    return active.contains(vehicle.plate);
  }

  @override
  Future<void> insert(OwnerQueuedVehicle vehicle) async {
    connected();
    attempts++;
    if (refuse) {
      throw const PostgrestException(message: 'denied', code: '42501');
    }
    if (duplicateRace) {
      active.add(vehicle.plate);
      throw const PostgrestException(message: 'duplicate', code: '23505');
    }
    if (saved.containsKey(vehicle.id) || active.contains(vehicle.plate)) {
      throw const PostgrestException(message: 'duplicate', code: '23505');
    }
    saved[vehicle.id] = vehicle;
    active.add(vehicle.plate);
    if (loseReply) throw TimeoutException('server saved but response lost');
  }
}

Future<void> idle(OwnerOfflineQueue queue) async {
  for (var attempt = 0; queue.syncing && attempt < 100; attempt++) {
    await Future<void>.delayed(Duration.zero);
  }
  expect(queue.syncing, isFalse);
}

void main() {
  late PreferencesOwnerQueueStore store;
  late FakeRemote remote;
  late OwnerOfflineQueue queue;
  late bool current;

  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    store = PreferencesOwnerQueueStore(ownerId: 'owner-a', washId: 'wash-a');
    remote = FakeRemote();
    current = true;
    queue = OwnerOfflineQueue(
      store: store,
      remote: remote,
      isCurrent: () => current,
    );
  });

  tearDown(() async {
    await idle(queue);
    queue.dispose();
  });

  test(
    'offline save persists through a new queue and syncs on reconnect',
    () async {
      remote.online = false;
      final first = vehicle('req-1');
      await queue.enqueue(first);
      await idle(queue);
      expect(remote.attempts, 0);
      expect(queue.connectionUnavailable, isTrue);
      expect((await store.read()).single.id, 'req-1');
      queue.dispose();
      queue = OwnerOfflineQueue(
        store: PreferencesOwnerQueueStore(ownerId: 'owner-a', washId: 'wash-a'),
        remote: remote,
        isCurrent: () => current,
      );
      remote.online = true;
      await queue.sync();
      expect(remote.saved.keys, ['req-1']);
      expect(remote.saved['req-1']!.queuedAt, first.queuedAt);
      expect(
        remote.saved['req-1']!.payload['created_at'],
        '2026-12-31T12:00:00Z',
      );
      expect(
        remote.saved['req-1']!.payload['service_name'],
        'Inside and outside',
      );
      expect(remote.saved['req-1']!.payload['price'], 250.0);
      expect(await store.read(), isEmpty);
      expect(queue.items, isEmpty);
    },
  );

  test('lost response is reconciled without duplicate insert', () async {
    remote.loseReply = true;
    await queue.enqueue(vehicle('req-2'));
    await idle(queue);
    expect(remote.attempts, 1);
    expect((await store.read()).single.id, 'req-2');
    await queue.sync();
    expect(remote.attempts, 1);
    expect(remote.saved.keys, ['req-2']);
    expect(await store.read(), isEmpty);
  });

  test('duplicate active plate is preserved and clearly rejected', () async {
    remote.active.add('27ABC123');
    await queue.enqueue(vehicle('req-3'));
    await idle(queue);
    expect(remote.attempts, 0);
    final pending = (await store.read()).single;
    expect(pending.failure, QueueFailure.duplicatePlate);
    remote.active.clear();
    await queue.sync(); // no automatic retry of confirmed local conflicts
    expect(remote.attempts, 0);
    await queue.retry(pending);
    expect(remote.attempts, 1);
    expect(await store.read(), isEmpty);
  });

  test('active plate racing the insert becomes a visible conflict', () async {
    remote.duplicateRace = true;
    await queue.enqueue(vehicle('req-4'));
    await idle(queue);
    expect(remote.attempts, 1);
    expect((await store.read()).single.failure, QueueFailure.duplicatePlate);
  });

  test('rejecting a request retains it until user discards it', () async {
    remote.refuse = true;
    await queue.enqueue(vehicle('req-5'));
    await idle(queue);
    final pending = (await store.read()).single;
    expect(pending.failure, QueueFailure.rejected);
    await queue.discardRejected(pending);
    expect(await store.read(), isEmpty);
  });

  test('same plate cannot be added twice while offline', () async {
    remote.online = false;
    await queue.enqueue(vehicle('req-6'));
    await idle(queue);
    await expectLater(
      queue.enqueue(vehicle('req-7')),
      throwsA(isA<OwnerQueueDuplicate>()),
    );
    expect((await store.read()).length, 1);
  });

  test(
    'scope isolates another owner and wash; access revoked pauses writes',
    () async {
      remote.online = false;
      await queue.enqueue(vehicle('req-8'));
      await idle(queue);
      final otherOwner = PreferencesOwnerQueueStore(
        ownerId: 'owner-b',
        washId: 'wash-a',
      );
      final otherWash = PreferencesOwnerQueueStore(
        ownerId: 'owner-a',
        washId: 'wash-b',
      );
      expect(await otherOwner.read(), isEmpty);
      expect(await otherWash.read(), isEmpty);
      await expectLater(otherWash.write(vehicle('req-9')), throwsStateError);
      remote.online = true;
      remote.ownerAuthorized = false;
      await queue.sync();
      expect(queue.accessUnavailable, isTrue);
      expect(remote.attempts, 0);
      current = false;
      expect(queue.items, isEmpty);
      await expectLater(queue.enqueue(vehicle('req-10')), throwsStateError);
      await queue.sync();
      expect(remote.attempts, 0);
      expect((await store.read()).single.id, 'req-8');
    },
  );

  test(
    'account changing during authorization cannot upload old drafts',
    () async {
      remote.online = false;
      await queue.enqueue(vehicle('req-switch'));
      await idle(queue);
      remote.online = true;
      remote.pendingAuthorization = Completer<bool>();
      final sync = queue.sync();
      await Future<void>.delayed(Duration.zero);
      current = false;
      remote.pendingAuthorization!.complete(true);
      await sync;
      expect(remote.attempts, 0);
      expect(queue.items, isEmpty);
      expect((await store.read()).single.id, 'req-switch');
    },
  );

  test('ambiguous pending operation cannot be discarded', () async {
    remote.online = false;
    await queue.enqueue(vehicle('req-11'));
    await idle(queue);
    await queue.discardRejected((await store.read()).single);
    expect((await store.read()).single.id, 'req-11');
  });

  test('all supported locales have offline labels', () {
    for (final locale in AppLocalizations.supportedLocales) {
      final l10n = AppLocalizations(locale);
      for (final key in [
        'offline_saved_locally',
        'offline_summary',
        'offline_duplicate_remote',
        'offline_privacy_notice',
        'offline_access_unavailable',
      ]) {
        expect(l10n.offlineText(key), isNot(key));
      }
    }
  });
  testWidgets(
    'automatic retry uploads after reconnect without a button press',
    (tester) async {
      remote.online = false;
      await queue.enqueue(vehicle('automatic'));
      await tester.pump();
      queue.startAutoSync(interval: const Duration(seconds: 12));
      await tester.pump();
      expect(remote.attempts, 0);
      expect((await store.read()).single.id, 'automatic');
      remote.online = true;
      await tester.pump(const Duration(seconds: 12));
      await tester.pump();
      expect(remote.saved.keys, ['automatic']);
      expect(await store.read(), isEmpty);
      // Dispose the real scheduler inside the fake-clock test before it exits.
      queue.dispose();
      queue = OwnerOfflineQueue(
        store: store,
        remote: remote,
        isCurrent: () => current,
      );
    },
  );

  testWidgets('owner can fill the actual form and save offline on a phone', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    remote.online = false;
    final client = SupabaseClient(
      'https://example.supabase.co',
      'test-key',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
      httpClient: MockClient((request) async {
        return http.Response(
          '{"message":"Offline","code":"PGRST000"}',
          400,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
    var added = false;
    await tester.pumpWidget(
      ui.MaterialApp(
        locale: const Locale('en'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          ...ui.GlobalMaterialLocalizations.delegates,
        ],
        home: ui.Scaffold(
          body: ui.Builder(
            builder: (context) => ui.TextButton(
              onPressed: () => ui.Navigator.of(context).push<void>(
                ui.MaterialPageRoute<void>(
                  builder: (context) => AddVehicleSheet(
                    client: client,
                    wash: const {'id': 'wash-a'},
                    offlineQueue: queue,
                    onCreated: () {
                      added = true;
                    },
                  ),
                ),
              ),
              child: const ui.Text('Open vehicle entry'),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open vehicle entry'));
    await tester.pumpAndSettle();
    final plateField = find.byKey(const ui.ValueKey('owner_walkin_plate'));
    await tester.ensureVisible(plateField);
    await tester.enterText(plateField, '27ABC123');
    final brand = find.byKey(const ui.ValueKey('vehicle_identity_input'));
    await tester.ensureVisible(brand);
    await tester.enterText(brand, 'Toy');
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Toyota'));
    await tester.tap(find.text('Toyota'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Corolla'));
    await tester.tap(find.text('Corolla'));
    await tester.pumpAndSettle();
    final service = find.byKey(const ui.ValueKey('owner_walkin_service'));
    await tester.ensureVisible(service);
    await tester.enterText(service, 'Inside and outside');
    await tester.pumpAndSettle();
    // Price is the next empty field; the fixed save action remains reachable.
    final price = find.byKey(const ui.ValueKey('owner_walkin_price'));
    await tester.ensureVisible(price);
    await tester.enterText(price, '250');
    await tester.pumpAndSettle();
    final nameField = find.byKey(const ui.ValueKey('owner_walkin_customer_name'));
    final phoneField = find.byKey(const ui.ValueKey('owner_walkin_customer_phone'));
    await tester.ensureVisible(nameField);
    expect((tester.getRect(nameField).top - tester.getRect(phoneField).top).abs(), lessThan(1));
    final share = find.widgetWithText(ui.OutlinedButton, 'Add + WhatsApp tracking link');
    expect(tester.widget<ui.OutlinedButton>(share).onPressed, isNull);
    await tester.ensureVisible(phoneField);
    await tester.enterText(phoneField, '0532 123 45 67');
    await tester.pumpAndSettle();
    expect(tester.widget<ui.OutlinedButton>(share).onPressed, isNotNull);
    await tester.enterText(phoneField, '');
    await tester.pumpAndSettle();
    expect(find.text('Add only').hitTestable(), findsOneWidget);
    await tester.tap(find.text('Add only'));
    await tester.pumpAndSettle();
    expect(added, isTrue);
    expect(tester.takeException(), isNull);
    final entry = (await store.read()).single;
    expect(entry.plate, '27ABC123');
    expect(entry.payload['service_name'], 'Inside and outside');
    expect(entry.payload['price'], 250);
    expect(entry.payload['car_size'], 'sedan');
    expect(remote.attempts, 0);
    remote.online = true;
    await queue.sync();
    expect(remote.saved.keys, [entry.id]);
    expect(await store.read(), isEmpty);
    await tester.pumpWidget(const ui.SizedBox());
  });
}
