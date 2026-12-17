import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/screens/settings_screen.dart';
import 'package:hermes_android/core/settings/settings_sections.dart';
import 'package:hermes_android/core/theme/app_theme.dart';
import 'package:hermes_android/core/widgets/chat/embeds/embed_consent_store.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/nav_harness.dart';

void main() {
  testWidgets('Settings Chat offers a default-on, persistent card switch', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await EmbedConsentStore.load(prefs);
    addTearDown(() => EmbedConsentStore.debugUse(null));
    navView(tester, size: const Size(390, 4000));
    final manager = await navManager();
    Widget screen() => MaterialApp(
      locale: const Locale('en'),
      localizationsDelegates: Strings.localizationsDelegates,
      supportedLocales: Strings.supportedLocales,
      theme: AppTheme.hermesRedDark,
      home: SettingsSectionScreen(
        section: SettingsSection.chat,
        connection: navConnection(),
        connManager: manager,
      ),
    );
    await tester.pumpWidget(screen());
    await tester.pumpAndSettle();

    final row = find.byKey(const ValueKey('settings-auto-show-cards'));
    final toggle = find.descendant(of: row, matching: find.byType(Switch));
    expect(find.text('Show cards automatically'), findsOneWidget);
    expect(tester.widget<Switch>(toggle).value, isTrue);
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(toggle).value, isFalse);

    await tester.pumpWidget(const SizedBox());
    await EmbedConsentStore.load(prefs);
    await tester.pumpWidget(screen());
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(toggle).value, isFalse);
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(toggle).value, isTrue);
    await tester.pumpWidget(const SizedBox());
  });
}
