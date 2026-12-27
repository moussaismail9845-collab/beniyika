import 'dart:convert';
import 'dart:math';

import 'package:shared_preferences/shared_preferences.dart';

const _cacheVersion = 'v1';

abstract interface class OfflineKeyValueStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> remove(String key);
  Future<Set<String>> keys();
}

class SharedPreferencesOfflineStorage implements OfflineKeyValueStore {
  SharedPreferencesOfflineStorage() : _preferences = SharedPreferencesAsync();

  final SharedPreferencesAsync _preferences;

  @override
  Future<String?> read(String key) => _preferences.getString(key);

  @override
  Future<void> write(String key, String value) =>
      _preferences.setString(key, value);

  @override
  Future<void> remove(String key) => _preferences.remove(key);

  @override
  Future<Set<String>> keys() => _preferences.getKeys();
}

class OwnerOfflineSnapshot {
  const OwnerOfflineSnapshot({
    required this.wash,
    required this.tickets,
    required this.vehicles,
    required this.services,
    required this.cachedAt,
  });

  final Map<String, dynamic> wash;
  final List<Map<String, dynamic>> tickets;
  final List<Map<String, dynamic>> vehicles;
  final List<Map<String, dynamic>> services;
  final DateTime cachedAt;

  String get washId => wash['id']?.toString() ?? '';

  OwnerOfflineSnapshot copyWith({
    Map<String, dynamic>? wash,
    List<Map<String, dynamic>>? tickets,
    List<Map<String, dynamic>>? vehicles,
    List<Map<String, dynamic>>? services,
    DateTime? cachedAt,
  }) => OwnerOfflineSnapshot(
    wash: wash ?? this.wash,
    tickets: tickets ?? this.tickets,
    vehicles: vehicles ?? this.vehicles,
    services: services ?? this.services,
    cachedAt: cachedAt ?? DateTime.now(),
  );

  Map<String, dynamic> toJson() => {
    'wash': wash,
    'tickets': tickets,
    'vehicles': vehicles,
    'services': services,
    'cachedAt': cachedAt.toUtc().toIso8601String(),
  };

  factory OwnerOfflineSnapshot.fromJson(Map<String, dynamic> json) {
    final cachedAt = DateTime.tryParse(json['cachedAt']?.toString() ?? '');
    if (json['wash'] is! Map || cachedAt == null) {
      throw const FormatException('Saved owner data is incomplete.');
    }
    return OwnerOfflineSnapshot(
      wash: Map<String, dynamic>.from(json['wash'] as Map),
      tickets: _decodeRows(json['tickets']),
      vehicles: _decodeRows(json['vehicles']),
      services: _decodeRows(json['services']),
      cachedAt: cachedAt,
    );
  }
}

List<Map<String, dynamic>> _decodeRows(Object? value) {
  if (value is! List) {
    throw const FormatException('Saved owner data contains an invalid list.');
  }
  return value
      .map(
        (row) => row is Map
            ? Map<String, dynamic>.from(row)
            : throw const FormatException(
                'Saved owner data contains an invalid row.',
              ),
      )
      .toList();
}

class OwnerOfflineAction {
  const OwnerOfflineAction({
    required this.id,
    required this.ticketId,
    required this.createdAt,
    required this.type,
    required this.payload,
    this.fromStatus,
    this.toStatus,
    this.paymentMethod,
    this.lastError,
    this.blocked = false,
  });

  final String id;
  final String ticketId;
  final DateTime createdAt;
  final String type;
  final Map<String, dynamic> payload;
  final String? fromStatus;
  final String? toStatus;
  final String? paymentMethod;
  final String? lastError;
  final bool blocked;

  bool get isCreate => type == 'create_ticket';

  OwnerOfflineAction copyWith({
    DateTime? createdAt,
    String? lastError,
    bool? blocked,
    bool clearError = false,
  }) => OwnerOfflineAction(
    id: id,
    ticketId: ticketId,
    createdAt: createdAt ?? this.createdAt,
    type: type,
    payload: payload,
    fromStatus: fromStatus,
    toStatus: toStatus,
    paymentMethod: paymentMethod,
    lastError: clearError ? null : lastError ?? this.lastError,
    blocked: blocked ?? this.blocked,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'ticketId': ticketId,
    'createdAt': createdAt.toUtc().toIso8601String(),
    'type': type,
    'payload': payload,
    'fromStatus': fromStatus,
    'toStatus': toStatus,
    'paymentMethod': paymentMethod,
    'lastError': lastError,
    'blocked': blocked,
  };

  factory OwnerOfflineAction.fromJson(Map<String, dynamic> json) {
    final createdAt = DateTime.tryParse(json['createdAt']?.toString() ?? '');
    if (createdAt == null ||
        json['id'] is! String ||
        json['ticketId'] is! String ||
        json['type'] is! String ||
        json['payload'] is! Map) {
      throw const FormatException('A saved offline action is invalid.');
    }
    return OwnerOfflineAction(
      id: json['id'] as String,
      ticketId: json['ticketId'] as String,
      createdAt: createdAt,
      type: json['type'] as String,
      payload: Map<String, dynamic>.from(json['payload'] as Map),
      fromStatus: json['fromStatus']?.toString(),
      toStatus: json['toStatus']?.toString(),
      paymentMethod: json['paymentMethod']?.toString(),
      lastError: json['lastError']?.toString(),
      blocked: json['blocked'] == true,
    );
  }
}

class OwnerOfflineStore {
  OwnerOfflineStore({OfflineKeyValueStore? storage})
    : _storage = storage ?? SharedPreferencesOfflineStorage();

  final OfflineKeyValueStore _storage;

  String _ownerKey(String userId) => 'owner-offline:$_cacheVersion:$userId';

  String _snapshotKey(String userId, String washId) =>
      '${_ownerKey(userId)}:$washId:snapshot';

  String _actionPrefix(String userId, String washId) =>
      '${_ownerKey(userId)}:$washId:action:';

  String _actionKey(String userId, String washId, String actionId) =>
      '${_actionPrefix(userId, washId)}$actionId';

  Future<String?> loadVerifiedWashId(String userId) =>
      _storage.read(_ownerKey(userId));

  Future<OwnerOfflineSnapshot?> loadVerifiedSnapshot(String userId) async {
    final verifiedWashId = await loadVerifiedWashId(userId);
    if (verifiedWashId == null || verifiedWashId.isEmpty) return null;
    final raw = await _storage.read(_snapshotKey(userId, verifiedWashId));
    if (raw == null) return null;
    final decoded = jsonDecode(raw);
    if (decoded is! Map) {
      throw const FormatException('Saved owner data has an invalid format.');
    }
    final snapshot = OwnerOfflineSnapshot.fromJson(
      Map<String, dynamic>.from(decoded),
    );
    if (snapshot.washId != verifiedWashId) {
      throw const FormatException('Saved owner data does not match its wash.');
    }
    return snapshot;
  }

  Future<void> saveVerifiedSnapshot(
    String userId,
    OwnerOfflineSnapshot snapshot,
  ) async {
    if (snapshot.washId.isEmpty) {
      throw ArgumentError.value(snapshot.washId, 'washId');
    }
    await _storage.write(
      _snapshotKey(userId, snapshot.washId),
      jsonEncode(snapshot.toJson()),
    );
    await _storage.write(_ownerKey(userId), snapshot.washId);
  }

  Future<List<OwnerOfflineAction>> loadActions(
    String userId,
    String washId,
  ) async {
    final prefix = _actionPrefix(userId, washId);
    final keys = (await _storage.keys()).where((key) => key.startsWith(prefix));
    final actions = <OwnerOfflineAction>[];
    for (final key in keys) {
      final raw = await _storage.read(key);
      if (raw == null) continue;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) {
        throw FormatException('Saved offline action is invalid: $key');
      }
      actions.add(
        OwnerOfflineAction.fromJson(Map<String, dynamic>.from(decoded)),
      );
    }
    actions.sort((left, right) {
      final byTime = left.createdAt.compareTo(right.createdAt);
      return byTime != 0 ? byTime : left.id.compareTo(right.id);
    });
    return actions;
  }

  Future<void> enqueue(
    String userId,
    String washId,
    OwnerOfflineAction action,
  ) async {
    final key = _actionKey(userId, washId, action.id);
    if (await _storage.read(key) != null) {
      throw StateError('Offline action ID already exists: ${action.id}');
    }
    await _storage.write(key, jsonEncode(action.toJson()));
  }

  Future<void> updateAction(
    String userId,
    String washId,
    OwnerOfflineAction action,
  ) => _storage.write(
    _actionKey(userId, washId, action.id),
    jsonEncode(action.toJson()),
  );

  Future<void> removeAction(String userId, String washId, String actionId) =>
      _storage.remove(_actionKey(userId, washId, actionId));
}

String createClientUuid() {
  final bytes = List<int>.generate(16, (_) => Random.secure().nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes
      .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
      .join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-${hex.substring(16, 20)}-'
      '${hex.substring(20)}';
}
