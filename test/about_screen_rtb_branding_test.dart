import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/screens/about_screen.dart';
import 'package:hermes_android/core/theme/app_theme.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher_platform_interface/link.dart';
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';

class _Launcher extends UrlLauncherPlatform {
  final opened = <String>[];

  @override
  LinkDelegate? get linkDelegate => null;

  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async {
    opened.add(url);
    return true;
  }
}

void main() {
  testWidgets('About presents RTB identity and hides the pending X link', (tester) async {
    PackageInfo.setMockInitialValues(appName: 'RTB', packageName: 'test', version: '1.2.3', buildNumber: '4', buildSignature: '');
    await tester.pumpWidget(MaterialApp(theme: AppTheme.fromId('dark'), locale: const Locale('es'), localizationsDelegates: Strings.localizationsDelegates, supportedLocales: Strings.supportedLocales, home: const AboutScreen(xHandle: '')));
    await tester.pumpAndSettle();
    expect(find.text('RTB Hermes Mobile'), findsOneWidget);
    expect(find.text('© 2026 RTB (ramtraderbook)'), findsOneWidget);
    expect(find.text('v1.2.3+4'), findsOneWidget);
    expect(find.textContaining('Basado en Hermes Console'), findsOneWidget);
    expect(find.byKey(const Key('about-x-link')), findsNothing);
    expect(find.textContaining('hermes.xpetalab.dev'), findsNothing);
  });

  testWidgets('A supplied X handle reveals its row', (tester) async {
    await tester.pumpWidget(MaterialApp(theme: AppTheme.fromId('dark'), localizationsDelegates: Strings.localizationsDelegates, supportedLocales: Strings.supportedLocales, home: const AboutScreen(xHandle: 'example')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('about-x-link')), findsOneWidget);
    expect(find.text('@example'), findsOneWidget);
  });

  testWidgets('Default X link displays and opens the RTB account', (tester) async {
    final previous = UrlLauncherPlatform.instance;
    final launcher = _Launcher();
    UrlLauncherPlatform.instance = launcher;
    addTearDown(() => UrlLauncherPlatform.instance = previous);
    await tester.pumpWidget(MaterialApp(theme: AppTheme.fromId('dark'), localizationsDelegates: Strings.localizationsDelegates, supportedLocales: Strings.supportedLocales, home: const AboutScreen()));
    await tester.pumpAndSettle();
    final row = find.byKey(const Key('about-x-link'));
    expect(row, findsOneWidget);
    expect(find.descendant(of: row, matching: find.text('@ramTraderBook')), findsOneWidget);
    await tester.ensureVisible(row);
    await tester.pumpAndSettle();
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(launcher.opened, ['https://x.com/ramTraderBook']);
  });

  testWidgets('Privacy policy opens and renders the bundled document', (tester) async {
    await tester.pumpWidget(MaterialApp(theme: AppTheme.fromId('dark'), localizationsDelegates: Strings.localizationsDelegates, supportedLocales: Strings.supportedLocales, home: const AboutScreen()));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Privacy policy'));
    await tester.pumpAndSettle();
    expect(find.textContaining('RTB Hermes Mobile privacy policy', findRichText: true), findsWidgets);
  });
}
