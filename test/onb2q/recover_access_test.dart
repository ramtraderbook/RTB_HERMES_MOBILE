// SPDX-License-Identifier: GPL-3.0-only
// Password recovery exposes local Hermes guidance, never a remote installer.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/screens/recover_access_page.dart';
import 'package:hermes_android/core/services/official_dashboard_command.dart';
import 'package:hermes_android/core/widgets/dashboard_sign_in_event.dart';
import 'package:hermes_android/l10n/app_localizations.dart';

Future<void> _page(WidgetTester tester, {String locale = 'en'}) async {
  await tester.pumpWidget(
    MaterialApp(
      locale: Locale(locale),
      localizationsDelegates: Strings.localizationsDelegates,
      supportedLocales: Strings.supportedLocales,
      home: const RecoverAccessPage(),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  for (final locale in ['en', 'es']) {
    testWidgets('$locale recovery offers no remote command or share action', (
      tester,
    ) async {
      await _page(tester, locale: locale);
      expect(find.byKey(const ValueKey('recover-access-command')), findsNothing);
      expect(find.byKey(const ValueKey('recover-access-send')), findsNothing);
      expect(find.byKey(const ValueKey('recover-access-system')), findsNothing);
      expect(find.byKey(const ValueKey('recover-access-other')), findsOneWidget);
    });
  }

  testWidgets('the existing Hermes command stays one tap away, not repeated', (
    tester,
  ) async {
    await _page(tester);
    expect(find.text(kOfficialDashboardResetCommand), findsNothing);
    await tester.tap(find.byKey(const ValueKey('recover-access-other')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('dashboard-password-command')),
      findsOneWidget,
    );
  });

  testWidgets('the expired-session card offers it as a second action', (
    tester,
  ) async {
    late Strings s;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: Strings.localizationsDelegates,
        supportedLocales: Strings.supportedLocales,
        home: Builder(
          builder: (c) {
            s = Strings.of(c);
            return const SizedBox();
          },
        ),
      ),
    );
    var opened = 0;
    final event = dashboardSignInEvent(
      str: s,
      browserSession: true,
      onSignIn: () {},
      onRecover: () => opened++,
      onDismissed: () {},
    );
    expect(event.action?.label, s.s2SessionExpiredSignIn);
    expect(event.secondary?.label, s.dashboardSetupForgotPassword);
    event.secondary!.onPressed!();
    expect(opened, 1);
    final other = dashboardSignInEvent(
      str: s,
      browserSession: false,
      onSignIn: () {},
      onRecover: () {},
      onDismissed: () {},
    );
    expect(other.secondary, isNull);
  });
}
