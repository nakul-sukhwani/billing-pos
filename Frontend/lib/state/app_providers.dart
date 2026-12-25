/// App-wide Riverpod 3.5 state and bootstrap (zero legacy StateProvider).
library;

import 'dart:async';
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
    required this.seriesCode,
    required this.seriesPendingRegistration,
  });

  final ShopBillStore store;
  final String dbPath;
  final String mediaDir;
  final String backupsDir;
  final String deviceId;
  final String seriesCode;
  final bool seriesPendingRegistration;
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
  await BackupService.recoverInterruptedRestore(dbPath);
  final dbFile = File(dbPath);
  final keyStore = SecureKeyStore();
  final keyHex = await keyStore.getOrCreateDbKeyHex(
    dbAlreadyExists: await dbFile.exists(),
  );
  final deviceId = await keyStore.getOrCreateDeviceId();
  final seriesCode = await keyStore.getOrCreateSeriesCode();
  final seriesPending = await keyStore.isSeriesPendingRegistration();

  final db = AppDatabase.openEncrypted(file: dbFile, encryptionKeyHex: keyHex);
  ref.onDispose(() {
    db.close();
  });

  final store = ShopBillStore(
    db: db,
    deviceId: deviceId,
    seriesCode: seriesCode,
    seriesPendingRegistration: seriesPending,
  );
  return AppEnv(
    store: store,
    dbPath: dbPath,
    mediaDir: mediaDir,
    backupsDir: backupsDir,
    deviceId: deviceId,
    seriesCode: seriesCode,
    seriesPendingRegistration: seriesPending,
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

final Stopwatch _licenseStopwatch = Stopwatch()..start();
Duration _lastLicenseTickElapsed = Duration.zero;

final licenseStatusProvider = FutureProvider<LicenseStatus>((ref) async {
  // Re-evaluate every 2 minutes so a frozen PC clock still advances trial/license time.
  final timer = Timer.periodic(
    const Duration(minutes: 2),
    (_) => ref.invalidateSelf(),
  );
  ref.onDispose(timer.cancel);

  final env = await ref.watch(appEnvProvider.future);
  final keyStore = SecureKeyStore();
  final now = DateTime.now().toUtc();
  final elapsedNow = _licenseStopwatch.elapsed;
  final delta = elapsedNow - _lastLicenseTickElapsed;
  _lastLicenseTickElapsed = elapsedNow;

  final keyringLastSeen = await keyStore.readLastSeenUtc();
  final dbLastSeenRaw = await env.store.getSetting('license_last_seen_utc');
  final dbLastSeen = dbLastSeenRaw == null
      ? null
      : DateTime.tryParse(dbLastSeenRaw)?.toUtc();
  final lastSeen =
      (keyringLastSeen != null &&
          (dbLastSeen == null || keyringLastSeen.isAfter(dbLastSeen)))
      ? keyringLastSeen
      : dbLastSeen;

  final effectiveNow = LicenseVerifier.computeEffectiveNow(
    wallNowUtc: now,
    lastSeenUtc: lastSeen,
    monotonicElapsed: delta,
  );

  final token = await keyStore.readLicenseToken();
  final expectedDeviceId = await keyStore.getOrCreateDeviceId();
  final LicenseStatus status;
  if (token != null) {
    status = await LicenseVerifier.verifyOfflineToken(
      token: token,
      expectedDeviceId: expectedDeviceId,
      nowUtc: now,
      lastSeenUtc: lastSeen,
      monotonicElapsed: delta,
      gracePeriod: const Duration(days: kRenewalGraceDays),
    );
  } else {
    final keyringStart = await keyStore.getOrCreateTrialStartUtc();
    final dbStartRaw = await env.store.getSetting('license_trial_start_utc');
    final dbStart = dbStartRaw == null
        ? null
        : DateTime.tryParse(dbStartRaw)?.toUtc();
    final trialStart = (dbStart != null && dbStart.isBefore(keyringStart))
        ? dbStart
        : keyringStart;
    await env.store.setSetting(
      'license_trial_start_utc',
      trialStart.toIso8601String(),
    );
    status = LicenseVerifier.evaluateTrial(
      trialStartUtc: trialStart,
      nowUtc: now,
      lastSeenUtc: lastSeen,
      monotonicElapsed: delta,
    );
  }

  // Only advance last_seen monotonically in BOTH keyring and encrypted DB.
  if (lastSeen == null || effectiveNow.isAfter(lastSeen)) {
    await keyStore.writeLastSeenUtc(effectiveNow);
    await env.store.setSetting(
      'license_last_seen_utc',
      effectiveNow.toIso8601String(),
    );
  }
  return status;
});
