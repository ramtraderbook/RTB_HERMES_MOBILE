import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/widgets/animated_hermes_logo.dart';

void main() {
  testWidgets('logo uses Neural R and remains still with reduced motion', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(disableAnimations: true),
        child: AnimatedHermesLogo(animate: true, orbit: true),
      ),
    ));
    await tester.pumpAndSettle();
    final mark = find.byKey(const Key('animated_hermes_logo_mark'));
    final image = tester.widget<Image>(mark).image as ResizeImage;
    expect((image.imageProvider as AssetImage).assetName, 'assets/branding/rtb_neural_r.png');
    expect(find.descendant(of: find.byType(AnimatedHermesLogo), matching: find.byType(CustomPaint)), findsNothing);
    expect(tester.binding.hasScheduledFrame, isFalse);
    await tester.pump(const Duration(seconds: 1));
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  test('Neural R launcher resources include adaptive and themed layers', () {
    final manifest = File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
    expect(manifest, contains('android:icon="@mipmap/ic_launcher"'));
    expect(manifest, contains('android:roundIcon="@mipmap/ic_launcher_round"'));
    for (final name in ['ic_launcher', 'ic_launcher_round']) {
      final xml = File('android/app/src/main/res/mipmap-anydpi-v26/$name.xml').readAsStringSync();
      expect(xml, contains('@drawable/ic_launcher_foreground'));
      expect(xml, contains('@drawable/ic_launcher_background'));
      expect(xml, contains('@drawable/ic_launcher_monochrome'));
      for (final density in ['mdpi', 'hdpi', 'xhdpi', 'xxhdpi', 'xxxhdpi']) {
        expect(File('android/app/src/main/res/mipmap-$density/$name.png').existsSync(), isTrue);
      }
    }
    final mark = File('assets/branding/rtb_neural_r.svg').readAsStringSync();
    expect(mark, contains('M33 31h22'));
  });
}
