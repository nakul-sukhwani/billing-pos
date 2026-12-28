/// Password hashing (PBKDF2-HMAC-SHA256) and backup encryption (AES-256-GCM, SB02).
library;

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

class SecurityCrypto {
  SecurityCrypto._();

  static const int _pbkdf2Iterations = 310000;
  static const int _saltBytes = 16;
  static const int _nonceBytes = 12;
  static const int _macBytes = 16;
  static final List<int> _magicHeader = utf8.encode('SB02');
  static final List<int> _legacyMagicHeader = utf8.encode('SB01');

  static final Random _csprng = Random.secure();
  static final Pbkdf2 _pbkdf2 = Pbkdf2(
    macAlgorithm: Hmac.sha256(),
    iterations: _pbkdf2Iterations,
    bits: 256,
  );
  static final AesGcm _aesGcm = AesGcm.with256bits();

  /// Generates a hex-encoded 32-byte encryption key for SQLite3MultipleCiphers.
  static String generateDatabaseKeyHex() {
    final bytes = Uint8List(32);
    for (var i = 0; i < bytes.length; i++) {
      bytes[i] = _csprng.nextInt(256);
    }
    return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  /// Validates that a database key is safe hex (prevents PRAGMA SQL injection).
  static String assertSafePragmaKey(String key) {
    if (!RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(key)) {
      throw ArgumentError('Database key must be exactly 64 hex characters.');
    }
    return key;
  }

  /// Generates a 128-bit CSPRNG one-time admin recovery code.
  /// Format: `SBREC-XXXXXXXX-XXXXXXXX-XXXXXXXX-XXXXXXXX` (32 uppercase hex chars).
  static String generateRecoveryCode() {
    final bytes = _randomBytes(16);
    final hex = bytes
        .map((b) => b.toRadixString(16).padLeft(2, '0').toUpperCase())
        .join();
    return 'SBREC-${hex.substring(0, 8)}-${hex.substring(8, 16)}'
        '-${hex.substring(16, 24)}-${hex.substring(24, 32)}';
  }

  /// Normalizes user-entered recovery codes (ignores spaces, hyphens, and case).
  static String normalizeRecoveryCode(String raw) =>
      raw.replaceAll(RegExp(r'[\s\-]'), '').toUpperCase();

  /// Returns `(base64Hash, base64Salt)` using PBKDF2-HMAC-SHA256 (310,000 iters).
  static Future<({String hashB64, String saltB64})> hashPassword(
    String password,
  ) async {
    if (password.length < 6) {
      throw ArgumentError('Password must be at least 6 characters.');
    }
    final salt = _randomBytes(_saltBytes);
    final key = await _pbkdf2.deriveKeyFromPassword(
      password: password,
      nonce: salt,
    );
    final derived = await key.extractBytes();
    return (hashB64: base64Encode(derived), saltB64: base64Encode(salt));
  }

  /// Constant-time verification of a password against stored hash and salt.
  static Future<bool> verifyPassword({
    required String password,
    required String storedHashB64,
    required String storedSaltB64,
  }) async {
    final salt = base64Decode(storedSaltB64);
    final expected = base64Decode(storedHashB64);
    final key = await _pbkdf2.deriveKeyFromPassword(
      password: password,
      nonce: salt,
    );
    final actual = await key.extractBytes();
    return _constantTimeEquals(actual, expected);
  }

  /// Enforces strong backup password rules (10+ chars, upper, lower, digit, symbol).
  static void assertStrongBackupPassword(String password) {
    if (password.length < 10 ||
        !RegExp(r'[A-Z]').hasMatch(password) ||
        !RegExp(r'[a-z]').hasMatch(password) ||
        !RegExp(r'[0-9]').hasMatch(password) ||
        !RegExp(r'[^A-Za-z0-9]').hasMatch(password)) {
      throw ArgumentError(
        'Backup password must be at least 10 characters and include '
        'uppercase, lowercase, a digit, and a symbol.',
      );
    }
  }

  /// Encrypts bytes with owner's password using PBKDF2 + AES-256-GCM.
  /// Format: `SB02` (4) | `salt` (16) | `nonce` (12) | `cipherText` (n) | `mac` (16).
  static Future<Uint8List> encryptBackupBytes({
    required List<int> plainBytes,
    required String password,
  }) async {
    assertStrongBackupPassword(password);
    final salt = _randomBytes(_saltBytes);
    final nonce = _randomBytes(_nonceBytes);
    final secretKey = await _pbkdf2.deriveKeyFromPassword(
      password: password,
      nonce: salt,
    );
    final box = await _aesGcm.encrypt(
      plainBytes,
      secretKey: secretKey,
      nonce: nonce,
    );
    final out = BytesBuilder(copy: false)
      ..add(_magicHeader)
      ..add(salt)
      ..add(box.concatenation());
    return out.toBytes();
  }

  /// Decrypts an `SB02` AES-256-GCM backup payload.
  static Future<Uint8List> decryptBackupBytes({
    required List<int> encryptedBytes,
    required String password,
  }) async {
    const minLen = 4 + _saltBytes + _nonceBytes + _macBytes;
    if (encryptedBytes.length < minLen) {
      throw const FormatException('Backup file is corrupted or too short.');
    }
    final isLegacySb01 =
        encryptedBytes[0] == _legacyMagicHeader[0] &&
        encryptedBytes[1] == _legacyMagicHeader[1] &&
        encryptedBytes[2] == _legacyMagicHeader[2] &&
        encryptedBytes[3] == _legacyMagicHeader[3];
    if (isLegacySb01) {
      throw const FormatException(
        'Legacy SB01 backups do not contain the database key. '
        'Create a new backup from the original machine while its keyring works.',
      );
    }
    for (var i = 0; i < 4; i++) {
      if (encryptedBytes[i] != _magicHeader[i]) {
        throw const FormatException('Unrecognized ShopBill backup header.');
      }
    }
    final salt = encryptedBytes.sublist(4, 4 + _saltBytes);
    final combined = encryptedBytes.sublist(4 + _saltBytes);
    final secretKey = await _pbkdf2.deriveKeyFromPassword(
      password: password,
      nonce: salt,
    );
    final box = SecretBox.fromConcatenation(
      combined,
      nonceLength: _nonceBytes,
      macLength: _macBytes,
    );
    final plain = await _aesGcm.decrypt(box, secretKey: secretKey);
    return Uint8List.fromList(plain);
  }

  static List<int> _randomBytes(int length) =>
      List<int>.generate(length, (_) => _csprng.nextInt(256), growable: false);

  static bool _constantTimeEquals(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }
}
