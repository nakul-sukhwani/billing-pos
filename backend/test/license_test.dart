import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:shopbill_backend/shopbill_backend.dart';
import 'package:test/test.dart';

void main() {
  test(
    'Ed25519 offline token verifies validly and rejects tamper, wrong device, expiry, and rollback',
    () async {
      final ed = Ed25519();
      final keyPair = await ed.newKeyPair();
      final pubKey = await keyPair.extractPublicKey();
      final pubB64 = base64Encode(pubKey.bytes);

      final now = DateTime.utc(2026, 12, 23, 12);
      final payload = LicensePayload(
        version: 1,
        licenseKey: 'SB-TEST-0001',
        email: 'owner@shop.test',
        plan: LicensePlan.syncPro,
        deviceId: 'DEV-AAA111',
        issuedAt: now.toIso8601String(),
        expiresAt: now.add(const Duration(days: 30)).toIso8601String(),
      );
      final sig = await ed.sign(
        utf8.encode(payload.toCanonicalJson()),
        keyPair: keyPair,
      );
      final token = LicenseToken(
        payload: payload,
        signatureB64: base64Encode(sig.bytes),
      );

      final valid = await LicenseVerifier.verifyOfflineToken(
        token: token,
        expectedDeviceId: 'DEV-AAA111',
        publicKeyB64: pubB64,
        nowUtc: now,
      );
      expect(valid.kind, LicenseStateKind.activePaid);
      expect(valid.canWrite, isTrue);
      expect(valid.canUseCloudSync, isTrue);

      // Tampered plan fails signature check
      final tamperedToken = LicenseToken(
        payload: LicensePayload(
          version: 1,
          licenseKey: payload.licenseKey,
          email: payload.email,
          plan: LicensePlan.desktopOnly,
          deviceId: payload.deviceId,
          issuedAt: payload.issuedAt,
          expiresAt: payload.expiresAt,
        ),
        signatureB64: token.signatureB64,
      );
      final tampered = await LicenseVerifier.verifyOfflineToken(
        token: tamperedToken,
        expectedDeviceId: 'DEV-AAA111',
        publicKeyB64: pubB64,
        nowUtc: now,
      );
      expect(tampered.kind, LicenseStateKind.tampered);
      expect(tampered.canWrite, isFalse);

      // Wrong device rejected
      final wrongDev = await LicenseVerifier.verifyOfflineToken(
        token: token,
        expectedDeviceId: 'DEV-BBB222',
        publicKeyB64: pubB64,
        nowUtc: now,
      );
      expect(wrongDev.kind, LicenseStateKind.unlicensed);

      // Expired token -> read-only (GST export preserved)
      final expired = await LicenseVerifier.verifyOfflineToken(
        token: token,
        expectedDeviceId: 'DEV-AAA111',
        publicKeyB64: pubB64,
        nowUtc: now.add(const Duration(days: 31)),
      );
      expect(expired.kind, LicenseStateKind.expired);
      expect(expired.isReadOnly, isTrue);
      expect(expired.canWrite, isFalse);

      // Gross clock rollback >24h rejected
      final rollback = await LicenseVerifier.verifyOfflineToken(
        token: token,
        expectedDeviceId: 'DEV-AAA111',
        publicKeyB64: pubB64,
        nowUtc: now,
        lastSeenUtc: now.add(const Duration(hours: 30)),
      );
      expect(rollback.kind, LicenseStateKind.tampered);

      // Unknown plan key throws instead of silently defaulting to desktopOnly
      expect(() => LicensePlan.fromKey('unknown_tier'), throwsFormatException);

      // Signed token with non-empty unparseable expires_at is rejected as tampered
      final badExpPayload = LicensePayload(
        version: 1,
        licenseKey: payload.licenseKey,
        email: payload.email,
        plan: payload.plan,
        deviceId: payload.deviceId,
        issuedAt: payload.issuedAt,
        expiresAt: 'not-a-timestamp',
      );
      final badExpSig = await ed.sign(
        utf8.encode(badExpPayload.toCanonicalJson()),
        keyPair: keyPair,
      );
      final badExp = await LicenseVerifier.verifyOfflineToken(
        token: LicenseToken(
          payload: badExpPayload,
          signatureB64: base64Encode(badExpSig.bytes),
        ),
        expectedDeviceId: 'DEV-AAA111',
        publicKeyB64: pubB64,
        nowUtc: now,
      );
      expect(badExp.kind, LicenseStateKind.tampered);
      expect(badExp.canWrite, isFalse);
    },
  );

  test('7-day free trial counts remaining days and expires read-only', () {
    final start = DateTime.utc(2026, 12, 1);
    final day2 = LicenseVerifier.evaluateTrial(
      trialStartUtc: start,
      nowUtc: start.add(const Duration(days: 1, hours: 12)),
    );
    expect(day2.kind, LicenseStateKind.activeTrial);
    expect(day2.canWrite, isTrue);
    expect(day2.trialDaysRemaining, 6);

    final day8 = LicenseVerifier.evaluateTrial(
      trialStartUtc: start,
      nowUtc: start.add(const Duration(days: 8)),
    );
    expect(day8.kind, LicenseStateKind.expired);
    expect(day8.isReadOnly, isTrue);
    expect(day8.canWrite, isFalse);
  });

  test(
    'frozen clock reset to day 2 before every launch still expires trial via effectiveNow + monotonic elapsed',
    () {
      final trialStart = DateTime.utc(2026, 12, 1);
      final frozenDay2 = trialStart.add(const Duration(days: 2));
      var lastSeen = frozenDay2;

      // Simulate 11 launches of 12h usage each, resetting the PC clock back to day 2 every morning.
      LicenseStatus? status;
      for (var session = 0; session < 11; session++) {
        final effectiveNow = LicenseVerifier.computeEffectiveNow(
          wallNowUtc: frozenDay2,
          lastSeenUtc: lastSeen,
          monotonicElapsed: const Duration(hours: 12),
        );
        status = LicenseVerifier.evaluateTrial(
          trialStartUtc: trialStart,
          nowUtc: frozenDay2,
          lastSeenUtc: lastSeen,
          monotonicElapsed: const Duration(hours: 12),
        );
        if (effectiveNow.isAfter(lastSeen)) lastSeen = effectiveNow;
      }

      // 2 days + 11 * 12h = 7.5 days -> trial MUST be expired even though wall clock stayed on day 2!
      expect(status!.kind, LicenseStateKind.expired);
      expect(status.canWrite, isFalse);
      expect(status.isReadOnly, isTrue);

      // Honest shop with wrong PC clock / dead CMOS battery keeps read-only access
      // and one trusted online check clears the rollback lock.
      final rolledBack = LicenseVerifier.evaluateTrial(
        trialStartUtc: trialStart,
        nowUtc: trialStart,
        lastSeenUtc: trialStart.add(const Duration(days: 3)),
      );
      expect(rolledBack.kind, LicenseStateKind.tampered);
      expect(rolledBack.isReadOnly, isTrue);

      final clearedOnline = LicenseVerifier.evaluateTrial(
        trialStartUtc: trialStart,
        nowUtc: trialStart.add(const Duration(days: 3)),
        lastSeenUtc: trialStart.add(const Duration(days: 5)),
        trustedServerTime: true,
      );
      expect(clearedOnline.kind, LicenseStateKind.activeTrial);
      expect(clearedOnline.canWrite, isTrue);
    },
  );

  test(
    'token copied with all keyring entries to a second machine refuses to bill, and grace period works',
    () async {
      final ed = Ed25519();
      final keyPair = await ed.newKeyPair();
      final pubB64 = base64Encode((await keyPair.extractPublicKey()).bytes);

      final devA = await LicenseVerifier.deriveDeviceId('linux:machine-id-a');
      final devB = await LicenseVerifier.deriveDeviceId('linux:machine-id-b');
      expect(devA, isNot(devB));
      expect(
        devA.length,
        20,
      ); // 'DEV-' + 16 hex chars (64-bit truncated SHA-256)

      // CSPRNG key generator produces 128 bits (32 hex chars) of randomness.
      final k1 = LicenseVerifier.generateRandomKey(prefix: 'SB-ACT');
      final k2 = LicenseVerifier.generateRandomKey(prefix: 'SB-ACT');
      expect(k1, isNot(k2));
      expect(k1.substring('SB-ACT-'.length).replaceAll('-', '').length, 32);

      // CSPRNG key generator produces 128 bits (32 hex chars) of randomness.
      final k1 = LicenseVerifier.generateRandomKey(prefix: 'SB-ACT');
      final k2 = LicenseVerifier.generateRandomKey(prefix: 'SB-ACT');
      expect(k1, isNot(k2));
      expect(
        k1.substring('SB-ACT-'.length).replaceAll('-', '').length,
        32,
      );

      final now = DateTime.utc(2026, 12, 1);
      final payload = LicensePayload(
        version: 1,
        licenseKey: 'SB-SER-CLONE',
        email: 'owner@shop.test',
        plan: LicensePlan.desktopOnly,
        deviceId: devA,
        issuedAt: now.toIso8601String(),
        expiresAt: now.add(const Duration(days: 30)).toIso8601String(),
      );
      final sig = await ed.sign(
        utf8.encode(payload.toCanonicalJson()),
        keyPair: keyPair,
      );
      final token = LicenseToken(
        payload: payload,
        signatureB64: base64Encode(sig.bytes),
      );

      // On Machine B, derived ID != token's device_id -> refuses to bill, read-only stays open.
      final clonedCheck = await LicenseVerifier.verifyOfflineToken(
        token: token,
        expectedDeviceId: devB,
        publicKeyB64: pubB64,
        nowUtc: now,
      );
      expect(clonedCheck.kind, LicenseStateKind.unlicensed);
      expect(clonedCheck.canWrite, isFalse);
      expect(clonedCheck.isReadOnly, isTrue);

      // Day 32 with 7-day grace -> still activePaid with inGracePeriod = true.
      final inGrace = await LicenseVerifier.verifyOfflineToken(
        token: token,
        expectedDeviceId: devA,
        publicKeyB64: pubB64,
        nowUtc: now.add(const Duration(days: 32)),
        gracePeriod: const Duration(days: kRenewalGraceDays),
      );
      expect(inGrace.kind, LicenseStateKind.activePaid);
      expect(inGrace.canWrite, isTrue);
      expect(inGrace.inGracePeriod, isTrue);

      // Day 38 (past 30d + 7d grace) -> expired read-only.
      final afterGrace = await LicenseVerifier.verifyOfflineToken(
        token: token,
        expectedDeviceId: devA,
        publicKeyB64: pubB64,
        nowUtc: now.add(const Duration(days: 38)),
        gracePeriod: const Duration(days: kRenewalGraceDays),
      );
      expect(afterGrace.kind, LicenseStateKind.expired);
      expect(afterGrace.canWrite, isFalse);
    },
  );

  test(
    'token copied with all keyring entries to a second machine refuses to bill, and grace period works',
    () async {
      final ed = Ed25519();
      final keyPair = await ed.newKeyPair();
      final pubB64 = base64Encode((await keyPair.extractPublicKey()).bytes);

      final devA = await LicenseVerifier.deriveDeviceId('linux:machine-id-a');
      final devB = await LicenseVerifier.deriveDeviceId('linux:machine-id-b');
      expect(devA, isNot(devB));
      expect(
        devA.length,
        20,
      ); // 'DEV-' + 16 hex chars (64-bit truncated SHA-256)

      final now = DateTime.utc(2026, 12, 1);
      final payload = LicensePayload(
        version: 1,
        licenseKey: 'SB-SER-CLONE',
        email: 'owner@shop.test',
        plan: LicensePlan.desktopOnly,
        deviceId: devA,
        issuedAt: now.toIso8601String(),
        expiresAt: now.add(const Duration(days: 30)).toIso8601String(),
      );
      final sig = await ed.sign(
        utf8.encode(payload.toCanonicalJson()),
        keyPair: keyPair,
      );
      final token = LicenseToken(
        payload: payload,
        signatureB64: base64Encode(sig.bytes),
      );

      // On Machine B, derived ID != token's device_id -> refuses to bill, read-only stays open.
      final clonedCheck = await LicenseVerifier.verifyOfflineToken(
        token: token,
        expectedDeviceId: devB,
        publicKeyB64: pubB64,
        nowUtc: now,
      );
      expect(clonedCheck.kind, LicenseStateKind.unlicensed);
      expect(clonedCheck.canWrite, isFalse);
      expect(clonedCheck.isReadOnly, isTrue);

      // Day 32 with 7-day grace -> still activePaid with inGracePeriod = true.
      final inGrace = await LicenseVerifier.verifyOfflineToken(
        token: token,
        expectedDeviceId: devA,
        publicKeyB64: pubB64,
        nowUtc: now.add(const Duration(days: 32)),
        gracePeriod: const Duration(days: kRenewalGraceDays),
      );
      expect(inGrace.kind, LicenseStateKind.activePaid);
      expect(inGrace.canWrite, isTrue);
      expect(inGrace.inGracePeriod, isTrue);

      // Day 38 (past 30d + 7d grace) -> expired read-only.
      final afterGrace = await LicenseVerifier.verifyOfflineToken(
        token: token,
        expectedDeviceId: devA,
        publicKeyB64: pubB64,
        nowUtc: now.add(const Duration(days: 38)),
        gracePeriod: const Duration(days: kRenewalGraceDays),
      );
      expect(afterGrace.kind, LicenseStateKind.expired);
      expect(afterGrace.canWrite, isFalse);
    },
  );

  test(
    'LicenseService handles Email OTP, activation, 409 device limit, and transfer',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) async {
        final path = req.uri.path;
        final body =
            jsonDecode(await utf8.decodeStream(req)) as Map<String, dynamic>;
        req.response.headers.contentType = ContentType.json;

        if (path == '/auth/v1/otp') {
          req.response.write(jsonEncode({}));
        } else if (path == '/auth/v1/verify') {
          req.response.write(
            jsonEncode({
              'access_token': 'jwt-1',
              'refresh_token': 'ref-1',
              'user': {'id': 'u1', 'email': body['email']},
            }),
          );
        } else if (path == '/functions/v1/activate-license') {
          if (body['action'] == 'activate' && body['device_id'] == 'DEV-NEW') {
            req.response.statusCode = 409;
            req.response.write(
              jsonEncode({
                'error': 'License already active on 1/1 device(s).',
                'devices': [
                  {
                    'device_id': 'DEV-OLD',
                    'platform': 'linux',
                    'device_label': 'Shop PC',
                  },
                ],
              }),
            );
          } else {
            req.response.write(
              jsonEncode({
                'payload': {
                  'v': 1,
                  'license_key': body['license_key'],
                  'email': 'owner@shop.test',
                  'plan': 'desktop_only',
                  'device_id': body['device_id'],
                  'issued_at': '2026-12-23T12:00:00.000Z',
                  'expires_at': null,
                },
                'sig': 'c2ln',
              }),
            );
          }
        }
        await req.response.close();
      });

      final svc = LicenseService(
        projectUrl: 'http://127.0.0.1:${server.port}',
        anonKey: 'anon-test',
      );
      try {
        await svc.sendEmailOtp(email: 'owner@shop.test');
        final session = await svc.verifyEmailOtp(
          email: 'owner@shop.test',
          otpCode: '123456',
        );
        expect(session.accessToken, 'jwt-1');

        await expectLater(
          svc.activateLicense(
            session: session,
            licenseKey: 'SB-1111-2222',
            deviceId: 'DEV-NEW',
            platform: 'android',
          ),
          throwsA(isA<DeviceLimitException>()),
        );

        final transferred = await svc.transferLicense(
          session: session,
          licenseKey: 'SB-1111-2222',
          oldDeviceId: 'DEV-OLD',
          newDeviceId: 'DEV-NEW',
          platform: 'android',
        );
        expect(transferred.payload.deviceId, 'DEV-NEW');
      } finally {
        svc.close();
        await server.close(force: true);
      }
    },
  );

  test(
    'LicenseService.activateWithKeys verifies both keys without Bearer JWT and rejects wrong/reused keys',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) async {
        final auth = req.headers.value('authorization');
        expect(auth, isNull);
        final body =
            jsonDecode(await utf8.decodeStream(req)) as Map<String, dynamic>;
        expect(body['action'], 'activate_key');
        req.response.headers.contentType = ContentType.json;

        if (body['license_key'] != 'SB-SER-1001' ||
            body['activation_key'] != 'SB-ACT-2002') {
          req.response.statusCode = 403;
          req.response.write(
            jsonEncode({'error': 'Invalid serial or activation key.'}),
          );
        } else if (body['device_id'] == 'DEV-OTHER') {
          req.response.statusCode = 409;
          req.response.write(
            jsonEncode({
              'error':
                  'This license is permanently allocated to another device.',
            }),
          );
        } else {
          req.response.write(
            jsonEncode({
              'payload': {
                'v': 1,
                'license_key': body['license_key'],
                'email': '',
                'plan': 'desktop_only',
                'device_id': body['device_id'],
                'issued_at': '2026-12-23T12:00:00.000Z',
                'expires_at': null,
              },
              'sig': 'c2ln',
              'company_profile': {
                'name': 'Sharma Traders',
                'owner_name': 'Rajesh Sharma',
                'phone': '9876543210',
                'email': 'owner@sharma.test',
                'address': '12 Main Market',
                'state_code': '09',
                'gstin': '09abcde1234f1z5',
              },
            }),
          );
        }
        await req.response.close();
      });

      final svc = LicenseService(
        projectUrl: 'http://127.0.0.1:${server.port}',
        anonKey: 'anon-test',
      );
      try {
        expect(
          () => svc.activateWithKeys(
            serialKey: 'SB-SER-1001',
            activationKey: '',
            deviceId: 'DEV-1',
            platform: 'linux',
          ),
          throwsArgumentError,
        );

        await expectLater(
          svc.activateWithKeys(
            serialKey: 'SB-SER-1001',
            activationKey: 'WRONG-KEY',
            deviceId: 'DEV-1',
            platform: 'linux',
          ),
          throwsA(isA<SyncException>()),
        );

        final res = await svc.activateWithKeys(
          serialKey: ' sb-ser-1001 ',
          activationKey: ' sb-act-2002 ',
          deviceId: 'DEV-1',
          platform: 'linux',
        );
        expect(res.token.payload.licenseKey, 'SB-SER-1001');
        expect(res.token.payload.deviceId, 'DEV-1');
        expect(res.companyProfile, isNotNull);
        expect(res.companyProfile!.name, 'Sharma Traders');
        expect(res.companyProfile!.ownerName, 'Rajesh Sharma');
        expect(res.companyProfile!.gstin, '09ABCDE1234F1Z5');
        expect(res.companyProfile!.stateCode, '09');

        await expectLater(
          svc.activateWithKeys(
            serialKey: 'SB-SER-1001',
            activationKey: 'SB-ACT-2002',
            deviceId: 'DEV-OTHER',
            platform: 'linux',
          ),
          throwsA(isA<DeviceLimitException>()),
        );
      } finally {
        svc.close();
        await server.close(force: true);
      }
    },
  );

  test(
    'LicenseService.allocateSeriesCode returns unused series code for second device',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) async {
        final body =
            jsonDecode(await utf8.decodeStream(req)) as Map<String, dynamic>;
        expect(body['action'], 'allocate_series');
        expect(body['exclude_series'], 'A');
        req.response.headers.contentType = ContentType.json;
        req.response.write(jsonEncode({'series_code': 'B'}));
        await req.response.close();
      });

      final svc = LicenseService(
        projectUrl: 'http://127.0.0.1:${server.port}',
        anonKey: 'anon-test',
      );
      try {
        final code = await svc.allocateSeriesCode(
          licenseKey: 'SB-SER-1001',
          activationKey: 'SB-ACT-2002',
          deviceId: 'DEV-2',
          platform: 'linux',
          excludeSeries: 'A',
        );
        expect(code, 'B');
      } finally {
        svc.close();
        await server.close(force: true);
      }
    },
  );
}
