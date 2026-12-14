import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

/// Persists one key per logical write action. Keep the actionId stable across
/// retries; call complete only after the server confirms success.
class IdempotencyKeys {
  IdempotencyKeys(this._prefs);
  final SharedPreferences _prefs;
  static const _storageKey = 'idempotency_keys_v1';
  static const _uuid = Uuid();
  Future<String> keyFor(String actionId) async {
    final raw = _prefs.getString(_storageKey);
    final values = raw == null ? <String,String>{} : Map<String,String>.from(jsonDecode(raw) as Map);
    final existing = values[actionId];
    if (existing != null) return existing;
    final key = _uuid.v4(); values[actionId] = key;
    await _prefs.setString(_storageKey, jsonEncode(values));
    return key;
  }
  Future<void> complete(String actionId) async {
    final raw = _prefs.getString(_storageKey); if (raw == null) return;
    final values = Map<String,String>.from(jsonDecode(raw) as Map)..remove(actionId);
    await _prefs.setString(_storageKey, jsonEncode(values));
  }
}
