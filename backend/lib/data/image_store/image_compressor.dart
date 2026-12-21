/// Offline image validation, resizing, and EXIF stripping via `package:image`.
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

enum MediaBucket {
  logos(maxDimension: 400, folder: 'logos', preferPng: true),
  signatures(maxDimension: 400, folder: 'signatures', preferPng: true),
  products(maxDimension: 800, folder: 'products', preferPng: false);

  const MediaBucket({
    required this.maxDimension,
    required this.folder,
    required this.preferPng,
  });

  final int maxDimension;
  final String folder;
  final bool preferPng;
}

class ImageStore {
  ImageStore(this.mediaRootDir);

  final String mediaRootDir;
  static const _uuid = Uuid();
  static const int _maxUploadBytes = 8 * 1024 * 1024;

  /// Validates magic bytes, resizes to bucket cap, re-encodes (stripping EXIF),
  /// and saves under a UUID filename. Returns relative path under `mediaRootDir`.
  Future<String> saveCompressed({
    required Uint8List inputBytes,
    required MediaBucket bucket,
  }) async {
    if (inputBytes.isEmpty || inputBytes.length > _maxUploadBytes) {
      throw ArgumentError('Image must be between 1 byte and 8 MB.');
    }
    if (!_hasAllowedMagicBytes(inputBytes)) {
      throw const FormatException(
        'Only PNG, JPEG, or WebP images are supported.',
      );
    }

    final decoded = img.decodeImage(inputBytes);
    if (decoded == null) {
      throw const FormatException('Could not decode image file.');
    }

    final maxSide = bucket.maxDimension;
    final resized = (decoded.width > maxSide || decoded.height > maxSide)
        ? (decoded.width >= decoded.height
              ? img.copyResize(decoded, width: maxSide)
              : img.copyResize(decoded, height: maxSide))
        : decoded;

    final encoded = bucket.preferPng
        ? img.encodePng(resized)
        : img.encodeJpg(resized, quality: 82);
    final ext = bucket.preferPng ? 'png' : 'jpg';
    final fileName = '${_uuid.v4()}.$ext';
    final targetDir = Directory(p.join(mediaRootDir, bucket.folder));
    await targetDir.create(recursive: true);

    final outFile = File(p.join(targetDir.path, fileName));
    await outFile.writeAsBytes(encoded, flush: true);
    return p.join(bucket.folder, fileName);
  }

  static bool _hasAllowedMagicBytes(Uint8List b) {
    if (b.length < 12) return false;
    final isPng = b[0] == 0x89 && b[1] == 0x50 && b[2] == 0x4E && b[3] == 0x47;
    final isJpg = b[0] == 0xFF && b[1] == 0xD8 && b[2] == 0xFF;
    final isWebp =
        b[0] == 0x52 &&
        b[1] == 0x49 &&
        b[2] == 0x46 &&
        b[3] == 0x46 &&
        b[8] == 0x57 &&
        b[9] == 0x45 &&
        b[10] == 0x42 &&
        b[11] == 0x50;
    return isPng || isJpg || isWebp;
  }
}
