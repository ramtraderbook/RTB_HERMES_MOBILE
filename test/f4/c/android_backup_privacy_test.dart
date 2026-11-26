import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/screen_security.dart';
import 'package:shared_preferences/shared_preferences.dart';

String read(String path) => File(path).readAsStringSync()
    .replaceAll(RegExp(r'<!--[\s\S]*?-->'), '');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('hermes/security');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <MethodCall>[];
  late SharedPreferences prefs;
  late ScreenSecurityService service;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    service = ScreenSecurityService(prefs);
    calls.clear();
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
  });

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('preference and apply send the effective secure state', () async {
    await service.apply();
    await service.setEnabled(true);
    expect(prefs.getBool(ScreenSecurityService.prefKey), isTrue);
    await service.apply();
    await service.setEnabled(false);
    expect(prefs.getBool(ScreenSecurityService.prefKey), isFalse);
    expect(calls.map((c) => c.method), everyElement('setSecureScreen'));
    expect(calls.map((c) => c.arguments).toList(), [false, true, true, false]);
  });

  test('nested secure scopes retain protection until the last release', () async {
    final first = await service.pushSecureScope();
    final second = await ScreenSecurityService(prefs).pushSecureScope();
    try {
      await service.setEnabled(false);
      await first.release();
      await first.release();
      await second.release();
      expect(calls.map((c) => c.method), everyElement('setSecureScreen'));
      expect(calls.map((c) => c.arguments).toList(), [true, true, true, true, false]);
      expect(prefs.getBool(ScreenSecurityService.prefKey), isFalse);
    } finally {
      await first.release();
      await second.release();
    }
  });

  test('native and Dart security channels match', () {
    final activity = read('android/app/src/main/kotlin/com/hermesagent/hermes_android/MainActivity.kt');
    final match = RegExp(r'securityChannelName\s*=\s*"([^"]+)"').firstMatch(activity);
    expect(match, isNotNull);
    expect(match!.group(1), channel.name);
  });

  test('all manifest variants keep backup disabled', () {
    final root = Directory('android/app/src');
    final manifests = root.listSync().whereType<Directory>()
        .map((dir) => File('${dir.path}/AndroidManifest.xml'))
        .where((file) => file.existsSync()).toList();
    for (final variant in ['main', 'debug', 'full', 'qa', 'profile', 'release']) {
      expect(File('${root.path}/$variant/AndroidManifest.xml').existsSync(), isTrue, reason: variant);
    }
    for (final file in manifests) {
      final manifest = read(file.path);
      expect(manifest, isNot(matches(RegExp(r'''android:allowBackup\s*=\s*["']true["']'''))), reason: file.path);
      if (!file.path.replaceAll('\\', '/').endsWith('/main/AndroidManifest.xml')) {
        expect(manifest, isNot(contains('android:dataExtractionRules')), reason: file.path);
        expect(manifest, isNot(contains('android:fullBackupContent')), reason: file.path);
      }
    }
    final main = read('android/app/src/main/AndroidManifest.xml');
    expect(main, contains('android:allowBackup="false"'));
    expect(main, contains('android:fullBackupContent="false"'));
    expect(main, contains('android:dataExtractionRules="@xml/data_extraction_rules"'));
  });

  test('cloud backup and device transfer exclude every sensitive domain', () {
    final rules = read('android/app/src/main/res/xml/data_extraction_rules.xml');
    for (final section in ['cloud-backup', 'device-transfer']) {
      final match = RegExp('<$section[^>]*>([\\s\\S]*?)</$section>').firstMatch(rules);
      expect(match, isNotNull, reason: section);
      for (final domain in ['root', 'file', 'database', 'sharedpref', 'external']) {
        expect(match!.group(1), contains('<exclude domain="$domain" path="."'), reason: '$section: $domain');
      }
    }
  });
}
