import 'dart:io';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('home-screen widget glyph uses the RTB mark, not the Console mark', () {
    final glyph = File('android/app/src/main/res/drawable/ic_console_mark.xml')
        .readAsStringSync();
    expect(glyph, contains('M5,6h14v3H5z'));
    expect(glyph, isNot(contains('Console mark')));
  });

  test('themed (monochrome) launcher icon uses the RTB mark, not Console', () {
    final mono = File('android/app/src/main/res/drawable/ic_launcher_monochrome.xml')
        .readAsStringSync();
    expect(mono, contains('M30,32h48v10H30z'));
    final fg = File('android/app/src/main/res/drawable/ic_launcher_foreground.xml')
        .readAsStringSync();
    expect(fg, contains('M30,32h48v10H30z'));
    expect(File('android/app/src/main/res/values/colors.xml').readAsStringSync(),
        contains('#0B3D2E'));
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
    expect(manifest, contains('android:label="RTB Hermes"'));
    for (final name in ['HermesAssistantRecognitionService', 'HermesVoiceInteractionService', 'HermesVoiceInteractionSessionService']) {
      final elements = RegExp(r'<service\b[^>]*>').allMatches(manifest);
      final service = elements.map((m) => m.group(0)!).singleWhere((s) => s.contains('.$name"'));
      expect(service, contains('android:enabled="false"'), reason: name);
    }
  });
}
