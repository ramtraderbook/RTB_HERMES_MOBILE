import 'dart:io';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('release signing config is robust and points outside the repo', () {
    final gradle = File('android/app/build.gradle.kts').readAsStringSync();
    expect(gradle, contains('?.trim()?.takeIf { it.isNotEmpty() }'));
    expect(gradle, contains('keystorePath?.isFile == true'));
    expect(gradle, contains('keystorePath?.parentFile'));
    expect(gradle, contains('!it.toPath().startsWith(repositoryRoot.toPath())'));
    expect(gradle, isNot(contains('.resolve("key.properties")')));
    expect(gradle, contains('getProperty("storePassword")'));
    expect(gradle, contains('RTB_KEY_PROPERTIES (outside the repository)'));
    expect(gradle, isNot(contains('Add key.properties at the project root.')));
  });

  test('launcher shortcut targets the RTB package (main and qa)', () {
    // Action/meta-data names keep the upstream prefix on purpose: they are
    // internal identifiers read by the Kotlin code, not the install identity.
    String target(String path) => RegExp(
          r'name="new_session_target_package"[^>]*>([^<]+)<',
        ).firstMatch(File(path).readAsStringSync())!.group(1)!;
    expect(target('android/app/src/main/res/values/new_session_widget.xml'),
        'com.rtb.hermes.mobile');
    expect(target('android/app/src/qa/res/values/new_session_widget.xml'),
        'com.rtb.hermes.mobile.qa');
  });

  test('recognition service is neither enabled nor exported', () {
    final manifest = File('android/app/src/main/AndroidManifest.xml')
        .readAsStringSync();
    final name = manifest.indexOf('HermesAssistantRecognitionService');
    final start = manifest.lastIndexOf('<service', name);
    final end = manifest.indexOf('>', name);
    final decl = manifest.substring(start, end);
    expect(decl, contains('android:enabled="false"'));
    expect(decl, contains('android:exported="false"'));
  });

  test('home-screen widget glyph uses the RTB mark, not the Console mark', () {
    final glyph = File('android/app/src/main/res/drawable/ic_console_mark.xml')
        .readAsStringSync();
    expect(glyph, contains('M33 31h22c13 0 21 7 21 18'));
    expect(glyph, contains('M50 47 62 59 59 62 47 50z'));
    expect(glyph, isNot(contains('Console mark')));
  });

  test('themed (monochrome) launcher icon uses the RTB mark, not Console', () {
    final mono = File('android/app/src/main/res/drawable/ic_launcher_monochrome.xml')
        .readAsStringSync();
    expect(mono, contains('M33 31h22c13 0 21 7 21 18'));
    expect(mono, contains('M50 47 62 59 59 62 47 50z'));
    final fg = File('android/app/src/main/res/drawable/ic_launcher_foreground.xml')
        .readAsStringSync();
    expect(fg, contains('M33 31h22c13 0 21 7 21 18'));
    expect(fg, contains('M50 47 62 59 59 62 47 50z'));
    expect(File('android/app/src/main/res/values/colors.xml').readAsStringSync(),
        contains('#121A3A'));
    for (final name in ['ic_launcher.xml', 'ic_launcher_round.xml']) {
      final xml = File('android/app/src/main/res/mipmap-anydpi-v26/$name')
          .readAsStringSync();
      expect(xml, contains('@drawable/ic_launcher_monochrome'), reason: name);
    }
  });

  test('Android identity and disabled assistant services', () {
    final gradle = File('android/app/build.gradle.kts').readAsStringSync();
    final manifest = File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
    expect(gradle, contains('com.rtb.hermes.mobile'));
    expect(gradle, isNot(contains('dev.xpetalab.hermesconsole')));
    expect(gradle, contains('RTB_KEY_PROPERTIES'));
    expect(manifest, contains('android:label="RTB Hermes Mobile"'));
    for (final name in ['HermesAssistantRecognitionService', 'HermesVoiceInteractionService', 'HermesVoiceInteractionSessionService']) {
      final elements = RegExp(r'<service\b[^>]*>').allMatches(manifest);
      final service = elements.map((m) => m.group(0)!).singleWhere((s) => s.contains('.$name"'));
      expect(service, contains('android:enabled="false"'), reason: name);
    }
  });
}
