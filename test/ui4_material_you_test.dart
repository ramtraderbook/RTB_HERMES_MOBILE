import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/theme/app_theme.dart';
import 'package:hermes_android/core/theme/system_color.dart';
import 'package:hermes_android/core/widgets/hermes_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final palette = ColorScheme.fromSeed(seedColor: Colors.teal, brightness: Brightness.dark);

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
