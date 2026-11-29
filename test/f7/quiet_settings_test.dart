import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/screens/quiet_settings_section.dart';
import 'package:hermes_android/core/services/notifications/quiet_policy.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('mute and unmute a bot and turn quiet hours on', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(MaterialApp(
      locale: const Locale('en'),
      localizationsDelegates: Strings.localizationsDelegates,
      supportedLocales: Strings.supportedLocales,
      home: Scaffold(body: SingleChildScrollView(child: QuietSettingsSection(prefs: prefs))),
    ));
    expect(find.byKey(const ValueKey('quiet-note')), findsOneWidget);

    await tester.enterText(find.byKey(const ValueKey('quiet-bot-field')), 'Research');
    await tester.tap(find.byKey(const ValueKey('quiet-bot-add')));
    await tester.pumpAndSettle();
    expect(QuietPolicy(prefs).mutedProfiles, {'research'});
    expect(find.byKey(const ValueKey('quiet-muted-research')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('quiet-unmute-research')));
    await tester.pumpAndSettle();
    expect(QuietPolicy(prefs).mutedProfiles, isEmpty);

    await tester.tap(find.byKey(const ValueKey('quiet-hours-switch')));
    await tester.pumpAndSettle();
    final policy = QuietPolicy(prefs);
    expect(policy.quietHoursEnabled, isTrue);
    expect(policy.inQuietHours(DateTime(2026, 1, 1, 23)), isTrue);
    expect(policy.inQuietHours(DateTime(2026, 1, 1, 12)), isFalse);
  });
}
