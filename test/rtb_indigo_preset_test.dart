import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/theme/app_theme.dart';
import 'package:hermes_android/core/theme/theme_profile_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'theme_claude_bands_test.dart' show oklch;

void main() {
  test('RTB Indigo is the first default and provides readable palettes', () {
    expect(AppTheme.defaultThemeId, 'rtb_indigo');
    expect(AppTheme.presets.first.id, 'rtb_indigo');
    for (final id in ['rtb_indigo', 'rtb_indigo-light']) {
      final preset = AppTheme.presetById(id);
      expect(preset.id, id);
      final c = preset.colors;
      double contrast(Color a, Color b) {
        final x = a.computeLuminance();
        final y = b.computeLuminance();
        return ((x > y ? x : y) + .05) / ((x < y ? x : y) + .05);
      }
      for (final ink in [c.textPrimary, c.textSecondary, c.textTertiary, c.accentText]) {
        for (final background in [c.background, c.surface, c.surfaceVariant]) {
          expect(contrast(ink, background), greaterThanOrEqualTo(4.5), reason: '$id $ink on $background');
        }
      }
      expect(contrast(c.onAccent, c.accent), greaterThanOrEqualTo(4.5), reason: id);
    }
    final dark = AppTheme.presetById('rtb_indigo').colors;
    for (final color in [dark.background, dark.surface, dark.surfaceVariant]) {
      final value = oklch(color);
      expect(value.h, inInclusiveRange(265, 275));
      expect(value.c, lessThanOrEqualTo(0.03));
    }
    expect(oklch(dark.background).l, inInclusiveRange(0.238, 0.298));
  });

  test('fresh and unknown choices use default; explicit console survives', () async {
    for (final entry in <(Map<String, Object>, String)>[
      ({}, 'rtb_indigo'),
      ({ThemeProfileStore.activeProfileKey: 'unknown'}, 'rtb_indigo'),
      ({ThemeProfileStore.activeProfileKey: 'console'}, 'console'),
      ({ThemeProfileStore.legacyThemeKey: 'console'}, 'console'),
    ]) {
      SharedPreferences.setMockInitialValues(entry.$1);
      final prefs = await SharedPreferences.getInstance();
      expect((await ThemeProfileStore(prefs).load()).activeProfileId, entry.$2);
    }
  });
}
