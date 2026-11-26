import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String read(String path) => File(path).readAsStringSync()
    .replaceAll(RegExp(r'<!--[\s\S]*?-->'), '');

void main() {
  test('Android backup is disabled and variants do not enable it', () {
    final main = read('android/app/src/main/AndroidManifest.xml');
    expect(main, contains('android:allowBackup="false"'));
    for (final variant in ['release', 'profile']) {
      final manifest = read('android/app/src/$variant/AndroidManifest.xml');
      expect(manifest, isNot(matches(RegExp(r'android:allowBackup\s*=\s*["\x27]true["\x27]'))));
      expect(manifest, isNot(contains('android:dataExtractionRules')));
      expect(manifest, isNot(contains('android:fullBackupContent')));
    }
  });

  test('device transfer and cloud backup exclude sensitive domains', () {
    final rules = read('android/app/src/main/res/xml/data_extraction_rules.xml');
    for (final section in ['cloud-backup', 'device-transfer']) {
      final match = RegExp('<$section[^>]*>([\\s\\S]*?)</$section>').firstMatch(rules);
      expect(match, isNotNull, reason: section);
      for (final domain in ['database', 'sharedpref', 'file']) {
        expect(match!.group(1), contains('<exclude domain="$domain" path="."'));
      }
    }
  });

  test('privacy setting controls the Android secure window flag', () {
    final settings = read('lib/core/screens/security_info_screen.dart');
    final service = read('lib/core/services/screen_security.dart');
    final activity = read('android/app/src/main/kotlin/com/hermesagent/hermes_android/MainActivity.kt');
    final startup = read('lib/main.dart');
    expect(settings, contains('_screenSecurity.setEnabled(value)'));
    expect(service, contains("'security_block_screenshots'"));
    expect(service, contains("'setSecureScreen', effective"));
    expect(startup, contains('ScreenSecurityService(prefs).apply()'));
    expect(activity, contains('window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)'));
    expect(activity, contains('window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)'));
  });
}
