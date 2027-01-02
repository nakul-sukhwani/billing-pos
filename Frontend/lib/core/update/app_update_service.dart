/// Lightweight cross-platform update checker against GitHub Releases (`update.json`).
/// Uses only `dart:io` + `url_launcher` (zero new packages, zero new permissions).
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../theme/app_theme.dart';

const String kAppVersion = String.fromEnvironment(
  'APP_VERSION',
  defaultValue: '0.1.0',
);
const int kAppBuildNumber = int.fromEnvironment(
  'APP_BUILD_NUMBER',
  defaultValue: 0,
);
const String kAppCommitSha = String.fromEnvironment(
  'APP_COMMIT_SHA',
  defaultValue: '',
);

const String kReleasesPageUrl =
    'https://github.com/nakul-sukhwani/billing-pos/releases/tag/latest';
const String kUpdateManifestUrl =
    'https://github.com/nakul-sukhwani/billing-pos/releases/download/latest/update.json';
const String kLinuxInstallCmd =
    'cd ~/Downloads && curl -fLO https://github.com/nakul-sukhwani/billing-pos/releases/download/latest/ShopBill-linux-x64.tar.gz && tar -xzf ShopBill-linux-x64.tar.gz && cd shopbill-linux-x64 && ./install.sh';

class AppUpdateInfo {
  const AppUpdateInfo({
    required this.version,
    required this.buildNumber,
    this.commitSha = '',
    this.publishedAt = '',
    this.notes = '',
    this.androidUrl = '',
    this.linuxUrl = '',
    this.windowsUrl = '',
    this.releasesUrl = kReleasesPageUrl,
  });

  final String version;
  final int buildNumber;
  final String commitSha;
  final String publishedAt;
  final String notes;
  final String androidUrl;
  final String linuxUrl;
  final String windowsUrl;
  final String releasesUrl;

  String get displayLabel =>
      buildNumber > 0 ? 'v$version (build $buildNumber)' : 'v$version';

  static String _trustedUrl(Object? raw, String fallback) {
    final s = (raw is String ? raw : '').trim();
    final uri = Uri.tryParse(s);
    if (uri != null &&
        uri.scheme == 'https' &&
        uri.host == 'github.com' &&
        uri.path.startsWith('/nakul-sukhwani/billing-pos/')) {
      return s;
    }
    return fallback;
  }

  factory AppUpdateInfo.fromJson(Map<String, dynamic> j) {
    final rawVer = ((j['version'] as String?) ?? '').trim();
    final rawBuild = j['build_number'];
    final buildNum = rawBuild is num
        ? rawBuild.toInt()
        : int.tryParse('$rawBuild') ?? 0;
    return AppUpdateInfo(
      version: rawVer.isEmpty ? kAppVersion : rawVer,
      buildNumber: buildNum,
      commitSha: ((j['commit_sha'] as String?) ?? '').trim(),
      publishedAt: ((j['published_at'] as String?) ?? '').trim(),
      notes: ((j['notes'] as String?) ?? '').trim(),
      androidUrl: _trustedUrl(j['android_url'], ''),
      linuxUrl: _trustedUrl(j['linux_url'], ''),
      windowsUrl: _trustedUrl(j['windows_url'], ''),
      releasesUrl: _trustedUrl(j['releases_url'], kReleasesPageUrl),
    );
  }

  static List<int> _parseSemver(String raw) {
    final core = raw
        .replaceFirst(RegExp(r'^[vV]'), '')
        .split(RegExp(r'[-+]'))[0];
    final parts = core.split('.');
    return List<int>.generate(
      3,
      (i) => i < parts.length ? (int.tryParse(parts[i]) ?? 0) : 0,
    );
  }

  static int compareVersions(String a, String b) {
    final pa = _parseSemver(a);
    final pb = _parseSemver(b);
    for (var i = 0; i < 3; i++) {
      if (pa[i] != pb[i]) return pa[i].compareTo(pb[i]);
    }
    return 0;
  }

  bool isNewerThan({
    String currentVersion = kAppVersion,
    int currentBuildNumber = kAppBuildNumber,
  }) {
    final verCmp = compareVersions(version, currentVersion);
    if (verCmp > 0) return true;
    if (verCmp < 0) return false;
    // Only compare CI build numbers when the installed app was built with one.
    if (currentBuildNumber > 0 && buildNumber > 0) {
      return buildNumber > currentBuildNumber;
    }
    return false;
  }

  String downloadUrlForPlatform({
    bool? isAndroid,
    bool? isLinux,
    bool? isWindows,
  }) {
    final android = isAndroid ?? Platform.isAndroid;
    final linux = isLinux ?? Platform.isLinux;
    final windows = isWindows ?? Platform.isWindows;
    if (android && androidUrl.isNotEmpty) return androidUrl;
    if (linux && linuxUrl.isNotEmpty) return linuxUrl;
    if (windows && windowsUrl.isNotEmpty) return windowsUrl;
    return releasesUrl;
  }
}

class AppUpdateService {
  AppUpdateService._();

  static String get currentDisplayLabel => kAppBuildNumber > 0
      ? 'v$kAppVersion (build $kAppBuildNumber)'
      : 'v$kAppVersion (local build)';

  /// Fetches `update.json` silently with a short timeout so offline billing never stalls.
  /// Returns `null` on network errors or malformed JSON.
  static Future<AppUpdateInfo?> fetchLatest({
    Duration timeout = const Duration(seconds: 5),
  }) async {
    final client = HttpClient()..connectionTimeout = timeout;
    try {
      final req = await client
          .getUrl(Uri.parse(kUpdateManifestUrl))
          .timeout(timeout);
      req.headers.set(HttpHeaders.userAgentHeader, 'ShopBill/$kAppVersion');
      final res = await req.close().timeout(timeout);
      if (res.statusCode != 200) return null;
      final body = await res.transform(utf8.decoder).join().timeout(timeout);
      final decoded = jsonDecode(body);
      if (decoded is! Map<String, dynamic>) return null;
      return AppUpdateInfo.fromJson(decoded);
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  static Future<bool> openUrl(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.scheme != 'https') return false;
    return launchUrl(uri, mode: LaunchMode.externalApplication);
  }
}

Future<void> showAppUpdateDialog(BuildContext context, AppUpdateInfo info) {
  final downloadUrl = info.downloadUrlForPlatform();
  final showSeparateReleases = downloadUrl != info.releasesUrl;
  final shortSha = info.commitSha.length > 7
      ? info.commitSha.substring(0, 7)
      : info.commitSha;
  return showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: ShopBillColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(ShopBillSpace.radiusMd),
        side: const BorderSide(color: ShopBillColors.ledgerBorder),
      ),
      title: const Row(
        children: [
          Icon(
            Icons.system_update_outlined,
            size: 22,
            color: ShopBillColors.primary,
          ),
          SizedBox(width: 8),
          Text(
            'Update available',
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w700,
              color: ShopBillColors.ink,
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'A newer version of ShopBill is ready to download.',
              style: const TextStyle(color: ShopBillColors.ink),
            ),
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: ShopBillColors.subtleRow,
                borderRadius: BorderRadius.circular(ShopBillSpace.radiusSm),
                border: Border.all(color: ShopBillColors.ledgerBorder),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Installed: ${AppUpdateService.currentDisplayLabel}',
                    style: tabularNumberStyle.copyWith(
                      fontSize: 12.5,
                      color: ShopBillColors.muted,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Latest: ${info.displayLabel}${shortSha.isNotEmpty ? ' ($shortSha)' : ''}',
                    style: tabularNumberStyle.copyWith(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: ShopBillColors.primary,
                    ),
                  ),
                ],
              ),
            ),
            if (info.notes.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text(
                info.notes,
                style: const TextStyle(
                  fontSize: 12.5,
                  color: ShopBillColors.muted,
                  height: 1.4,
                ),
              ),
            ],
            if (Platform.isLinux) ...[
              const SizedBox(height: 12),
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Linux terminal update command:',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: ShopBillColors.ink,
                      ),
                    ),
                  ),
                  TextButton.icon(
                    onPressed: () async {
                      await Clipboard.setData(
                        const ClipboardData(text: kLinuxInstallCmd),
                      );
                      if (ctx.mounted) {
                        ScaffoldMessenger.of(ctx).showSnackBar(
                          const SnackBar(
                            content: Text('Update command copied.'),
                          ),
                        );
                      }
                    },
                    icon: const Icon(Icons.copy, size: 15),
                    label: const Text('Copy'),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 8),
            Text(
              Platform.isAndroid
                  ? 'Install the downloaded APK over the existing app to keep all your data and license.'
                  : 'Your data in Documents/ShopBill stays safe when updating.',
              style: const TextStyle(fontSize: 12, color: ShopBillColors.muted),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Later'),
        ),
        if (showSeparateReleases)
          OutlinedButton(
            onPressed: () async {
              await AppUpdateService.openUrl(info.releasesUrl);
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: const Text('All Downloads'),
          ),
        FilledButton.icon(
          onPressed: () async {
            final ok = await AppUpdateService.openUrl(downloadUrl);
            if (!ctx.mounted) return;
            if (!ok) {
              ScaffoldMessenger.of(ctx).showSnackBar(
                const SnackBar(
                  content: Text(
                    'Could not open download link. Visit GitHub Releases manually.',
                  ),
                ),
              );
              return;
            }
            Navigator.pop(ctx);
          },
          icon: const Icon(Icons.download_outlined, size: 18),
          label: const Text('Download Update'),
        ),
      ],
    ),
  );
}
