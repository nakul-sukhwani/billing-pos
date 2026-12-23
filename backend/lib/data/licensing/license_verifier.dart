/// Pure-Dart Ed25519 offline license verification + 7-day trial evaluator.
/// Embeds ONLY the public key; private signing key lives exclusively in Supabase Secrets.
library;

import 'dart:convert';

import 'package:cryptography/cryptography.dart';

/// Embedded ShopBill Ed25519 public key (raw 32 bytes, base64).
const String kShopBillLicensePublicKeyB64 =
    'rnpAAiGHxQMXlwj96x/Rh7ORhWLd2kWx0bF0xXCjUkk=';

/// Default Supabase project URL for licensing & optional Cloud Sync.
const String kDefaultSupabaseUrl = 'https://qapfkhuxrmlqydmhlrbe.supabase.co';

/// Optional build-time public/anon key passed via `--dart-define=SUPABASE_ANON_KEY=...`.
const String kDefaultSupabaseAnonKey = String.fromEnvironment(
  'SUPABASE_ANON_KEY',
);

const int kTrialDays = 7;

enum LicensePlan {
  trial('trial', '7-Day Free Trial'),
  desktopOnly('desktop_only', 'Desktop Only'),
  mobileOnly('mobile_only', 'Mobile Only'),
  syncPro('sync_pro', 'Sync Pro (Desktop + Mobile)');

  const LicensePlan(this.key, this.label);
  final String key;
  final String label;

  static LicensePlan fromKey(String raw) => LicensePlan.values.firstWhere(
    (p) => p.key == raw,
    orElse: () => throw FormatException('Unknown license plan: $raw'),
  );

  bool get canUseCloudSync =>
      this == LicensePlan.syncPro || this == LicensePlan.trial;
}

class LicensePayload {
  const LicensePayload({
    required this.version,
    required this.licenseKey,
    required this.email,
    required this.plan,
    required this.deviceId,
    required this.issuedAt,
    this.expiresAt,
  });

  final int version;
  final String licenseKey;
  final String email;
  final LicensePlan plan;
  final String deviceId;
  final String issuedAt;
  final String? expiresAt;

  /// Canonical JSON string used verbatim for Ed25519 signing and verification.
  String toCanonicalJson() => jsonEncode({
    'v': version,
    'license_key': licenseKey,
    'email': email,
    'plan': plan.key,
    'device_id': deviceId,
    'issued_at': issuedAt,
    'expires_at': expiresAt,
  });

  factory LicensePayload.fromJson(Map<String, dynamic> j) => LicensePayload(
    version: (j['v'] as num?)?.toInt() ?? 1,
    licenseKey: (j['license_key'] as String?) ?? '',
    email: (j['email'] as String?) ?? '',
    plan: LicensePlan.fromKey((j['plan'] as String?) ?? ''),
    deviceId: (j['device_id'] as String?) ?? '',
    issuedAt: (j['issued_at'] as String?) ?? '',
    expiresAt: j['expires_at'] as String?,
  );

  Map<String, dynamic> toJson() => {
    'v': version,
    'license_key': licenseKey,
    'email': email,
    'plan': plan.key,
    'device_id': deviceId,
    'issued_at': issuedAt,
    'expires_at': expiresAt,
  };

  String get maskedKey {
    if (licenseKey.length <= 4) return licenseKey;
    return '${licenseKey.substring(0, 3)}••••${licenseKey.substring(licenseKey.length - 4)}';
  }
}

/// Optional company profile carried by a Serial + Activation Key license.
/// Sent outside the signed payload and used to pre-fill local `shops` settings.
class LicenseCompanyProfile {
  const LicenseCompanyProfile({
    this.name = '',
    this.ownerName = '',
    this.phone = '',
    this.email = '',
    this.address = '',
    this.stateCode = '',
    this.gstin = '',
  });

  final String name;
  final String ownerName;
  final String phone;
  final String email;
  final String address;
  final String stateCode;
  final String gstin;

  bool get isEmpty =>
      name.isEmpty &&
      ownerName.isEmpty &&
      phone.isEmpty &&
      email.isEmpty &&
      address.isEmpty &&
      stateCode.isEmpty &&
      gstin.isEmpty;

  factory LicenseCompanyProfile.fromJson(Map<String, dynamic> j) =>
      LicenseCompanyProfile(
        name: ((j['name'] as String?) ?? '').trim(),
        ownerName: ((j['owner_name'] as String?) ?? '').trim(),
        phone: ((j['phone'] as String?) ?? '').trim(),
        email: ((j['email'] as String?) ?? '').trim(),
        address: ((j['address'] as String?) ?? '').trim(),
        stateCode: ((j['state_code'] as String?) ?? '').trim(),
        gstin: ((j['gstin'] as String?) ?? '').trim().toUpperCase(),
      );
}

class LicenseToken {
  const LicenseToken({required this.payload, required this.signatureB64});

  final LicensePayload payload;
  final String signatureB64;

  Map<String, dynamic> toJson() => {
    'payload': payload.toJson(),
    'sig': signatureB64,
  };

  factory LicenseToken.fromJson(Map<String, dynamic> j) => LicenseToken(
    payload: LicensePayload.fromJson(j['payload'] as Map<String, dynamic>),
    signatureB64: (j['sig'] as String?) ?? '',
  );
}

enum LicenseStateKind { activePaid, activeTrial, expired, unlicensed, tampered }

class LicenseStatus {
  const LicenseStatus({
    required this.kind,
    required this.plan,
    this.licenseKeyMasked,
    this.email,
    this.expiresAt,
    this.trialDaysRemaining = 0,
    this.message = '',
  });

  final LicenseStateKind kind;
  final LicensePlan plan;
  final String? licenseKeyMasked;
  final String? email;
  final DateTime? expiresAt;
  final int trialDaysRemaining;
  final String message;

  bool get canWrite =>
      kind == LicenseStateKind.activePaid ||
      kind == LicenseStateKind.activeTrial;
  bool get isReadOnly => kind == LicenseStateKind.expired;
  bool get canUseCloudSync => canWrite && plan.canUseCloudSync;
}

class LicenseVerifier {
  LicenseVerifier._();

  static final Ed25519 _ed25519 = Ed25519();

  /// Verifies an offline signed token with zero network access.
  static Future<LicenseStatus> verifyOfflineToken({
    required LicenseToken token,
    required String expectedDeviceId,
    String publicKeyB64 = kShopBillLicensePublicKeyB64,
    DateTime? nowUtc,
    DateTime? lastSeenUtc,
  }) async {
    final now = (nowUtc ?? DateTime.now()).toUtc();
    if (token.signatureB64.isEmpty) {
      return const LicenseStatus(
        kind: LicenseStateKind.tampered,
        plan: LicensePlan.trial,
        message: 'Missing license signature.',
      );
    }

    try {
      final pubBytes = base64Decode(publicKeyB64);
      final sigBytes = base64Decode(token.signatureB64);
      final msgBytes = utf8.encode(token.payload.toCanonicalJson());
      final ok = await _ed25519.verify(
        msgBytes,
        signature: Signature(
          sigBytes,
          publicKey: SimplePublicKey(pubBytes, type: KeyPairType.ed25519),
        ),
      );
      if (!ok) {
        return const LicenseStatus(
          kind: LicenseStateKind.tampered,
          plan: LicensePlan.trial,
          message: 'License signature check failed.',
        );
      }
    } catch (_) {
      return const LicenseStatus(
        kind: LicenseStateKind.tampered,
        plan: LicensePlan.trial,
        message: 'Corrupted license token.',
      );
    }

    if (token.payload.deviceId != expectedDeviceId) {
      return const LicenseStatus(
        kind: LicenseStateKind.unlicensed,
        plan: LicensePlan.trial,
        message: 'License belongs to a different device. Transfer required.',
      );
    }

    // Gross backwards clock-jump detection (>24 hours).
    if (lastSeenUtc != null &&
        now.isBefore(lastSeenUtc.toUtc().subtract(const Duration(hours: 24)))) {
      return LicenseStatus(
        kind: LicenseStateKind.tampered,
        plan: token.payload.plan,
        licenseKeyMasked: token.payload.maskedKey,
        email: token.payload.email,
        message:
            'System clock appears rolled back. Restore accurate date/time.',
      );
    }

    DateTime? exp;
    if (token.payload.expiresAt != null &&
        token.payload.expiresAt!.trim().isNotEmpty) {
      exp = DateTime.tryParse(token.payload.expiresAt!)?.toUtc();
      if (exp == null) {
        return LicenseStatus(
          kind: LicenseStateKind.tampered,
          plan: token.payload.plan,
          licenseKeyMasked: token.payload.maskedKey,
          email: token.payload.email,
          message: 'Invalid license expiry timestamp.',
        );
      }
      if (now.isAfter(exp)) {
        return LicenseStatus(
          kind: LicenseStateKind.expired,
          plan: token.payload.plan,
          licenseKeyMasked: token.payload.maskedKey,
          email: token.payload.email,
          expiresAt: exp,
          message: 'License expired — read-only & GST export remain available.',
        );
      }
    }

    return LicenseStatus(
      kind: LicenseStateKind.activePaid,
      plan: token.payload.plan,
      licenseKeyMasked: token.payload.maskedKey,
      email: token.payload.email,
      expiresAt: exp,
      message: 'Active (${token.payload.plan.label})',
    );
  }

  /// Evaluates the 7-day offline free trial for unactivated installs.
  static LicenseStatus evaluateTrial({
    required DateTime trialStartUtc,
    DateTime? nowUtc,
    DateTime? lastSeenUtc,
  }) {
    final now = (nowUtc ?? DateTime.now()).toUtc();
    final start = trialStartUtc.toUtc();
    if (lastSeenUtc != null &&
        now.isBefore(lastSeenUtc.toUtc().subtract(const Duration(hours: 24)))) {
      return const LicenseStatus(
        kind: LicenseStateKind.tampered,
        plan: LicensePlan.trial,
        message:
            'System clock appears rolled back. Restore accurate date/time.',
      );
    }
    final expiresAt = start.add(const Duration(days: kTrialDays));
    if (now.isAfter(expiresAt)) {
      return LicenseStatus(
        kind: LicenseStateKind.expired,
        plan: LicensePlan.trial,
        expiresAt: expiresAt,
        message:
            '7-day trial ended — data is safe in read-only mode. Activate a license to continue billing.',
      );
    }
    final remainingHours = expiresAt.difference(now).inHours;
    final daysLeft = (remainingHours / 24).ceil().clamp(1, kTrialDays);
    return LicenseStatus(
      kind: LicenseStateKind.activeTrial,
      plan: LicensePlan.trial,
      expiresAt: expiresAt,
      trialDaysRemaining: daysLeft,
      message: '$daysLeft day(s) left in free trial',
    );
  }
}
