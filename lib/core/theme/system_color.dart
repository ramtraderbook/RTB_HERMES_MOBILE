import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_theme.dart';
import '../widgets/hermes_ui.dart';

/// The optional system palette is local to this device; no network is used.
class SystemColorPrefs extends ChangeNotifier {
  SystemColorPrefs(this._prefs, {this.palette});
  static const key = 'system_dynamic_color';
  static const _channel = MethodChannel('hermes/system_color');
  final SharedPreferences _prefs;
  ColorScheme? palette;
  bool _disposed = false;

  bool get enabled => _prefs.getBool(key) ?? false;
  bool get supported => palette != null;

  Future<void> refresh() async {
    ColorScheme? next;
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      try {
        final seed = await _channel.invokeMethod<int>('getSeed');
        if (seed != null) {
          next = ColorScheme.fromSeed(seedColor: Color(seed), brightness: Brightness.dark);
        }
      } on MissingPluginException {
        // Unsupported embedding.
      } on PlatformException {
        // Fall back to the existing theme if Android cannot provide a palette.
      }
    }
    if (_disposed) return;
    palette = next;
    notifyListeners();
  }

  Future<void> setEnabled(bool value) async {
    if (!supported && value) return;
    if (enabled == value) return;
    await _prefs.setBool(key, value);
    if (!_disposed) notifyListeners();
  }

  ThemeData apply(ThemeData theme) {
    final stored = palette;
    if (!enabled || stored == null) return theme;
    final scheme = stored.brightness == theme.brightness
        ? stored
        : ColorScheme.fromSeed(seedColor: stored.primary, brightness: theme.brightness);
    final original = theme.hermes;
    final colors = original.copyWith(
      background: scheme.surface,
      surface: scheme.surfaceContainerLow,
      surfaceVariant: scheme.surfaceContainerHigh,
      accent: scheme.primary,
      accentHover: scheme.primaryContainer,
      accentText: scheme.primary,
      onAccent: scheme.onPrimary,
      textPrimary: scheme.onSurface,
      textSecondary: scheme.onSurfaceVariant,
      textDisabled: scheme.onSurfaceVariant,
      error: scheme.error,
      divider: scheme.outlineVariant,
      secondary: scheme.secondary,
    ).withReadableInk();
    final dynamicTheme = AppTheme.fromPreset(HermesThemePreset(
      id: 'system', name: 'system', tagline: '', brightness: theme.brightness,
      colors: colors, secondary: scheme.secondary,
      fontFamily: theme.textTheme.bodyMedium?.fontFamily ?? 'Inter',
      uppercaseTitles: original.uppercaseTitles,
    ));
    return dynamicTheme.copyWith(colorScheme: scheme);
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

class SystemColorSetting extends StatelessWidget {
  const SystemColorSetting({super.key, required this.prefs, required this.label, required this.unsupported});
  final SystemColorPrefs prefs;
  final String label;
  final String unsupported;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: prefs,
    builder: (context, _) => HermesSwitchTile(
      value: prefs.enabled && prefs.supported,
      onChanged: prefs.supported ? (value) => prefs.setEnabled(value) : null,
      title: label,
      subtitle: prefs.supported ? null : unsupported,
    ),
  );
}
