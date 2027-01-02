import 'package:flutter_test/flutter_test.dart';
import 'package:shopbill_app/core/update/app_update_service.dart';

void main() {
  test('AppUpdateInfo parses trusted URLs and rejects untrusted hosts', () {
    final info = AppUpdateInfo.fromJson({
      'version': '0.2.0',
      'build_number': 42,
      'commit_sha': 'abcdef123456',
      'android_url': 'https://github.com/nakul-sukhwani/billing-pos/releases/download/latest/ShopBill-android.apk',
      'linux_url': 'https://evil.example.com/ShopBill-linux-x64.tar.gz',
      'windows_url': 'http://github.com/nakul-sukhwani/billing-pos/releases/download/latest/ShopBill-windows-x64.zip',
      'releases_url': 'https://evil.example.com/releases',
    });

    expect(info.version, '0.2.0');
    expect(info.buildNumber, 42);
    expect(
      info.downloadUrlForPlatform(
        isAndroid: true,
        isLinux: false,
        isWindows: false,
      ),
      contains('ShopBill-android.apk'),
    );
    // Untrusted linux/http windows URLs fall back to the default Releases page.
    expect(
      info.downloadUrlForPlatform(
        isAndroid: false,
        isLinux: true,
        isWindows: false,
      ),
      kReleasesPageUrl,
    );
    expect(
      info.downloadUrlForPlatform(
        isAndroid: false,
        isLinux: false,
        isWindows: true,
      ),
      kReleasesPageUrl,
    );
  });

  test('isNewerThan compares semver first, then CI build number', () {
    const info = AppUpdateInfo(version: '0.1.0', buildNumber: 15);
    expect(
      info.isNewerThan(currentVersion: '0.1.0', currentBuildNumber: 14),
      isTrue,
    );
    expect(
      info.isNewerThan(currentVersion: '0.1.0', currentBuildNumber: 15),
      isFalse,
    );
    expect(
      info.isNewerThan(currentVersion: '0.1.0', currentBuildNumber: 0),
      isFalse,
    );
    expect(
      info.isNewerThan(currentVersion: '0.2.0', currentBuildNumber: 1),
      isFalse,
    );
    const higher = AppUpdateInfo(version: '0.2.0', buildNumber: 1);
    expect(
      higher.isNewerThan(currentVersion: '0.1.9', currentBuildNumber: 99),
      isTrue,
    );
  });
}
