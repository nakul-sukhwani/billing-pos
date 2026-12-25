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
      expect(
        () => SecurityCrypto.assertStrongBackupPassword('weakpass'),
        throwsArgumentError,
      );
      expect(
        () => SecurityCrypto.assertStrongBackupPassword('alllowercase1!'),
        throwsArgumentError,
      );
      expect(
        () => SecurityCrypto.assertStrongBackupPassword('NoSymbol1234'),
        throwsArgumentError,
      );
    });
  });

  group('BackupService', () {
    test(
      'restores SB02 backup on a fresh OS user (different KEY_B) and opens invoices',
      () async {
        final tmp = await Directory.systemTemp.createTemp('shopbill_rekey_');
        try {
          final keyA = SecurityCrypto.generateDatabaseKeyHex();
          final keyB = SecurityCrypto.generateDatabaseKeyHex();
          final srcDbPath = p.join(tmp.path, 'machine_a', 'shopbill.sqlite');
          final srcMedia = p.join(tmp.path, 'machine_a', 'media');
          final backupFile = p.join(tmp.path, 'pen_drive', 'backup.sbk');
          await Directory(p.dirname(srcDbPath)).create(recursive: true);
          await Directory(p.join(srcMedia, 'logos')).create(recursive: true);
          await File(
            p.join(srcMedia, 'logos', 'logo.png'),
          ).writeAsString('png-stub');

          // Machine A creates an invoice in a WAL-mode encrypted DB.
          final dbA = AppDatabase.openEncrypted(
            file: File(srcDbPath),
            encryptionKeyHex: keyA,
          );
          final storeA = ShopBillStore(db: dbA, deviceId: 'machine-a');
          final adminA = await storeA.registerInitialAdmin(
            shopName: 'Kureel Traders',
            username: 'owner',
            fullName: 'Owner',
            password: 'OwnerPassword1',
          );
          await storeA.seedSampleCatalogIfEmpty(adminA);
          final items = await storeA.listProducts();
          final inv = await storeA.saveInvoice(
            actor: adminA,
            cart: [CartLineDraft(product: items.first, qtyMilli: 1000)],
            docMode: DocMode.taxInvoice,
            supplyType: SupplyType.intra,
            paidPaise: 50000,
          );

          const service = BackupService();
          final manifest = await service.createEncryptedBackup(
            dbFilePath: srcDbPath,
            mediaDirPath: srcMedia,
            outputFilePath: backupFile,
            password: 'RestorePassword#1',
            deviceId: 'machine-a',
            encryptionKeyHex: keyA,
            liveDb: dbA,
          );
          await dbA.close();
          expect(manifest.fileCount, 2);
          final encHeader = utf8.decode(
            (await File(backupFile).readAsBytes()).sublist(0, 4),
          );
          expect(encHeader, 'SB02');

          // Machine B has an empty keyring -> fresh KEY_B and existing empty DB.
          final dstDbPath = p.join(tmp.path, 'machine_b', 'shopbill.sqlite');
          final dstMedia = p.join(tmp.path, 'machine_b', 'media');
          await Directory(p.dirname(dstDbPath)).create(recursive: true);
          final dbBInit = AppDatabase.openEncrypted(
            file: File(dstDbPath),
            encryptionKeyHex: keyB,
          );
          final storeBInit = ShopBillStore(db: dbBInit, deviceId: 'machine-b');
          await storeBInit.setSetting('marker', 'old-machine-b');

          final outManifest = await service.restoreEncryptedBackup(
            backupFilePath: backupFile,
            password: 'RestorePassword#1',
            targetDbFilePath: dstDbPath,
            targetMediaDirPath: dstMedia,
            targetEncryptionKeyHex: keyB,
            closeConnections: dbBInit.close,
          );
          expect(outManifest['device_id'], 'machine-a');

          // Reopen on Machine B with KEY_B -> invoices open cleanly!
          final dbBRestored = AppDatabase.openEncrypted(
            file: File(dstDbPath),
            encryptionKeyHex: keyB,
          );
          final storeBRestored = ShopBillStore(
            db: dbBRestored,
            deviceId: 'machine-b',
          );
          final invoices = await storeBRestored.listInvoices();
          expect(invoices.length, 1);
          expect(invoices.first.invoiceNumber, inv.invoiceNumber);
          expect(
            await File(p.join(dstMedia, 'logos', 'logo.png')).readAsString(),
            'png-stub',
          );
          await dbBRestored.close();
        } finally {
          await tmp.delete(recursive: true);
        }
      },
    );

    test(
      'wrong password or damaged backup leaves current database untouched',
      () async {
        final tmp = await Directory.systemTemp.createTemp('shopbill_fail_');
        try {
          final keyA = SecurityCrypto.generateDatabaseKeyHex();
          final keyB = SecurityCrypto.generateDatabaseKeyHex();
          final srcDbPath = p.join(tmp.path, 'src.sqlite');
          final dstDbPath = p.join(tmp.path, 'dst.sqlite');
          final backupFile = p.join(tmp.path, 'backup.sbk');

          final dbA = AppDatabase.openEncrypted(
            file: File(srcDbPath),
            encryptionKeyHex: keyA,
          );
          final storeA = ShopBillStore(db: dbA, deviceId: 'pc-a');
          await storeA.setSetting('marker', 'from-backup');
          const service = BackupService();
          await service.createEncryptedBackup(
            dbFilePath: srcDbPath,
            mediaDirPath: p.join(tmp.path, 'empty_media'),
            outputFilePath: backupFile,
            password: 'ValidBackup#2026',
            deviceId: 'pc-a',
            encryptionKeyHex: keyA,
            liveDb: dbA,
          );
          await dbA.close();

          final dbB = AppDatabase.openEncrypted(
            file: File(dstDbPath),
            encryptionKeyHex: keyB,
          );
          final storeB = ShopBillStore(db: dbB, deviceId: 'pc-b');
          await storeB.setSetting('marker', 'keep-current-data');
          await dbB.close();

          // 1. Wrong password fails without touching dstDbPath
          await expectLater(
            service.restoreEncryptedBackup(
              backupFilePath: backupFile,
              password: 'WrongPassword#2026',
              targetDbFilePath: dstDbPath,
              targetMediaDirPath: p.join(tmp.path, 'dst_media'),
              targetEncryptionKeyHex: keyB,
            ),
            throwsA(isA<Object>()),
          );

          // 2. Damaged backup bytes fail without touching dstDbPath
          final damagedPath = p.join(tmp.path, 'damaged.sbk');
          final bytes = await File(backupFile).readAsBytes();
          bytes[bytes.length - 5] ^= 0xFF;
          await File(damagedPath).writeAsBytes(bytes);
          await expectLater(
            service.restoreEncryptedBackup(
              backupFilePath: damagedPath,
              password: 'ValidBackup#2026',
              targetDbFilePath: dstDbPath,
              targetMediaDirPath: p.join(tmp.path, 'dst_media'),
              targetEncryptionKeyHex: keyB,
            ),
            throwsA(isA<Object>()),
          );

          final dbCheck = AppDatabase.openEncrypted(
            file: File(dstDbPath),
            encryptionKeyHex: keyB,
          );
          expect(
            await ShopBillStore(
              db: dbCheck,
              deviceId: 'pc-b',
            ).getSetting('marker'),
            'keep-current-data',
          );
          await dbCheck.close();
        } finally {
          await tmp.delete(recursive: true);
        }
      },
    );

    test(
      'app killed mid-restore still starts cleanly with old or new data',
      () async {
        final tmp = await Directory.systemTemp.createTemp('shopbill_crash_');
        try {
          final keyB = SecurityCrypto.generateDatabaseKeyHex();
          final dstDbPath = p.join(tmp.path, 'shopbill.sqlite');

          final dbOld = AppDatabase.openEncrypted(
            file: File(dstDbPath),
            encryptionKeyHex: keyB,
          );
          await ShopBillStore(
            db: dbOld,
            deviceId: 'pc-b',
          ).setSetting('marker', 'old-data');
          await dbOld.close();

          // Simulate crash right after renaming shopbill.sqlite -> shopbill.sqlite.bak
          // and before renaming staged.sqlite -> shopbill.sqlite.
          await File(dstDbPath).rename('$dstDbPath.bak');
          await File('$dstDbPath-wal').writeAsString('stale-wal');

          await BackupService.recoverInterruptedRestore(dstDbPath);
          expect(await File(dstDbPath).exists(), isTrue);
          expect(await File('$dstDbPath-wal').exists(), isFalse);

          final dbRecovered = AppDatabase.openEncrypted(
            file: File(dstDbPath),
            encryptionKeyHex: keyB,
          );
          expect(
            await ShopBillStore(
              db: dbRecovered,
              deviceId: 'pc-b',
            ).getSetting('marker'),
            'old-data',
          );
          await dbRecovered.close();
        } finally {
          await tmp.delete(recursive: true);
        }
      },
    );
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
