import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/theme/app_theme.dart';
import 'package:hermes_android/core/theme/system_color.dart';
import 'package:hermes_android/core/widgets/hermes_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final palette = ColorScheme.fromSeed(seedColor: Colors.teal, brightness: Brightness.dark);

  test('disabled startup refresh does not query the platform or rebuild the theme', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    var calls = 0;
    const channel = MethodChannel('hermes/system_color');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      calls++;
      return 0xff009688;
    });
    addTearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));
    SharedPreferences.setMockInitialValues({});
    final prefs = SystemColorPrefs(await SharedPreferences.getInstance());
    addTearDown(prefs.dispose);
    var rebuilds = 0;
    prefs.addListener(() => rebuilds++);
    await prefs.refresh();
    expect(calls, 0);
    expect(rebuilds, 0);
  });

  test('default off leaves the original theme identical', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = SystemColorPrefs(await SharedPreferences.getInstance(), palette: palette);
    final original = AppTheme.hermesRedDark;
    expect(prefs.enabled, isFalse);
    expect(identical(prefs.apply(original), original), isTrue);
  });

  test('opt-in persists and applies the platform palette', () async {
    SharedPreferences.setMockInitialValues({});
    final store = await SharedPreferences.getInstance();
    final prefs = SystemColorPrefs(store, palette: palette);
    await prefs.setEnabled(true);
    expect(prefs.enabled, isTrue);
    expect(store.getBool('system_dynamic_color'), isTrue);
    final theme = prefs.apply(AppTheme.hermesRedDark);
    expect(theme.colorScheme.primary, palette.primary);
    expect(theme.hermes.accent, palette.primary);
  });

  test('dynamic colors preserve Amber typography and component geometry', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = SystemColorPrefs(await SharedPreferences.getInstance(), palette: palette);
    await prefs.setEnabled(true);
    final amber = AppTheme.fromPreset(AppTheme.presets.firstWhere((p) => p.id == 'amber'));
    final result = prefs.apply(amber);
    expect(result.hermes.accent, palette.primary);
    expect(result.textTheme.headlineSmall!.fontWeight, FontWeight.w700);
    expect(result.textTheme.headlineSmall!.letterSpacing, 0.5);
    expect(result.cardTheme.shape, amber.cardTheme.shape);
    expect(result.hermesComponents.profile, amber.hermesComponents.profile);
  });

  test('RTB Indigo opt-in changes colors, not typography or geometry', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = SystemColorPrefs(await SharedPreferences.getInstance(), palette: palette);
    final original = AppTheme.fromId('rtb_indigo');
    expect(identical(prefs.apply(original), original), isTrue);
    await prefs.setEnabled(true);
    final recolored = prefs.apply(original);
    expect(recolored.hermes.accent, palette.primary);
    expect(recolored.hermes.accent, isNot(original.hermes.accent));
    expect(recolored.textTheme, original.textTheme);
    expect(recolored.cardTheme.shape, original.cardTheme.shape);
    expect(recolored.hermesComponents.profile, original.hermesComponents.profile);
    expect(AppTheme.defaultThemeId, 'rtb_indigo');
    await prefs.setEnabled(false);
    expect(identical(prefs.apply(original), original), isTrue);
  });

  testWidgets('opening settings discovers support without notifying the app until opt-in', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    const channel = MethodChannel('hermes/system_color');
    var calls = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      calls++;
      return 0xff009688;
    });
    addTearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));
    SharedPreferences.setMockInitialValues({});
    var themeChanges = 0;
    final prefs = SystemColorPrefs(await SharedPreferences.getInstance(), onThemeChanged: () => themeChanges++);
    addTearDown(prefs.dispose);
    var notifications = 0;
    prefs.addListener(() => notifications++);
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: SystemColorSetting(
      prefs: prefs, label: 'Use system colors', unsupported: 'Requires Android 12 or later',
    ))));
    await tester.pumpAndSettle();
    expect(calls, 1);
    expect(notifications, 0);
    expect(themeChanges, 0);
    expect(tester.widget<HermesSwitchTile>(find.byType(HermesSwitchTile)).onChanged, isNotNull);
    await prefs.setEnabled(true);
    await tester.pump();
    expect(prefs.enabled, isTrue);
    expect(notifications, 1);
    expect(themeChanges, 1);
    expect(prefs.apply(AppTheme.hermesRedDark).hermes.accent, prefs.palette!.primary);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('unsupported option is disabled and explains why', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = SystemColorPrefs(await SharedPreferences.getInstance());
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: SystemColorSetting(
      prefs: prefs, label: 'Use system colors', unsupported: 'Requires Android 12 or later',
    ))));
    expect(tester.widget<HermesSwitchTile>(find.byType(HermesSwitchTile)).onChanged, isNull);
    expect(find.text('Requires Android 12 or later'), findsOneWidget);
    await tester.tap(find.byType(HermesSwitchTile));
    expect(prefs.enabled, isFalse);
  });
}
