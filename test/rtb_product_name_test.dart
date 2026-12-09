import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/l10n/app_localizations.dart';

void main() {
  test('launcher and native notification use the product name', () {
    expect(
      File('android/app/src/main/AndroidManifest.xml').readAsStringSync(),
      contains('android:label="RTB Hermes Mobile"'),
    );
    expect(
      File('android/app/src/main/res/values/strings.xml').readAsStringSync(),
      contains('>RTB Hermes Mobile</string>'),
    );
  });

  test('localized onboarding and voice identify the product', () async {
    for (final locale in Strings.supportedLocales) {
      final strings = await Strings.delegate.load(locale);
      expect(
        strings.homeNoInstances,
        contains('RTB Hermes Mobile'),
        reason: '$locale',
      );
      expect(
        strings.voiceSampleText,
        contains('RTB Hermes Mobile'),
        reason: '$locale',
      );
      expect(
        strings.screenSettingsBrand,
        'RTB Hermes Mobile',
        reason: '$locale',
      );
      expect(
        strings.diagCopyTitle,
        contains('RTB Hermes Mobile'),
        reason: '$locale',
      );
      expect(
        strings.diagCopyTitle.toLowerCase(),
        isNot(contains('hermes console')),
        reason: '$locale',
      );
      expect(strings.rtbCredits, contains('Hermes Console'), reason: '$locale');
    }
  });
}
