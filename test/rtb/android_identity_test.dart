import 'dart:io';
import 'package:flutter_test/flutter_test.dart';

void main() {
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
