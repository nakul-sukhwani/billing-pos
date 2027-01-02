/// OS-secured database key and device ID storage via `flutter_secure_storage`.
library;

import 'dart:convert';
import 'dart:io';

import 'package:android_id/android_id.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shopbill_backend/shopbill_backend.dart';
import 'package:uuid/uuid.dart';

class SecureKeyStore {
  SecureKeyStore()
    : _storage = const FlutterSecureStorage(aOptions: AndroidOptions());

  final FlutterSecureStorage _storage;
  static const _dbKeySlot = 'shopbill_sqlite3mc_key_hex';
  static const _deviceIdSlot = 'shopbill_device_id';
  static const _seriesCodeSlot = 'shopbill_series_code';
  static const _seriesPendingSlot = 'shopbill_series_pending_registration';
  static const _supabaseSessionSlot = 'shopbill_supabase_session';
  static const _licenseTokenSlot = 'shopbill_license_token';
  static const _trialStartSlot = 'shopbill_trial_start_utc';
  static const _lastSeenSlot = 'shopbill_last_seen_utc';
  static const _uuid = Uuid();

  Future<void> saveLicenseToken(LicenseToken token) =>
      _storage.write(key: _licenseTokenSlot, value: jsonEncode(token.toJson()));

  Future<LicenseToken?> readLicenseToken() async {
    final raw = await _storage.read(key: _licenseTokenSlot);
    if (raw == null || raw.isEmpty) return null;
    try {
      return LicenseToken.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  Future<void> clearLicenseToken() => _storage.delete(key: _licenseTokenSlot);

  Future<DateTime> getOrCreateTrialStartUtc() async {
    final raw = await _storage.read(key: _trialStartSlot);
    final parsed = raw == null ? null : DateTime.tryParse(raw)?.toUtc();
    if (parsed != null) return parsed;
    final now = DateTime.now().toUtc();
    await _storage.write(key: _trialStartSlot, value: now.toIso8601String());
    return now;
  }

  Future<void> writeTrialStartUtc(DateTime utc) => _storage.write(
    key: _trialStartSlot,
    value: utc.toUtc().toIso8601String(),
  );

  Future<DateTime?> readLastSeenUtc() async {
    final raw = await _storage.read(key: _lastSeenSlot);
    return raw == null ? null : DateTime.tryParse(raw)?.toUtc();
  }

  Future<void> writeLastSeenUtc(DateTime utc) =>
      _storage.write(key: _lastSeenSlot, value: utc.toUtc().toIso8601String());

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

  /// Recomputes a hardware/OS-bound device ID on Linux (`/etc/machine-id`),
  /// Windows (`MachineGuid`), and Android (`Settings.Secure.ANDROID_ID`)
  /// instead of trusting a copied or wiped keyring entry.
  /// Falls back to a full 122-bit UUID v4 only when the OS ID is unavailable.
  Future<String> getOrCreateDeviceId() async {
    final machineRaw = await _readOsMachineId();
    if (machineRaw != null && machineRaw.isNotEmpty) {
      return LicenseVerifier.deriveDeviceId(machineRaw);
    }
    final existing = await _storage.read(key: _deviceIdSlot);
    if (existing != null && existing.isNotEmpty) return existing;
    final generated = 'DEV-${_uuid.v4().toUpperCase()}';
    await _storage.write(key: _deviceIdSlot, value: generated);
    return generated;
  }

  Future<String?> _readOsMachineId() async {
    try {
      if (Platform.isAndroid) {
        final id = (await const AndroidId().getId())?.trim().toLowerCase();
        // Skip the well-known buggy emulator/Android 2.2 placeholder value.
        if (id != null && id.isNotEmpty && id != '9774d56d682e549c') {
          return 'android:$id';
        }
      } else if (Platform.isLinux) {
        for (final path in const [
          '/etc/machine-id',
          '/var/lib/dbus/machine-id',
        ]) {
          final f = File(path);
          if (await f.exists()) {
            final v = (await f.readAsString()).trim();
            if (v.isNotEmpty) return 'linux:$v';
          }
        }
      } else if (Platform.isWindows) {
        final res = await Process.run('reg', const [
          'query',
          r'HKLM\SOFTWARE\Microsoft\Cryptography',
          '/v',
          'MachineGuid',
        ]);
        if (res.exitCode == 0) {
          final match = RegExp(r'MachineGuid\s+REG_SZ\s+([A-Fa-f0-9-]+)')
              .firstMatch('${res.stdout}');
          if (match != null) return 'windows:${match.group(1)}';
        }
      }
    } catch (_) {
      // Fall back to full UUID below when OS ID is unreadable.
    }
    return null;
  }

  Future<String> getOrCreateSeriesCode() async {
    final existing = await _storage.read(key: _seriesCodeSlot);
    if (existing != null && existing.isNotEmpty) return existing;
    await _storage.write(key: _seriesCodeSlot, value: 'A');
    return 'A';
  }

  Future<void> setSeriesCode(String code) =>
      _storage.write(key: _seriesCodeSlot, value: code.trim().toUpperCase());

  Future<bool> isSeriesPendingRegistration() async =>
      (await _storage.read(key: _seriesPendingSlot)) == 'true';

  Future<void> setSeriesPendingRegistration(bool pending) => _storage.write(
    key: _seriesPendingSlot,
    value: pending ? 'true' : 'false',
  );
}
