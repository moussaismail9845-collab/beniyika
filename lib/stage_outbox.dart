import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Two non-financial transitions only. One immutable key per target makes
/// parallel tabs and an interrupted acknowledgement safe to replay.
class StageOutbox extends ChangeNotifier {
  StageOutbox(this.owner, this.wash, this.current, this.send, this.refresh);
  final String owner, wash;
  final bool Function() current;
  final Future<String> Function(String ticket, String target) send;
  final VoidCallback refresh;
  final _prefs = SharedPreferencesAsync();
  String get _prefix => 'otowashio.stage.1.$owner.$wash.';
  static const targets = ['washing', 'ready'];
  bool _disposed = false, _syncing = false;
  bool error = false;
  bool get _active => !_disposed && current();
  Map<String, Set<String>> _pending = {};
  Set<String> _conflicts = {};
  int get count => _pending.values.fold<int>(0, (n, v) => n + v.length);
  bool get conflict => _conflicts.isNotEmpty;
  bool has(String id) => _pending.containsKey(id);
  Map<String, dynamic> project(Map<String, dynamic> t) {
    final stages = _pending[t['id']];
    if (stages == null || !const ['waiting', 'washing'].contains(t['status'])) {
      return t;
    }
    return {
      ...t,
      'status': stages.contains('ready') ? 'ready' : 'washing',
      '_local_stage': true,
    };
  }

  String _key(String id, String target) => '$_prefix$id.$target';
  Future<void> _load() async {
    final next = <String, Set<String>>{};
    final conflicts = <String>{};
    final keys = await _prefs.getKeys();
    for (final k in keys.where((k) => k.startsWith(_prefix))) {
      final parts = k.substring(_prefix.length).split('.');
      if (parts.length != 2 ||
          parts.first.isEmpty ||
          !targets.contains(parts.last)) {
        throw const FormatException();
      }
      final value = await _prefs.getString(k);
      if (value == null) continue;
      if (value == 'conflict') {
        conflicts.add(k);
        continue;
      }
      if (value != 'pending') throw const FormatException();
      (next[parts.first] ??= <String>{}).add(parts.last);
    }
    if (!_active) return;
    _pending = next;
    _conflicts = conflicts;
    notifyListeners();
  }

  Future<void> add(String id, String target) async {
    if (!_active || !targets.contains(target) || id.isEmpty || id.contains('.')) {
      throw StateError('Invalid stage');
    }
    final k = _key(id, target);
    if (await _prefs.getString(k) == 'conflict' || !_active) {
      throw StateError('Conflict');
    }
    await _prefs.setString(k, 'pending');
    if (await _prefs.getString(k) != 'pending') {
      throw StateError('Stage not persisted');
    }
    await _load();
    unawaited(sync());
  }

  Future<void> acknowledgeConflicts() async {
    for (final k in _conflicts) {
      if (!_active) return;
      if (await _prefs.getString(k) == 'conflict') await _prefs.remove(k);
    }
    await _load();
  }

  Future<void> sync() async {
    if (!_active || _syncing) return;
    _syncing = true;
    var changed = false;
    try {
      await _load();
      error = false;
      for (final item in _pending.entries) {
        for (final stage in targets.where(item.value.contains)) {
          if (!_active) return;
          final k = _key(item.key, stage);
          if (await _prefs.getString(k) != 'pending' || !_active) continue;
          String result;
          try {
            result = await send(item.key, stage);
          } catch (_) {
            return;
          }
          if (!_active) return;
          if (result == 'ok') {
            await _prefs.remove(k);
          } else if (result == 'conflict') {
            await _prefs.setString(k, 'conflict');
          } else {
            return;
          }
          changed = true;
        }
      }
    } catch (_) {
      error = true;
    } finally {
      if (_active) {
        try {
          await _load();
        } catch (_) {
          error = true;
          if (_active) notifyListeners();
        }
      }
      _syncing = false;
      if (changed && _active) refresh();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
