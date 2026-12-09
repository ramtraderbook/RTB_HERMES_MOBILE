import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Guards the launcher, splash and notification resources: one icon
/// for every flavor, an Android 13 themed layer, and a white status-bar icon.
void main() {
  const res = 'android/app/src/main/res';

  test('REUSE identifies new RTB-authored paths explicitly', () {
    final reuse = File('REUSE.toml').readAsStringSync();
    final entry = reuse.split('[[annotations]]').firstWhere(
      (entry) => entry.contains('lib/core/branding/**'),
      orElse: () => '',
    );
    for (final path in [
      'lib/core/branding/**', 'lib/core/bots/agent_live_status.dart',
      'lib/core/models/server_health.dart', 'lib/core/screens/server_health_screen.dart',
      'lib/core/services/connection_health_tracker.dart', 'lib/core/services/server_health_service.dart',
      'lib/core/widgets/server_health_chip.dart', 'assets/branding/rtb_*',
      'assets/legal/**', 'docs/PRIVACY_POLICY_RTB.md', 'tool/rtb/**', 'bridge/**',
    ]) {
      expect(entry, contains('"$path"'));
    }
    expect(entry, contains('Copyright (c) 2026 RTB (ramtraderbook)'));
    expect(entry, isNot(contains('XPeta Lab')));
  });

  test('adaptive icons declare background, foreground and monochrome', () {
    for (final name in ['ic_launcher', 'ic_launcher_round']) {
      final xml = File('$res/mipmap-anydpi-v26/$name.xml').readAsStringSync();
      expect(xml, contains('@drawable/ic_launcher_background'), reason: name);
      expect(xml, contains('@drawable/ic_launcher_foreground'), reason: name);
      expect(xml, contains('<monochrome'), reason: name);
      expect(xml, contains('@drawable/ic_launcher_monochrome'), reason: name);
    }
    for (final layer in [
      'ic_launcher_background',
      'ic_launcher_foreground',
      'ic_launcher_monochrome',
    ]) {
      expect(File('$res/drawable/$layer.xml').existsSync(), isTrue);
    }
  });

  test('legacy launcher PNGs exist for every density', () {
    for (final density in ['mdpi', 'hdpi', 'xhdpi', 'xxhdpi', 'xxxhdpi']) {
      for (final name in ['ic_launcher', 'ic_launcher_round']) {
        expect(
          File('$res/mipmap-$density/$name.png').existsSync(),
          isTrue,
          reason: '$density/$name',
        );
      }
    }
  });

  test('no flavor or build type overrides the launcher icon', () {
    // Owner rule: the same icon on Play, full and QA builds.
    final overrides = Directory('android/app/src')
        .listSync()
        .whereType<Directory>()
        .where((dir) => !dir.path.endsWith('/main'))
        .expand((dir) => dir.listSync(recursive: true))
        .whereType<File>()
        .map((file) => file.path)
        .where(
          (path) =>
              path.contains('/ic_launcher') || path.contains('/splash_logo'),
        )
        .toList();
    expect(overrides, isEmpty);
  });

  test('status-bar icon is a white silhouette', () {
    final xml = File('$res/drawable/ic_stat_hermes.xml').readAsStringSync();
    final colors = RegExp(
      r'android:(?:fill|stroke)Color="(#[0-9A-Fa-f]+)"',
    ).allMatches(xml).map((m) => m.group(1)!.toUpperCase()).toSet();
    expect(colors, isNotEmpty);
    for (final color in colors) {
      final rgb = color.length == 9 ? color.substring(3) : color.substring(1);
      final alpha = color.length == 9 ? color.substring(1, 3) : 'FF';
      expect(
        rgb == 'FFFFFF' || alpha == '00',
        isTrue,
        reason: 'status-bar icons must be white or transparent, got $color',
      );
    }
  });

  test('widget and large notification glyph use Neural R geometry', () {
    final mark = File('$res/drawable/ic_console_mark.xml').readAsStringSync();
    final svg = File('assets/branding/rtb_neural_r_mono.svg').readAsStringSync();
    for (final path in [
      'M33 31h22c13 0 21 7 21 18 0 8-5 14-13 17l12 12H63L47 61h7c8 0 13-4 13-12s-5-10-13-10H42v39h-9z',
      'M50 47 62 59 59 62 47 50z',
    ]) {
      expect(svg, contains(path));
      expect(mark, contains(path));
    }
    expect(mark, contains('android:viewportWidth="108"'));
    for (final layout in ['lw_ask_strip', 'lw_ask', 'lw_quick_wide', 'lw_row']) {
      expect(File('$res/layout/$layout.xml').readAsStringSync(), contains('@drawable/ic_console_mark'));
    }
    expect(File('$res/drawable/ic_hermes_glyph_large.xml').readAsStringSync(), contains('@drawable/ic_console_mark'));
  });

  test('legacy splash sizes the bitmap to the Flutter handoff canvas', () {
    final xml = File('$res/drawable-v21/launch_background.xml').readAsStringSync();
    expect(xml, contains('android:width="288dp"'));
    expect(xml, contains('android:height="288dp"'));
    expect(xml, contains('android:gravity="fill"'));
    expect(xml, contains('android:src="@drawable/splash_logo"'));
  });

  test('splash uses the Neural R mark on navy in light and dark', () {
    for (final dir in ['values-v31', 'values-night-v31']) {
      final styles = File('$res/$dir/styles.xml').readAsStringSync();
      expect(styles, contains('@drawable/splash_logo'), reason: dir);
      expect(styles, contains('@color/splash_background'), reason: dir);
    }
    for (final dir in ['values', 'values-night']) {
      final colors = File('$res/$dir/colors.xml').readAsStringSync();
      expect(
        colors,
        contains('<color name="splash_background">#0B1026</color>'),
        reason: dir,
      );
    }
    expect(File('$res/drawable-nodpi/splash_logo.png').existsSync(), isTrue);
  });
}
