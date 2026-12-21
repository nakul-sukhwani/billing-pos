import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:shopbill_backend/shopbill_backend.dart';
import 'package:test/test.dart';

void main() {
  group('SecurityCrypto', () {
    test('generates safe 64-hex database key and rejects injection', () {
      final key = SecurityCrypto.generateDatabaseKeyHex();
      expect(SecurityCrypto.assertSafePragmaKey(key), key);
      expect(
        () =>
            SecurityCrypto.assertSafePragmaKey("abc'; DROP TABLE invoices;--"),
        throwsArgumentError,
      );
    });

    test('hashes and verifies password with PBKDF2-HMAC-SHA256', () async {
      final hashed = await SecurityCrypto.hashPassword('ShopOwner@2026');
      expect(
        await SecurityCrypto.verifyPassword(
          password: 'ShopOwner@2026',
          storedHashB64: hashed.hashB64,
          storedSaltB64: hashed.saltB64,
        ),
        isTrue,
      );
      expect(
        await SecurityCrypto.verifyPassword(
          password: 'WrongPassword',
          storedHashB64: hashed.hashB64,
          storedSaltB64: hashed.saltB64,
        ),
        isFalse,
      );
    });

    test('encrypts and decrypts backup bytes via AES-256-GCM', () async {
      final plain = utf8.encode('shopbill-encrypted-payload');
      final enc = await SecurityCrypto.encryptBackupBytes(
        plainBytes: plain,
        password: 'BackupPassword#99',
      );
      final dec = await SecurityCrypto.decryptBackupBytes(
        encryptedBytes: enc,
        password: 'BackupPassword#99',
      );
      expect(dec, plain);
      expect(
        () => SecurityCrypto.decryptBackupBytes(
          encryptedBytes: enc,
          password: 'WrongPassword#99',
        ),
        throwsA(isA<Object>()),
      );
    });
  });

  group('BackupService', () {
    test('creates and restores an encrypted backup zip', () async {
      final tmp = await Directory.systemTemp.createTemp('shopbill_test_');
      try {
        final dbPath = p.join(tmp.path, 'shopbill.sqlite');
        final mediaDir = p.join(tmp.path, 'media');
        final backupFile = p.join(tmp.path, 'backup.sbk');
        await File(dbPath).writeAsString('sqlite-bytes-stub');
        await Directory(p.join(mediaDir, 'logos')).create(recursive: true);
        await File(
          p.join(mediaDir, 'logos', 'logo.png'),
        ).writeAsString('png-stub');

        const service = BackupService();
        final manifest = await service.createEncryptedBackup(
          dbFilePath: dbPath,
          mediaDirPath: mediaDir,
          outputFilePath: backupFile,
          password: 'RestorePassword#1',
          deviceId: 'test-device',
        );
        expect(manifest.fileCount, 2);

        final restoreDb = p.join(tmp.path, 'restored', 'shopbill.sqlite');
        final restoreMedia = p.join(tmp.path, 'restored', 'media');
        final outManifest = await service.restoreEncryptedBackup(
          backupFilePath: backupFile,
          password: 'RestorePassword#1',
          targetDbFilePath: restoreDb,
          targetMediaDirPath: restoreMedia,
        );
        expect(outManifest['device_id'], 'test-device');
        expect(await File(restoreDb).readAsString(), 'sqlite-bytes-stub');
        expect(
          await File(p.join(restoreMedia, 'logos', 'logo.png')).readAsString(),
          'png-stub',
        );
      } finally {
        await tmp.delete(recursive: true);
      }
    });
  });

  group('ShopBillStore (in-memory sqlite)', () {
    test(
      'enforces setup, sequential invoice numbering, stock ledger, and cancel',
      () async {
        final db = AppDatabase.inMemoryForTests();
        final store = ShopBillStore(db: db, deviceId: 'pc-test');
        try {
          final admin = await store.registerInitialAdmin(
            shopName: 'Kureel General Store',
            username: 'owner',
            fullName: 'Shop Owner',
            password: 'OwnerPassword1',
          );
          await store.seedSampleCatalogIfEmpty(admin);
          final products = await store.listProducts();
          expect(products.length, 8);
          final rice = products.firstWhere((p) => p.name.contains('Basmati'));
          final initialStock = rice.stockMilli;

          final inv = await store.saveInvoice(
            actor: admin,
            cart: [CartLineDraft(product: rice, qtyMilli: 2000)],
            docMode: DocMode.taxInvoice,
            supplyType: SupplyType.intra,
            paidPaise: 50000,
          );
          expect(inv.invoiceNumber.endsWith('-00001'), isTrue);
          expect(inv.duePaise, inv.grandTotalPaise - 50000);

          final afterSale = await store.findByBarcode(rice.barcode);
          expect(afterSale!.stockMilli, initialStock - 2000);

          await store.cancelInvoice(
            actor: admin,
            invoiceId: inv.id,
            reason: 'Test cancel',
          );
          final afterCancel = await store.findByBarcode(rice.barcode);
          expect(afterCancel!.stockMilli, initialStock);
          final cns = await store.listCreditNotes();
          expect(cns.length, 1);
        } finally {
          await db.close();
        }
      },
    );

    test(
      'encrypts on-disk SQLite file with sqlite3mc and rejects wrong key',
      () async {
        final tmp = await Directory.systemTemp.createTemp('shopbill_enc_');
        final dbFile = File(p.join(tmp.path, 'encrypted.sqlite'));
        final goodKey = SecurityCrypto.generateDatabaseKeyHex();
        final badKey = SecurityCrypto.generateDatabaseKeyHex();
        try {
          final db1 = AppDatabase.openEncrypted(
            file: dbFile,
            encryptionKeyHex: goodKey,
          );
          final store1 = ShopBillStore(db: db1, deviceId: 'enc-test');
          await store1.setSetting('shop_marker', 'secret-value');
          await db1.close();

          final rawBytes = await dbFile.readAsBytes();
          final rawStr = latin1.decode(rawBytes);
          expect(rawStr.contains('SQLite format 3'), isFalse);
          expect(rawStr.contains('secret-value'), isFalse);

          final db2 = AppDatabase.openEncrypted(
            file: dbFile,
            encryptionKeyHex: goodKey,
          );
          final store2 = ShopBillStore(db: db2, deviceId: 'enc-test');
          expect(await store2.getSetting('shop_marker'), 'secret-value');
          await db2.close();

          final dbBad = AppDatabase.openEncrypted(
            file: dbFile,
            encryptionKeyHex: badKey,
          );
          final storeBad = ShopBillStore(db: dbBad, deviceId: 'enc-test');
          expect(
            () => storeBad.getSetting('shop_marker'),
            throwsA(isA<Object>()),
          );
          await dbBad.close();
        } finally {
          await tmp.delete(recursive: true);
        }
      },
    );
  });
}
