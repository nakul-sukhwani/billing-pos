/// Password-encrypted `.zip` backup & restore service (AES-256-GCM + PBKDF2).
library;

import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;

import '../../domain/entities.dart';
import '../crypto/security.dart';

class BackupService {
  const BackupService({this.appVersion = '0.1.0', this.schemaVersion = 1});

  final String appVersion;
  final int schemaVersion;

  /// Bundles database file + media folder + `manifest.json` into a compressed zip,
  /// encrypts it with [password], and writes to [outputFilePath].
  Future<BackupManifest> createEncryptedBackup({
    required String dbFilePath,
    required String mediaDirPath,
    required String outputFilePath,
    required String password,
    required String deviceId,
  }) async {
    final archive = Archive();
    var fileCount = 0;
    var uncompressedBytes = 0;

    final dbFile = File(dbFilePath);
    if (await dbFile.exists()) {
      final bytes = await dbFile.readAsBytes();
      archive.addFile(ArchiveFile('shopbill.sqlite', bytes.length, bytes));
      fileCount += 1;
      uncompressedBytes += bytes.length;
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

    final outFile = File(outputFilePath);
    await outFile.parent.create(recursive: true);
    await outFile.writeAsBytes(encrypted, flush: true);
    return manifest;
  }

  /// Decrypts and safely restores a `.sbk` encrypted backup into target paths.
  /// Rejects path traversal entries (Zip Slip).
  Future<Map<String, dynamic>> restoreEncryptedBackup({
    required String backupFilePath,
    required String password,
    required String targetDbFilePath,
    required String targetMediaDirPath,
  }) async {
    final encrypted = await File(backupFilePath).readAsBytes();
    final zipBytes = await SecurityCrypto.decryptBackupBytes(
      encryptedBytes: encrypted,
      password: password,
    );

    final archive = ZipDecoder().decodeBytes(zipBytes);
    Map<String, dynamic> manifest = const {};
    final mediaRoot = p.normalize(p.absolute(targetMediaDirPath));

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
      } else if (normalized == 'shopbill.sqlite') {
        final target = File(targetDbFilePath);
        await target.parent.create(recursive: true);
        await target.writeAsBytes(bytes, flush: true);
      } else if (normalized.startsWith('media/')) {
        final rel = normalized.substring('media/'.length);
        final destPath = p.normalize(p.join(mediaRoot, rel));
        if (!p.isWithin(mediaRoot, destPath)) {
          throw const FormatException('Media path escapes target directory.');
        }
        final outFile = File(destPath);
        await outFile.parent.create(recursive: true);
        await outFile.writeAsBytes(bytes, flush: true);
      }
    }
    return manifest;
  }
}
