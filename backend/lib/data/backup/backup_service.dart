/// Password-encrypted `.sbk` (`SB02`) backup & cross-machine restore service.
/// Uses `VACUUM INTO` for consistent snapshots and `PRAGMA rekey` for target keyring.
library;

import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart' as sq;

import '../../domain/entities.dart';
import '../crypto/security.dart';
import '../database/app_database.dart';

class BackupService {
  const BackupService({this.appVersion = '0.1.0', this.schemaVersion = 4});

  final String appVersion;
  final int schemaVersion;

  static const String _dbKeyEntry = 'db_key.hex';
  static const List<int> _sqlitePlainMagic = <int>[
    0x53, 0x51, 0x4C, 0x69, 0x74, 0x65, 0x20, 0x66, // "SQLite f"
    0x6F, 0x72, 0x6D, 0x61, 0x74, 0x20, 0x33, 0x00, // "ormat 3\0"
  ];

  /// Recovers an interrupted restore if the app was killed after moving
  /// `shopbill.sqlite` to `.bak` and before moving the staged DB into place.
  static Future<void> recoverInterruptedRestore(String targetDbFilePath) async {
    final target = File(targetDbFilePath);
    final bak = File('$targetDbFilePath.bak');
    if (!await target.exists() && await bak.exists()) {
      await _deleteWalSidecars(targetDbFilePath);
      await bak.rename(targetDbFilePath);
    }
  }

  /// Creates an `SB02` encrypted backup using a consistent `VACUUM INTO`
  /// snapshot and packs the database encryption key (`KEY_A`) inside.
  Future<BackupManifest> createEncryptedBackup({
    required String dbFilePath,
    required String mediaDirPath,
    required String outputFilePath,
    required String password,
    required String deviceId,
    required String encryptionKeyHex,
    AppDatabase? liveDb,
  }) async {
    SecurityCrypto.assertStrongBackupPassword(password);
    final safeKeyA = SecurityCrypto.assertSafePragmaKey(encryptionKeyHex);

    final outFile = File(outputFilePath);
    await outFile.parent.create(recursive: true);
    final tmpDir = await outFile.parent.createTemp('.sbk_snap_');

    try {
      final archive = Archive();
      var fileCount = 0;
      var uncompressedBytes = 0;

      final dbFile = File(dbFilePath);
      if (await dbFile.exists() || liveDb != null) {
        final snapPath = p.join(tmpDir.path, 'snapshot.sqlite');
        final escapedSnap = snapPath.replaceAll("'", "''");
        if (liveDb != null) {
          await liveDb.customStatement("VACUUM INTO '$escapedSnap';");
        } else {
          final src = sq.sqlite3.open(dbFilePath);
          try {
            src.execute("PRAGMA key = '$safeKeyA';");
            src.execute('PRAGMA busy_timeout = 5000;');
            src.execute("VACUUM INTO '$escapedSnap';");
          } finally {
            src.close();
          }
        }

        final snapBytes = await File(snapPath).readAsBytes();
        _assertEncryptedSqliteHeader(snapBytes);
        _verifyDbOpensAndPassesIntegrity(snapPath, safeKeyA);

        archive.addFile(
          ArchiveFile('shopbill.sqlite', snapBytes.length, snapBytes),
        );
        final keyBytes = utf8.encode(safeKeyA);
        archive.addFile(ArchiveFile(_dbKeyEntry, keyBytes.length, keyBytes));
        fileCount += 1;
        uncompressedBytes += snapBytes.length;
      }

      final mediaDir = Directory(mediaDirPath);
      if (await mediaDir.exists()) {
        await for (final entity in mediaDir.list(
          recursive: true,
          followLinks: false,
        )) {
          if (entity is! File) continue;
          final rel = p
              .relative(entity.path, from: mediaDir.path)
              .replaceAll('\\', '/');
          final bytes = await entity.readAsBytes();
          archive.addFile(ArchiveFile('media/$rel', bytes.length, bytes));
          fileCount += 1;
          uncompressedBytes += bytes.length;
        }
      }

      final manifest = BackupManifest(
        appVersion: appVersion,
        schemaVersion: schemaVersion,
        createdAt: DateTime.now().toUtc().toIso8601String(),
        deviceId: deviceId,
        fileCount: fileCount,
        uncompressedBytes: uncompressedBytes,
      );
      final manifestBytes = utf8.encode(jsonEncode(manifest.toJson()));
      archive.addFile(
        ArchiveFile('manifest.json', manifestBytes.length, manifestBytes),
      );

      final zipBytes = ZipEncoder().encode(archive);
      final encrypted = await SecurityCrypto.encryptBackupBytes(
        plainBytes: zipBytes,
        password: password,
      );
      await outFile.writeAsBytes(encrypted, flush: true);
      return manifest;
    } finally {
      if (await tmpDir.exists()) {
        await tmpDir.delete(recursive: true);
      }
    }
  }

  /// Decrypts only `manifest.json` in memory so the UI can display the backup
  /// date and warn about lost post-backup bills before replacing data.
  Future<Map<String, dynamic>> inspectBackupManifest({
    required String backupFilePath,
    required String password,
  }) async {
    final encrypted = await File(backupFilePath).readAsBytes();
    final zipBytes = await SecurityCrypto.decryptBackupBytes(
      encryptedBytes: encrypted,
      password: password,
    );
    final archive = ZipDecoder().decodeBytes(zipBytes);
    for (final entry in archive) {
      if (!entry.isFile) continue;
      if (p.posix.normalize(entry.name) == 'manifest.json') {
        final bytes = entry.content as List<int>;
        return jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
      }
    }
    return const {};
  }

  /// Decrypts an `SB02` backup into a temporary folder, verifies integrity with
  /// `KEY_A`, re-keys outside WAL mode to [targetEncryptionKeyHex] (`KEY_B`),
  /// verifies reopening with `KEY_B`, closes connections, and atomically swaps.
  /// If any step fails before swap, the existing database stays untouched.
  Future<Map<String, dynamic>> restoreEncryptedBackup({
    required String backupFilePath,
    required String password,
    required String targetDbFilePath,
    required String targetMediaDirPath,
    required String targetEncryptionKeyHex,
    Future<void> Function()? closeConnections,
  }) async {
    final safeKeyB = SecurityCrypto.assertSafePragmaKey(targetEncryptionKeyHex);
    final encrypted = await File(backupFilePath).readAsBytes();
    final zipBytes = await SecurityCrypto.decryptBackupBytes(
      encryptedBytes: encrypted,
      password: password,
    );

    final archive = ZipDecoder().decodeBytes(zipBytes);
    final targetDb = File(targetDbFilePath);
    await targetDb.parent.create(recursive: true);
    // Stage on the same filesystem so final rename into place is atomic.
    final tmpDir = await targetDb.parent.createTemp('.sbk_restore_');

    try {
      Map<String, dynamic> manifest = const {};
      String? keyAHex;
      final stagedDbPath = p.join(tmpDir.path, 'staged.sqlite');
      final stagedMediaRoot = p.join(tmpDir.path, 'media');
      var hasDb = false;

      for (final entry in archive) {
        if (!entry.isFile) continue;
        final normalized = p.posix.normalize(entry.name);
        if (normalized.startsWith('/') ||
            normalized.startsWith('..') ||
            normalized.contains('/../')) {
          throw const FormatException(
            'Unsafe path detected inside backup archive.',
          );
        }
        final bytes = entry.content as List<int>;
        if (normalized == 'manifest.json') {
          manifest = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
        } else if (normalized == _dbKeyEntry) {
          keyAHex = SecurityCrypto.assertSafePragmaKey(
            utf8.decode(bytes).trim(),
          );
        } else if (normalized == 'shopbill.sqlite') {
          await File(stagedDbPath).writeAsBytes(bytes, flush: true);
          hasDb = true;
        } else if (normalized.startsWith('media/')) {
          final rel = normalized.substring('media/'.length);
          final destPath = p.normalize(p.join(stagedMediaRoot, rel));
          if (!p.isWithin(stagedMediaRoot, destPath)) {
            throw const FormatException('Media path escapes target directory.');
          }
          final outFile = File(destPath);
          await outFile.parent.create(recursive: true);
          await outFile.writeAsBytes(bytes, flush: true);
        }
      }

      if (!hasDb || keyAHex == null) {
        throw const FormatException(
          'Backup is missing database snapshot or encryption key.',
        );
      }

      // 1. Open staged copy with KEY_A, check integrity, switch off WAL, re-key to KEY_B.
      final dbA = sq.sqlite3.open(stagedDbPath);
      try {
        dbA.execute("PRAGMA key = '$keyAHex';");
        _assertIntegrityOk(dbA);
        dbA.execute('PRAGMA journal_mode = DELETE;');
        dbA.execute("PRAGMA rekey = '$safeKeyB';");
      } finally {
        dbA.close();
      }

      // 2. Reopen staged copy with KEY_B and verify it is readable and still encrypted.
      _assertEncryptedSqliteHeader(await File(stagedDbPath).readAsBytes());
      _verifyDbOpensAndPassesIntegrity(stagedDbPath, safeKeyB);

      // 2b. Preserve earliest trial start and latest last_seen across restore
      // so restoring an older backup never resets the trial or rewinds the clock.
      DateTime? existingStart;
      DateTime? existingLastSeen;
      if (await targetDb.exists()) {
        try {
          final oldDb = sq.sqlite3.open(targetDbFilePath);
          try {
            oldDb.execute("PRAGMA key = '$safeKeyB';");
            existingStart = _readSettingDate(oldDb, 'license_trial_start_utc');
            existingLastSeen = _readSettingDate(oldDb, 'license_last_seen_utc');
          } finally {
            oldDb.close();
          }
        } catch (_) {
          // Existing DB unreadable/uninitialized; nothing to preserve.
        }
      }
      if (existingStart != null || existingLastSeen != null) {
        final stagedDb = sq.sqlite3.open(stagedDbPath);
        try {
          stagedDb.execute("PRAGMA key = '$safeKeyB';");
          final stagedStart = _readSettingDate(
            stagedDb,
            'license_trial_start_utc',
          );
          final stagedLast = _readSettingDate(
            stagedDb,
            'license_last_seen_utc',
          );
          final keepStart =
              (existingStart != null &&
                  (stagedStart == null || existingStart.isBefore(stagedStart)))
              ? existingStart
              : stagedStart;
          final keepLast =
              (existingLastSeen != null &&
                  (stagedLast == null || existingLastSeen.isAfter(stagedLast)))
              ? existingLastSeen
              : stagedLast;
          if (keepStart != null) {
            _writeSettingDate(stagedDb, 'license_trial_start_utc', keepStart);
          }
          if (keepLast != null) {
            _writeSettingDate(stagedDb, 'license_last_seen_utc', keepLast);
          }
        } finally {
          stagedDb.close();
        }
      }

      // 3. Only now close live connections, clean old -wal/-shm, backup old DB, and swap.
      if (closeConnections != null) {
        await closeConnections();
      }
      await _deleteWalSidecars(targetDbFilePath);

      final bakFile = File('$targetDbFilePath.bak');
      if (await bakFile.exists()) {
        await bakFile.delete();
      }
      if (await targetDb.exists()) {
        await targetDb.rename(bakFile.path);
      }
      await File(stagedDbPath).rename(targetDbFilePath);

      final stagedMediaDir = Directory(stagedMediaRoot);
      if (await stagedMediaDir.exists()) {
        final mediaRoot = p.normalize(p.absolute(targetMediaDirPath));
        await for (final entity in stagedMediaDir.list(
          recursive: true,
          followLinks: false,
        )) {
          if (entity is! File) continue;
          final rel = p.relative(entity.path, from: stagedMediaRoot);
          final dest = File(p.join(mediaRoot, rel));
          await dest.parent.create(recursive: true);
          await entity.copy(dest.path);
        }
      }

      return manifest;
    } finally {
      if (await tmpDir.exists()) {
        await tmpDir.delete(recursive: true);
      }
    }
  }

  static void _assertEncryptedSqliteHeader(List<int> bytes) {
    if (bytes.length < _sqlitePlainMagic.length) {
      throw const FormatException('Snapshot file is too small to be SQLite.');
    }
    var matchesPlain = true;
    for (var i = 0; i < _sqlitePlainMagic.length; i++) {
      if (bytes[i] != _sqlitePlainMagic[i]) {
        matchesPlain = false;
        break;
      }
    }
    if (matchesPlain) {
      throw StateError('Database snapshot is not encrypted.');
    }
  }

  static void _verifyDbOpensAndPassesIntegrity(String path, String safeKeyHex) {
    final db = sq.sqlite3.open(path);
    try {
      db.execute("PRAGMA key = '$safeKeyHex';");
      _assertIntegrityOk(db);
      db.select('SELECT count(*) FROM sqlite_master;');
    } finally {
      db.close();
    }
  }

  static void _assertIntegrityOk(sq.Database db) {
    final res = db.select('PRAGMA integrity_check;');
    if (res.length != 1 || res.first.columnAt(0) != 'ok') {
      throw const FormatException('Database failed PRAGMA integrity_check.');
    }
  }

  static Future<void> _deleteWalSidecars(String dbPath) async {
    for (final suffix in const ['-wal', '-shm']) {
      final f = File('$dbPath$suffix');
      if (await f.exists()) {
        await f.delete();
      }
    }
  }

  static DateTime? _readSettingDate(sq.Database db, String key) {
    final rows = db.select('SELECT value FROM settings WHERE key = ? LIMIT 1', [
      key,
    ]);
    if (rows.isEmpty) return null;
    final raw = rows.first.columnAt(0) as String?;
    return raw == null ? null : DateTime.tryParse(raw)?.toUtc();
  }

  static void _writeSettingDate(sq.Database db, String key, DateTime utc) {
    final shops = db.select('SELECT id FROM shops LIMIT 1');
    if (shops.isEmpty) return;
    final shopId = shops.first.columnAt(0) as String;
    final now = utc.toUtc().toIso8601String();
    final existing = db.select(
      'SELECT id FROM settings WHERE key = ? LIMIT 1',
      [key],
    );
    if (existing.isEmpty) {
      db.execute(
        'INSERT INTO settings (id, shop_id, key, value, created_at, updated_at, device_id) '
        'VALUES (?, ?, ?, ?, ?, ?, ?)',
        ['license-meta-$key', shopId, key, now, now, now, 'local'],
      );
    } else {
      db.execute(
        'UPDATE settings SET value = ?, updated_at = ? WHERE key = ?',
        [now, now, key],
      );
    }
  }
}
