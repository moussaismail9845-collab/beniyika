import 'package:beniyika/owner_offline_store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'verified owner snapshot is scoped to the previous owner login',
    () async {
      final storage = _MemoryOfflineStorage();
      final store = OwnerOfflineStore(storage: storage);
      final snapshot = OwnerOfflineSnapshot(
        wash: {'id': 'wash-1', 'name': 'My wash'},
        tickets: [
          {'id': 'ticket-1', 'status': 'waiting'},
        ],
        vehicles: [
          {'plate_number': 'ABC123', 'car_brand': 'Toyota'},
        ],
        services: [
          {'name': 'Standard'},
        ],
        cachedAt: DateTime.utc(2026, 12, 26),
      );

      await store.saveVerifiedSnapshot('owner-1', snapshot);

      expect(await store.loadVerifiedWashId('owner-1'), 'wash-1');
      expect(
        (await store.loadVerifiedSnapshot('owner-1'))?.wash['name'],
        'My wash',
      );
      expect(await store.loadVerifiedWashId('owner-2'), isNull);
      expect(await store.loadVerifiedSnapshot('owner-2'), isNull);
    },
  );

  test('offline actions retain FIFO order and blocked failures', () async {
    final store = OwnerOfflineStore(storage: _MemoryOfflineStorage());
    final earlier = OwnerOfflineAction(
      id: 'action-1',
      ticketId: 'ticket-1',
      createdAt: DateTime.utc(2026, 12, 26, 12),
      type: 'create_ticket',
      payload: {'id': 'ticket-1', 'status': 'waiting'},
    );
    final later = OwnerOfflineAction(
      id: 'action-2',
      ticketId: 'ticket-1',
      createdAt: DateTime.utc(2026, 12, 26, 12, 1),
      type: 'advance_status',
      payload: const {},
      fromStatus: 'waiting',
      toStatus: 'washing',
    );

    await store.enqueue('owner-1', 'wash-1', later);
    await store.enqueue('owner-1', 'wash-1', earlier);
    await store.updateAction(
      'owner-1',
      'wash-1',
      later.copyWith(lastError: 'server conflict', blocked: true),
    );

    final actions = await store.loadActions('owner-1', 'wash-1');
    expect(actions.map((action) => action.id), ['action-1', 'action-2']);
    expect(actions.last.blocked, isTrue);
    expect(actions.last.lastError, 'server conflict');
    expect(await store.loadActions('owner-2', 'wash-1'), isEmpty);
  });

  test(
    'queued actions remain accessible if the cached snapshot is missing',
    () async {
      final storage = _MemoryOfflineStorage();
      final store = OwnerOfflineStore(storage: storage);
      await store.saveVerifiedSnapshot(
        'owner-1',
        OwnerOfflineSnapshot(
          wash: {'id': 'wash-1'},
          tickets: const [],
          vehicles: const [],
          services: const [],
          cachedAt: DateTime.utc(2026, 12, 26),
        ),
      );
      final action = OwnerOfflineAction(
        id: 'action-1',
        ticketId: 'ticket-1',
        createdAt: DateTime.utc(2026, 12, 26),
        type: 'create_ticket',
        payload: {'id': 'ticket-1'},
      );
      await store.enqueue('owner-1', 'wash-1', action);
      final snapshotKey = (await storage.keys()).firstWhere(
        (key) => key.endsWith(':wash-1:snapshot'),
      );
      await storage.remove(snapshotKey);

      final verifiedWashId = await store.loadVerifiedWashId('owner-1');
      expect(verifiedWashId, 'wash-1');
      expect(await store.loadVerifiedSnapshot('owner-1'), isNull);
      expect(
        (await store.loadActions('owner-1', verifiedWashId!)).single.id,
        action.id,
      );
    },
  );

  test('client ticket IDs are valid version-4 UUIDs', () {
    final id = createClientUuid();
    expect(
      id,
      matches(
        RegExp(
          r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
        ),
      ),
    );
  });
}

class _MemoryOfflineStorage implements OfflineKeyValueStore {
  final Map<String, String> _values = {};

  @override
  Future<Set<String>> keys() async => _values.keys.toSet();

  @override
  Future<String?> read(String key) async => _values[key];

  @override
  Future<void> remove(String key) async {
    _values.remove(key);
  }

  @override
  Future<void> write(String key, String value) async {
    _values[key] = value;
  }
}
