/// Online license activation, free Supabase Email OTP, and device transfer.
/// Called ONLY once at activation or device change; daily billing runs offline.
library;

import 'dart:convert';
import 'dart:io';

import '../sync/supabase_sync_service.dart';
import 'license_verifier.dart';

class LicenseDeviceInfo {
  const LicenseDeviceInfo({
    required this.deviceId,
    required this.platform,
    this.deviceLabel = '',
    this.lastActivatedAt = '',
  });

  final String deviceId;
  final String platform;
  final String deviceLabel;
  final String lastActivatedAt;

  factory LicenseDeviceInfo.fromJson(Map<String, dynamic> j) =>
      LicenseDeviceInfo(
        deviceId: (j['device_id'] as String?) ?? '',
        platform: (j['platform'] as String?) ?? '',
        deviceLabel: (j['device_label'] as String?) ?? '',
        lastActivatedAt: (j['last_activated_at'] as String?) ?? '',
      );
}

class DeviceLimitException implements Exception {
  const DeviceLimitException({
    required this.message,
    required this.existingDevices,
  });

  final String message;
  final List<LicenseDeviceInfo> existingDevices;

  @override
  String toString() => message;
}

class LicenseService {
  LicenseService({
    required this.projectUrl,
    this.anonKey = '',
    this.authBaseUrl = '',
    HttpClient? httpClient,
  }) : _client = httpClient ?? HttpClient() {
    _client.connectionTimeout = const Duration(seconds: 15);
  }

  final String projectUrl;
  final String anonKey;
  final String authBaseUrl;
  final HttpClient _client;

  String get _baseUrl {
    final t = projectUrl.trim();
    return t.endsWith('/') ? t.substring(0, t.length - 1) : t;
  }

  String get _resolvedAuthUrl {
    final explicit = authBaseUrl.trim();
    if (explicit.isNotEmpty) {
      return explicit.endsWith('/')
          ? explicit.substring(0, explicit.length - 1)
          : explicit;
    }
    if (_baseUrl.contains('.neon.tech')) return kDefaultNeonAuthUrl;
    return '';
  }

  bool get _isNeon => _resolvedAuthUrl.isNotEmpty;

  void close() => _client.close(force: false);

  /// Fetches trusted UTC time from the server's HTTP `Date` header so an honest
  /// shop with a dead CMOS battery or wrong clock can clear a rollback lock online.
  Future<DateTime?> fetchServerTimeUtc() async {
    try {
      final req = await _client.openUrl('HEAD', Uri.parse(_baseUrl));
      req.headers.set('apikey', anonKey.trim());
      final res = await req.close();
      await res.drain<void>();
      final dateHdr = res.headers.value(HttpHeaders.dateHeader);
      if (dateHdr == null || dateHdr.isEmpty) return null;
      return HttpDate.parse(dateHdr).toUtc();
    } catch (_) {
      return null;
    }
  }

  Future<({int status, String body, HttpHeaders headers})> _rawRequest({
    required String method,
    required String path,
    String? absoluteUrl,
    String? bearerToken,
    String? cookieHeader,
    Object? body,
    bool includeOrigin = false,
  }) async {
    final target = absoluteUrl ?? '$_baseUrl$path';
    final req = await _client.openUrl(method, Uri.parse(target));
    if (anonKey.trim().isNotEmpty) {
      req.headers.set('apikey', anonKey.trim());
    }
    req.headers.set('Content-Type', 'application/json');
    req.headers.set('Accept', 'application/json');
    if (includeOrigin) {
      req.headers.set('Origin', 'http://localhost:3000');
    }
    if (bearerToken != null && bearerToken.isNotEmpty) {
      req.headers.set('Authorization', 'Bearer $bearerToken');
    }
    if (cookieHeader != null && cookieHeader.isNotEmpty) {
      req.headers.set('Cookie', cookieHeader);
    }
    if (body != null) req.write(jsonEncode(body));
    final res = await req.close();
    return (
      status: res.statusCode,
      body: await utf8.decodeStream(res),
      headers: res.headers,
    );
  }

  /// Sends a free 6-digit Email OTP via Neon Auth or Supabase Auth.
  Future<void> sendEmailOtp({required String email}) async {
    final res = _isNeon
        ? await _rawRequest(
            method: 'POST',
            path: '',
            absoluteUrl: '$_resolvedAuthUrl/email-otp/send-verification-otp',
            includeOrigin: true,
            body: {'email': email.trim(), 'type': 'sign-in'},
          )
        : await _rawRequest(
            method: 'POST',
            path: '/auth/v1/otp',
            body: {'email': email.trim(), 'create_user': true},
          );
    if (res.status < 200 || res.status >= 300) {
      throw SyncException('Could not send OTP (${res.status}): ${res.body}');
    }
  }

  /// Verifies the 6-digit Email OTP and returns an Auth session with JWT.
  Future<SupabaseSession> verifyEmailOtp({
    required String email,
    required String otpCode,
  }) async {
    if (_isNeon) {
      final res = await _rawRequest(
        method: 'POST',
        path: '',
        absoluteUrl: '$_resolvedAuthUrl/sign-in/email-otp',
        includeOrigin: true,
        body: {'email': email.trim(), 'otp': otpCode.trim()},
      );
      if (res.status < 200 || res.status >= 300) {
        throw SyncException('Invalid OTP (${res.status}): ${res.body}');
      }
      final data = jsonDecode(res.body) as Map<String, dynamic>;
      final user = (data['user'] as Map<String, dynamic>?) ?? const {};
      final cookies = (res.headers[HttpHeaders.setCookieHeader] ?? const [])
          .map((c) => c.split(';').first.trim())
          .where((c) => c.isNotEmpty)
          .join('; ');
      var jwt = res.headers.value('set-auth-jwt') ?? '';
      if (jwt.isEmpty) {
        final tokRes = await _rawRequest(
          method: 'GET',
          path: '',
          absoluteUrl: '$_resolvedAuthUrl/token',
          cookieHeader: cookies,
          includeOrigin: true,
        );
        if (tokRes.status >= 200 && tokRes.status < 300) {
          final tokJson = jsonDecode(tokRes.body) as Map<String, dynamic>;
          jwt = (tokJson['token'] as String?) ?? '';
        }
      }
      if (jwt.isEmpty) {
        throw const SyncException('Could not mint Neon Auth JWT after OTP.');
      }
      return SupabaseSession(
        accessToken: jwt,
        refreshToken: cookies,
        userId: (user['id'] as String?) ?? '',
        email: (user['email'] as String?) ?? email.trim(),
      );
    }

    final res = await _rawRequest(
      method: 'POST',
      path: '/auth/v1/verify',
      body: {'type': 'email', 'email': email.trim(), 'token': otpCode.trim()},
    );
    if (res.status < 200 || res.status >= 300) {
      throw SyncException('Invalid OTP (${res.status}): ${res.body}');
    }
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    final user = (data['user'] as Map<String, dynamic>?) ?? const {};
    return SupabaseSession(
      accessToken: (data['access_token'] as String?) ?? '',
      refreshToken: (data['refresh_token'] as String?) ?? '',
      userId: (user['id'] as String?) ?? '',
      email: (user['email'] as String?) ?? email.trim(),
    );
  }

  /// Verifies both [serialKey] and [activationKey] on the server and binds
  /// the license to [deviceId] within `max_devices` (no Email OTP / SMTP).
  /// Also returns optional [companyProfile] carried by that license key pair.
  Future<({LicenseToken token, LicenseCompanyProfile? companyProfile})>
  activateWithKeys({
    required String serialKey,
    required String activationKey,
    required String deviceId,
    required String platform,
    String deviceLabel = '',
  }) async {
    final serial = serialKey.trim().toUpperCase();
    final activation = activationKey.trim().toUpperCase();
    if (serial.isEmpty || activation.isEmpty) {
      throw ArgumentError('Both Serial Key and Activation Key are required.');
    }
    final decoded = await _callActivateRaw(
      body: {
        'action': 'activate_key',
        'license_key': serial,
        'activation_key': activation,
        'device_id': deviceId,
        'platform': platform,
        'device_label': deviceLabel,
      },
    );
    final rawProfile = decoded['company_profile'];
    final profile = rawProfile is Map<String, dynamic>
        ? LicenseCompanyProfile.fromJson(rawProfile)
        : null;
    return (
      token: LicenseToken.fromJson(decoded),
      companyProfile: (profile == null || profile.isEmpty) ? null : profile,
    );
  }

  /// Registers a second device online once and obtains an unused [series_code]
  /// (e.g. `B`, `C`) so it never collides with existing devices' invoice numbers.
  Future<String> allocateSeriesCode({
    required String licenseKey,
    required String deviceId,
    required String platform,
    String? activationKey,
    SupabaseSession? session,
    String excludeSeries = '',
  }) async {
    final decoded = await _callActivateRaw(
      session: session,
      body: {
        'action': 'allocate_series',
        'license_key': licenseKey.trim().toUpperCase(),
        if (activationKey != null && activationKey.trim().isNotEmpty)
          'activation_key': activationKey.trim().toUpperCase(),
        'device_id': deviceId,
        'platform': platform,
        if (excludeSeries.trim().isNotEmpty)
          'exclude_series': excludeSeries.trim().toUpperCase(),
      },
    );
    final code =
        (decoded['series_code'] as String?)?.trim().toUpperCase() ?? '';
    if (code.isEmpty) {
      throw SyncException('Server did not return a device series code.');
    }
    return code;
  }

  /// Activates [licenseKey] on [deviceId]. Throws [DeviceLimitException] on HTTP 409.
  Future<LicenseToken> activateLicense({
    required SupabaseSession session,
    required String licenseKey,
    required String deviceId,
    required String platform,
    String deviceLabel = '',
  }) => _callActivateFn(
    session: session,
    body: {
      'action': 'activate',
      'license_key': licenseKey.trim().toUpperCase(),
      'device_id': deviceId,
      'platform': platform,
      'device_label': deviceLabel,
    },
  );

  /// Transfers [licenseKey] from [oldDeviceId] to [newDeviceId] (limit: 2 per 30 days).
  Future<LicenseToken> transferLicense({
    required SupabaseSession session,
    required String licenseKey,
    required String oldDeviceId,
    required String newDeviceId,
    required String platform,
    String deviceLabel = '',
  }) => _callActivateFn(
    session: session,
    body: {
      'action': 'transfer',
      'license_key': licenseKey.trim().toUpperCase(),
      'old_device_id': oldDeviceId,
      'device_id': newDeviceId,
      'platform': platform,
      'device_label': deviceLabel,
    },
  );

  Future<LicenseToken> _callActivateFn({
    SupabaseSession? session,
    required Map<String, dynamic> body,
  }) async => LicenseToken.fromJson(
    await _callActivateRaw(session: session, body: body),
  );

  Future<Map<String, dynamic>> _callActivateRaw({
    SupabaseSession? session,
    required Map<String, dynamic> body,
  }) async {
    final res = await _rawRequest(
      method: 'POST',
      path: '/functions/v1/activate-license',
      bearerToken: session?.accessToken,
      body: body,
    );
    final decoded = res.body.trim().isEmpty
        ? <String, dynamic>{}
        : jsonDecode(res.body) as Map<String, dynamic>;
    if (res.status == 409) {
      final rawDevices = (decoded['devices'] as List?) ?? const [];
      throw DeviceLimitException(
        message:
            (decoded['error'] as String?) ??
            'License already active on maximum allowed devices.',
        existingDevices: rawDevices
            .cast<Map<String, dynamic>>()
            .map(LicenseDeviceInfo.fromJson)
            .toList(),
      );
    }
    if (res.status < 200 || res.status >= 300) {
      throw SyncException(
        (decoded['error'] as String?) ??
            'Activation failed (${res.status}): ${res.body}',
      );
    }
    return decoded;
  }

  /// Checks/records `device_id` in Neon `public.device_trials` (best-effort online).
  /// Returns `(firstSeenUtc, serverNowUtc)` or `null` if offline / unreachable.
  static Future<({DateTime firstSeenUtc, DateTime serverNowUtc})?>
  checkServerTrial({
    String apiUrl = kDefaultNeonApiUrl,
    required String deviceId,
    required String platform,
    Duration timeout = const Duration(seconds: 4),
  }) async {
    final client = HttpClient()..connectionTimeout = timeout;
    try {
      final uri = Uri.parse(
        '${apiUrl.replaceAll(RegExp(r'/+$'), '')}/functions/v1/trial-check',
      );
      final req = await client.postUrl(uri).timeout(timeout);
      req.headers.contentType = ContentType.json;
      req.write(jsonEncode({'device_id': deviceId, 'platform': platform}));
      final res = await req.close().timeout(timeout);
      if (res.statusCode < 200 || res.statusCode >= 300) return null;
      final body = await res.transform(utf8.decoder).join().timeout(timeout);
      final j = jsonDecode(body) as Map<String, dynamic>;
      final firstSeen = DateTime.tryParse('${j['first_seen_at']}')?.toUtc();
      final serverNow = DateTime.tryParse('${j['server_now']}')?.toUtc();
      if (firstSeen == null || serverNow == null) return null;
      return (firstSeenUtc: firstSeen, serverNowUtc: serverNow);
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }
}
