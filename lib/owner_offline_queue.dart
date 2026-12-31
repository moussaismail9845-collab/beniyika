import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Persist ONLY unsent owner walk-ins; never cache sessions, complete customer
/// lists or privileged dashboard data. Entries are namespaced by owner and wash
/// and deleted only after an acknowledged/reconciled insert or explicit discard.
abstract interface class OwnerQueueStore {
  Future<List<OwnerQueuedVehicle>> read();
  Future<void> write(OwnerQueuedVehicle vehicle);
  Future<void> remove(String id);
}

enum QueueFailure { duplicatePlate, rejected }

class OwnerQueuedVehicle {
  OwnerQueuedVehicle({
    required Map<String, dynamic> payload,
    required this.queuedAt,
    this.failure,
  }) : payload = Map.unmodifiable(payload);

  final Map<String, dynamic> payload;
  final DateTime queuedAt;
  final QueueFailure? failure;

  String get id => payload['client_request_id'] as String;
  String get plate => payload['plate_number'] as String;
  String get washId => payload['wash_id'] as String;

  OwnerQueuedVehicle withFailure(QueueFailure? failure) => OwnerQueuedVehicle(
    payload: payload,
    queuedAt: queuedAt,
    failure: failure,
  );

  Map<String, dynamic> toJson() => {
    'payload': payload,
    'queuedAt': queuedAt.toUtc().toIso8601String(),
    'failure': failure?.name,
  };

  factory OwnerQueuedVehicle.fromJson(Map<String, dynamic> json) {
    final payload = Map<String, dynamic>.from(json['payload'] as Map);
    final queuedAt = DateTime.parse(json['queuedAt'] as String);
    final failure = json['failure'] as String?;
    // A malformed entry must be surfaced, not silently dropped or sent.
    if (payload['client_request_id'] is! String ||
        payload['wash_id'] is! String ||
        payload['plate_number'] is! String ||
        (payload['plate_number'] as String).trim().isEmpty ||
        payload['status'] != 'waiting' ||
        payload['is_appointment'] != false ||
        payload['customer_id'] != null ||
        !const ['sedan', 'suv', 'pickup'].contains(payload['car_size']) ||
        payload['price'] is! num ||
        !(payload['price'] as num).isFinite ||
        (payload['price'] as num) < 0 ||
        payload.keys.any(
          (key) => !const {
            'client_request_id',
            'wash_id',
            'customer_id',
            'customer_name',
            'customer_phone',
            'plate_number',
            'car_info',
            'car_size',
            'service_name',
            'price',
            'notes',
            'status',
            'is_appointment',
            'created_at',
          }.contains(key),
        )) {
      throw const FormatException('Invalid queued vehicle');
    }
    return OwnerQueuedVehicle(
      payload: payload,
      queuedAt: queuedAt,
      failure: failure == null ? null : QueueFailure.values.byName(failure),
    );
  }
}

class PreferencesOwnerQueueStore implements OwnerQueueStore {
  PreferencesOwnerQueueStore({
    required this.ownerId,
    required this.washId,
    SharedPreferencesAsync? preferences,
  }) : _preferences = preferences ?? SharedPreferencesAsync();

  final String ownerId;
  final String washId;
  final SharedPreferencesAsync _preferences;

  // A separate key per operation prevents different tabs adding vehicles
  // from overwriting one another's full queue.
  String get _prefix => 'beniyika.owner.walkin.v1.$ownerId.$washId.';
  String _key(String id) => '$_prefix$id';

  @override
  Future<List<OwnerQueuedVehicle>> read() async {
    final keys = await _preferences.getKeys();
    final entries = <OwnerQueuedVehicle>[];
    for (final key in keys.where((key) => key.startsWith(_prefix))) {
      final value = await _preferences.getString(key);
      if (value == null) continue; // another tab may have synced it
      final vehicle = OwnerQueuedVehicle.fromJson(
        Map<String, dynamic>.from(jsonDecode(value) as Map),
      );
      if (vehicle.washId != washId || _key(vehicle.id) != key) {
        throw const FormatException('Queued vehicle scope mismatch');
      }
      entries.add(vehicle);
    }
    entries.sort((a, b) => a.queuedAt.compareTo(b.queuedAt));
    return entries;
  }

  @override
  Future<void> write(OwnerQueuedVehicle vehicle) async {
    if (vehicle.washId != washId) throw StateError('Queue scope mismatch');
    final raw = jsonEncode(vehicle.toJson());
    await _preferences.setString(_key(vehicle.id), raw);
    if (await _preferences.getString(_key(vehicle.id)) != raw) {
      throw StateError('Could not persist queued vehicle');
    }
  }

  @override
  Future<void> remove(String id) => _preferences.remove(_key(id));
}

abstract interface class OwnerQueueRemote {
  /// Must validate both the current session and current server ownership.
  Future<bool> authorize();
  Future<bool> alreadySaved(OwnerQueuedVehicle vehicle);
  Future<bool> activePlateExists(OwnerQueuedVehicle vehicle);
  Future<void> insert(OwnerQueuedVehicle vehicle);
}

class SupabaseOwnerQueueRemote implements OwnerQueueRemote {
  SupabaseOwnerQueueRemote({
    required this.client,
    required this.ownerId,
    required this.washId,
  });

  final SupabaseClient client;
  final String ownerId;
  final String washId;
  static const _timeout = Duration(seconds: 8);
  bool get _sameUser => client.auth.currentUser?.id == ownerId;

  void _checkUser(OwnerQueuedVehicle vehicle) {
    if (!_sameUser || vehicle.washId != washId) {
      throw StateError('Queue account changed');
    }
  }

  @override
  Future<bool> authorize() async {
    if (!_sameUser) return false;
    final result = await client
        .rpc('get_owner_wash_dashboard', params: {'p_wash_id': washId})
        .retry(enabled: false)
        .timeout(_timeout);
    if (!_sameUser || result is! List || result.length != 1) return false;
    final wash = result.single as Map;
    if (wash['owner_id'] != ownerId || wash['id'] != washId) return false;
    if (!const ['active', 'trial'].contains(wash['subscription_status'])) {
      return false;
    }
    if (wash['subscription_status'] == 'trial') {
      final expiry = DateTime.tryParse(wash['trial_ends_at']?.toString() ?? '');
      if (expiry == null || !expiry.isAfter(DateTime.now())) return false;
    }
    return true;
  }

  @override
  Future<bool> alreadySaved(OwnerQueuedVehicle vehicle) async {
    _checkUser(vehicle);
    final result = await client
        .from('wash_tickets')
        .select('id')
        .eq('wash_id', washId)
        .eq('client_request_id', vehicle.id)
        .maybeSingle()
        .retry(enabled: false)
        .timeout(_timeout);
    _checkUser(vehicle);
    return result != null;
  }

  @override
  Future<bool> activePlateExists(OwnerQueuedVehicle vehicle) async {
    _checkUser(vehicle);
    final result = await client
        .from('wash_tickets')
        .select('id')
        .eq('wash_id', washId)
        .eq('plate_number', vehicle.plate)
        .inFilter('status', ['waiting', 'washing', 'ready'])
        .limit(1)
        .retry(enabled: false)
        .timeout(_timeout);
    _checkUser(vehicle);
    return result.isNotEmpty;
  }

  @override
  Future<void> insert(OwnerQueuedVehicle vehicle) async {
    _checkUser(vehicle);
    // Existing unique client_request_id guarantees retries are idempotent.
    // Existing unique-active-plate index guards another device racing this one.
    await client.from('wash_tickets').insert(vehicle.payload).timeout(_timeout);
    _checkUser(vehicle);
  }
}

class OwnerQueueDuplicate extends StateError {
  OwnerQueueDuplicate() : super('Plate already queued locally');
}

/// Durable outbox. Never mark a timeout as a failed or successful insert:
/// reconcile by the same unique request ID before every subsequent attempt.
class OwnerOfflineQueue extends ChangeNotifier {
  OwnerOfflineQueue({
    required this.store,
    required this.remote,
    required this.isCurrent,
    this.onSynced,
  });

  final OwnerQueueStore store;
  final OwnerQueueRemote remote;
  final bool Function() isCurrent;
  final VoidCallback? onSynced;
  List<OwnerQueuedVehicle> _items = const [];
  bool _closed = false;
  bool _syncing = false;
  bool _enqueuing = false;
  Timer? _retryTimer;
  bool storageError = false;
  bool connectionUnavailable = false;
  bool accessUnavailable = false;

  List<OwnerQueuedVehicle> get items => _usable ? _items : const [];
  bool get syncing => _syncing;
  bool get _usable => !_closed && isCurrent();

  void _notify() {
    if (_usable) notifyListeners();
  }

  Future<void> _reload() async {
    if (!_usable) return;
    final items = await store.read();
    if (!_usable) return;
    _items = List.unmodifiable(items);
  }

  Future<void> enqueue(OwnerQueuedVehicle vehicle) async {
    if (!_usable || _enqueuing) throw StateError('Queue not available');
    _enqueuing = true;
    try {
      await _reload();
      if (!_usable) throw StateError('Queue account changed');
      if (_items.any((item) => item.id == vehicle.id)) {
        // An earlier save may have succeeded despite a local read error.
        unawaited(sync());
        return;
      }
      if (_items.any(
        (item) => item.plate == vehicle.plate && item.id != vehicle.id,
      )) {
        throw OwnerQueueDuplicate();
      }
      try {
        await store.write(vehicle);
        storageError = false;
      } catch (_) {
        storageError = true;
        rethrow;
      }
      // The write is already durable. If a subsequent read fails, avoid
      // telling the user to add the same car with a newly generated ID.
      try {
        await _reload();
      } catch (_) {
        storageError = true;
        if (!_items.any((item) => item.id == vehicle.id)) {
          _items = List.unmodifiable([..._items, vehicle]);
        }
      }
      _notify();
      unawaited(sync());
    } finally {
      _enqueuing = false;
    }
  }

  /// Continue trying when the authenticated owner dashboard is open. The
  /// initial attempt is immediate, subsequent attempts require no user action.
  void startAutoSync({Duration interval = const Duration(seconds: 12)}) {
    if (!_usable || _retryTimer != null) return;
    unawaited(sync());
    _retryTimer = Timer.periodic(interval, (_) {
      if (_usable) unawaited(sync());
    });
  }

  /// Wait only on explicit request, never from periodic sync. No message is
  /// opened by this queue; the caller must verify a saved ticket.
  Future<void> waitForRequestSync(String id, {Duration timeout = const Duration(seconds: 10)}) async {
    if (!_usable) return;
    final deadline = DateTime.now().add(timeout);
    while (_usable) {
      final pending = _items.where((item) => item.id == id).firstOrNull;
      if (pending == null || pending.failure != null) return;
      final left = deadline.difference(DateTime.now());
      if (left <= Duration.zero) return;
      if (!_syncing && (connectionUnavailable || accessUnavailable || storageError)) return;
      if (!_syncing) unawaited(sync());
      if (!_syncing) return;
      final done = Completer<void>();
      void check() { if ((!_syncing || !_usable) && !done.isCompleted) done.complete(); }
      addListener(check);
      check();
      try { await done.future.timeout(left, onTimeout: () {}); }
      finally { removeListener(check); }
      if (connectionUnavailable || accessUnavailable || storageError) return;
    }
  }

  Future<void> sync() async {
    if (!_usable || _syncing) return;
    _syncing = true;
    var synced = false;
    _notify();
    try {
      try {
        await _reload();
        storageError = false;
      } catch (_) {
        storageError = true;
        return;
      }
      final pending = _items.where((item) => item.failure == null).toList();
      if (!_usable || pending.isEmpty) return;
      try {
        accessUnavailable = !await remote.authorize();
        connectionUnavailable = false;
        if (accessUnavailable || !_usable) return;
      } catch (_) {
        connectionUnavailable = true;
        return;
      }
      for (final vehicle in pending) {
        if (!_usable) break;
        // Other tabs can sync too, but both use the same database request ID.
        try {
          if (await remote.alreadySaved(vehicle)) {
            if (_usable) {
              await _acknowledge(vehicle.id);
              synced = true;
            }
            continue;
          }
          if (!_usable) break;
          if (await remote.activePlateExists(vehicle)) {
            // The first lookup may have predated a successful concurrent
            // insert by another tab; reconcile before flagging a conflict.
            if (await remote.alreadySaved(vehicle)) {
              if (_usable) {
                await _acknowledge(vehicle.id);
                synced = true;
              }
            } else if (_usable) {
              await _markFailed(vehicle, QueueFailure.duplicatePlate);
            }
            continue;
          }
          if (!_usable) break;
          await remote.insert(vehicle);
          if (_usable) {
            await _acknowledge(vehicle.id);
            synced = true;
          }
          connectionUnavailable = false;
        } on PostgrestException catch (error) {
          // A rejected insert may be a duplicate request. Never regenerate its
          // ID or silently drop it without a successful reconciliation lookup.
          try {
            if (await remote.alreadySaved(vehicle)) {
              if (_usable) {
                await _acknowledge(vehicle.id);
                synced = true;
              }
              continue;
            }
            if (!_usable) break;
            final code = error.code ?? '';
            if (code == '23505' && await remote.activePlateExists(vehicle)) {
              if (_usable) {
                await _markFailed(vehicle, QueueFailure.duplicatePlate);
              }
            } else if (code.startsWith('22') ||
                code.startsWith('23') ||
                code.startsWith('42') ||
                code == 'P0001') {
              if (_usable) await _markFailed(vehicle, QueueFailure.rejected);
            } else {
              connectionUnavailable = true;
              break;
            }
          } catch (_) {
            connectionUnavailable = true;
            break;
          }
        } catch (_) {
          // Unknown completion (network, timeout, auth switch, disk error).
          // Leave the exact operation pending; retry later.
          connectionUnavailable = true;
          break;
        }
      }
    } finally {
      try {
        await _reload();
      } catch (_) {
        storageError = true;
      }
      _syncing = false;
      if (synced && _usable) onSynced?.call();
      _notify();
    }
  }

  Future<void> _acknowledge(String id) async {
    await store.remove(id);
    _items = List.unmodifiable(_items.where((item) => item.id != id));
  }

  Future<void> _markFailed(
    OwnerQueuedVehicle vehicle,
    QueueFailure failure,
  ) async {
    // A race between tabs may already have acknowledged the operation.
    if (!(await store.read()).any((item) => item.id == vehicle.id)) return;
    await store.write(vehicle.withFailure(failure));
  }

  Future<void> retry(OwnerQueuedVehicle vehicle) async {
    if (!_usable || _syncing || vehicle.failure == null) return;
    final latest = (await store.read())
        .where((item) => item.id == vehicle.id)
        .firstOrNull;
    if (!_usable || latest == null || latest.failure == null) return;
    await store.write(latest.withFailure(null));
    await sync();
  }

  /// Only explicitly rejected operations can be discarded; never discard an
  /// unknown-outcome insert that might already exist on the server.
  Future<void> discardRejected(OwnerQueuedVehicle vehicle) async {
    if (!_usable || _syncing || vehicle.failure == null) return;
    final latest = (await store.read())
        .where((item) => item.id == vehicle.id)
        .firstOrNull;
    if (!_usable || latest == null || latest.failure == null) return;
    await store.remove(vehicle.id);
    await _reload();
    _notify();
  }

  @override
  void dispose() {
    _closed = true;
    _retryTimer?.cancel();
    super.dispose();
  }
}
