/// OS-secured database key and device ID storage via `flutter_secure_storage`.
library;

import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shopbill_backend/shopbill_backend.dart';
import 'package:uuid/uuid.dart';

class SecureKeyStore {
  SecureKeyStore()
    : _storage = const FlutterSecureStorage(aOptions: AndroidOptions());

  final FlutterSecureStorage _storage;
  static const _dbKeySlot = 'shopbill_sqlite3mc_key_hex';
  static const _deviceIdSlot = 'shopbill_device_id';
  static const _supabaseSessionSlot = 'shopbill_supabase_session';
  static const _uuid = Uuid();

  Future<void> saveSupabaseSession(SupabaseSession session) => _storage.write(
    key: _supabaseSessionSlot,
    value: jsonEncode(session.toJson()),
  );

  Future<SupabaseSession?> readSupabaseSession() async {
    final raw = await _storage.read(key: _supabaseSessionSlot);
    if (raw == null || raw.isEmpty) return null;
    try {
      return SupabaseSession.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  Future<void> clearSupabaseSession() =>
      _storage.delete(key: _supabaseSessionSlot);

  Future<String> getOrCreateDbKeyHex({bool dbAlreadyExists = false}) async {
    final existing = await _storage.read(key: _dbKeySlot);
    if (existing != null && existing.length == 64) {
      return SecurityCrypto.assertSafePragmaKey(existing);
    }
    if (dbAlreadyExists) {
      throw StateError(
        'Encrypted database already exists, but its key was not found in this '
        'environment keyring. Open ShopBill from the same desktop session '
        '(outside snap confinement) or restore from an encrypted backup.',
      );
    }
    final generated = SecurityCrypto.generateDatabaseKeyHex();
    await _storage.write(key: _dbKeySlot, value: generated);
    return generated;
  }

  Future<String> getOrCreateDeviceId() async {
    final existing = await _storage.read(key: _deviceIdSlot);
    if (existing != null && existing.isNotEmpty) return existing;
    final generated = 'DEV-${_uuid.v4().substring(0, 8).toUpperCase()}';
    await _storage.write(key: _deviceIdSlot, value: generated);
    return generated;
  }
}
