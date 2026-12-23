/// App-wide Riverpod 3.5 state and bootstrap (zero legacy StateProvider).
library;

import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shopbill_backend/shopbill_backend.dart';

import '../core/i18n/strings.dart';
import '../platform/secure_key_store.dart';

class AppEnv {
  const AppEnv({
    required this.store,
    required this.dbPath,
    required this.mediaDir,
    required this.backupsDir,
    required this.deviceId,
  });

  final ShopBillStore store;
  final String dbPath;
  final String mediaDir;
  final String backupsDir;
  final String deviceId;
}

final appEnvProvider = FutureProvider<AppEnv>((ref) async {
  final docs = await getApplicationDocumentsDirectory();
  final rootDir = p.join(docs.path, 'ShopBill');
  final dataDir = p.join(rootDir, 'data');
  final mediaDir = p.join(rootDir, 'media');
  final backupsDir = p.join(rootDir, 'backups');

  await Directory(dataDir).create(recursive: true);
  await Directory(mediaDir).create(recursive: true);
  await Directory(backupsDir).create(recursive: true);

  final dbPath = p.join(dataDir, 'shopbill.sqlite');
  final dbFile = File(dbPath);
  final keyStore = SecureKeyStore();
  final keyHex = await keyStore.getOrCreateDbKeyHex(
    dbAlreadyExists: await dbFile.exists(),
  );
  final deviceId = await keyStore.getOrCreateDeviceId();

  final db = AppDatabase.openEncrypted(file: dbFile, encryptionKeyHex: keyHex);
  ref.onDispose(() {
    db.close();
  });

  final store = ShopBillStore(db: db, deviceId: deviceId);
  return AppEnv(
    store: store,
    dbPath: dbPath,
    mediaDir: mediaDir,
    backupsDir: backupsDir,
    deviceId: deviceId,
  );
});

class LangNotifier extends Notifier<AppLang> {
  @override
  AppLang build() => AppLang.en;

  void toggle() {
    state = state == AppLang.en ? AppLang.hi : AppLang.en;
  }
}

final langProvider = NotifierProvider<LangNotifier, AppLang>(LangNotifier.new);

class CurrentUserNotifier extends Notifier<AppUser?> {
  @override
  AppUser? build() => null;

  void setUser(AppUser? user) => state = user;
  void signOut() => state = null;
}

final currentUserProvider = NotifierProvider<CurrentUserNotifier, AppUser?>(
  CurrentUserNotifier.new,
);

class NavIndexNotifier extends Notifier<int> {
  @override
  int build() => 0;

  void select(int index) => state = index;
}

final navIndexProvider = NotifierProvider<NavIndexNotifier, int>(
  NavIndexNotifier.new,
);

final dataRevisionProvider = NotifierProvider<DataRevisionNotifier, int>(
  DataRevisionNotifier.new,
);

class DataRevisionNotifier extends Notifier<int> {
  @override
  int build() => 0;

  void bump() => state += 1;
}

final shopProvider = FutureProvider<Shop>((ref) async {
  ref.watch(dataRevisionProvider);
  final env = await ref.watch(appEnvProvider.future);
  return env.store.getShop();
});

final templatesProvider = FutureProvider<List<InvoiceTemplate>>((ref) async {
  ref.watch(dataRevisionProvider);
  final env = await ref.watch(appEnvProvider.future);
  return env.store.listTemplates();
});

final licenseStatusProvider = FutureProvider<LicenseStatus>((ref) async {
  final env = await ref.watch(appEnvProvider.future);
  final keyStore = SecureKeyStore();
  final now = DateTime.now().toUtc();
  final lastSeen = await keyStore.readLastSeenUtc();

  final token = await keyStore.readLicenseToken();
  final LicenseStatus status;
  if (token != null) {
    status = await LicenseVerifier.verifyOfflineToken(
      token: token,
      expectedDeviceId: env.deviceId,
      nowUtc: now,
      lastSeenUtc: lastSeen,
    );
  } else {
    final trialStart = await keyStore.getOrCreateTrialStartUtc();
    status = LicenseVerifier.evaluateTrial(
      trialStartUtc: trialStart,
      nowUtc: now,
      lastSeenUtc: lastSeen,
    );
  }

  // Only advance last_seen monotonically so clock rollback stays detectable.
  if (lastSeen == null || now.isAfter(lastSeen)) {
    await keyStore.writeLastSeenUtc(now);
  }
  return status;
});
