import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_theme.dart';
import '../widgets/hermes_ui.dart';

/// The optional system palette is local to this device; no network is used.
class SystemColorPrefs extends ChangeNotifier {
  SystemColorPrefs(this._prefs, {this.palette, this.onThemeChanged});
  static const key = 'system_dynamic_color';
  static const _channel = MethodChannel('hermes/system_color');
  final SharedPreferences _prefs;
  final VoidCallback? onThemeChanged;
  ColorScheme? palette;
  bool _disposed = false;

  bool get enabled => _prefs.getBool(key) ?? false;
  bool get supported => palette != null;

  Future<void> refresh() async {
    if (!enabled) return;
    await _readPalette();
  }

  /// Discover support when the settings screen is opened, without rebuilding
  /// the app theme while system colors are disabled.
  Future<void> discover() => _readPalette();

  Future<void> _readPalette() async {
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
    if (enabled) {
      notifyListeners();
      onThemeChanged?.call();
    }
  }

  Future<void> setEnabled(bool value) async {
    if (!supported && value) return;
    if (enabled == value) return;
    await _prefs.setBool(key, value);
    if (!_disposed) {
      notifyListeners();
      onThemeChanged?.call();
    }
  }

  ThemeData apply(ThemeData theme) {
    final stored = palette;
    if (!enabled || stored == null || theme.hermes.isAmoled) return theme;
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
    return theme.copyWith(
      colorScheme: scheme,
      scaffoldBackgroundColor: colors.background,
      extensions: [
        for (final extension in theme.extensions.values)
          if (extension is! HermesThemeColors) extension,
        colors,
      ],
    );
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

class SystemColorSetting extends StatefulWidget {
  const SystemColorSetting({super.key, required this.prefs, required this.label, required this.unsupported});
  final SystemColorPrefs prefs;
  final String label;
  final String unsupported;

  @override
  State<SystemColorSetting> createState() => _SystemColorSettingState();
}

class _SystemColorSettingState extends State<SystemColorSetting> {
  @override
  void initState() {
    super.initState();
    _discover();
  }

  @override
  void didUpdateWidget(SystemColorSetting oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.prefs != widget.prefs) _discover();
  }

  Future<void> _discover() async {
    final prefs = widget.prefs;
    await prefs.discover();
    if (mounted && widget.prefs == prefs) setState(() {});
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.prefs,
    builder: (context, _) => HermesSwitchTile(
      value: widget.prefs.enabled && widget.prefs.supported,
      onChanged: widget.prefs.supported ? (value) => widget.prefs.setEnabled(value) : null,
      title: widget.label,
      subtitle: widget.prefs.supported ? null : widget.unsupported,
    ),
  );
}
