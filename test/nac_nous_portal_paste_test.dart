// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Hermes Console contributors
//
// RTB: an obsolete Nous entry must use the manual Dashboard flow.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/screens/onboarding/manual_connect_page.dart';
import 'package:hermes_android/core/services/dashboard_address.dart';
import 'package:url_launcher_platform_interface/link.dart';
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';

import 'support/onboarding_fakes.dart';

class _Browser extends UrlLauncherPlatform {
  final opened = <String>[];

  @override
  LinkDelegate? get linkDelegate => null;

  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async {
    opened.add(url);
    return true;
  }
}

Future<void> _open(
  WidgetTester tester, {
  String language = 'es',
  String theme = 'dark',
  double scale = 1,
  ValueChanged<ConnectRequest>? onConnect,
}) async {
  tester.view.physicalSize = const Size(320, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    onboardingHost(
      ManualConnectPage(
        way: ConnectWay.nous,
        onHelp: () {},
        onScan: () {},
        connect: (request) async {
          onConnect?.call(request);
          return null;
        },
        probe: (_) async => const HostProbeResult(HostVerdict.silent),
      ),
      language: language,
      theme: theme,
      scale: scale,
    ),
  );
  await tester.pumpAndSettle();
}

_Browser _browser() {
  final previous = UrlLauncherPlatform.instance;
  final browser = _Browser();
  UrlLauncherPlatform.instance = browser;
  addTearDown(() => UrlLauncherPlatform.instance = previous);
  return browser;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('obsolete Nous entry opens the private manual Dashboard form', (
    tester,
  ) async {
    final browser = _browser();
    await _open(tester);
    expect(find.byKey(const ValueKey('manual-nous-portal')), findsNothing);
    expect(find.byKey(const ValueKey('manual-nous-paste')), findsNothing);
    expect(find.byKey(const ValueKey('manual-address')), findsOneWidget);
    expect(browser.opened, isEmpty);
    expect(tester.takeException(), isNull);
  });

  for (final language in [
    'es',
    'en',
    'pt',
    'de',
    'fr',
    'it',
    'ja',
    'ko',
    'zh',
  ]) {
    for (final theme in ['dark', 'light', 'midnight', 'midnight-light']) {
      testWidgets('$language/$theme: manual fallback fits at 320 dp with 2x text', (
        tester,
      ) async {
        await _open(tester, language: language, theme: theme, scale: 2);
        expect(find.byKey(const ValueKey('manual-nous-portal')), findsNothing);
        expect(find.byKey(const ValueKey('manual-address')), findsOneWidget);
        expect(
          tester.getSize(find.byKey(const ValueKey('manual-connect'))).height,
          greaterThanOrEqualTo(48),
        );
        expect(tester.takeException(), isNull);
      });
    }
  }

  test('a Nous Cloud host is found in a URL, a bare host or a sentence', () {
    expect(
      ManualConnectPageHosts.nousCloudHostIn(
        'https://Ana-Lab.agents.nousresearch.com/dashboard?x=1',
      ),
      'ana-lab.agents.nousresearch.com',
    );
    expect(
      ManualConnectPageHosts.nousCloudHostIn('ana.agents.nousresearch.com'),
      'ana.agents.nousresearch.com',
    );
    expect(
      ManualConnectPageHosts.nousCloudHostIn(
        'mi agente: https://ana.agents.nousresearch.com y más',
      ),
      'ana.agents.nousresearch.com',
    );
  });

  test('anything else is left alone', () {
    for (final text in [
      '',
      'hola',
      'https://example.com',
      'https://agents.nousresearch.com',
      'https://evil.com/?u=ana.agents.nousresearch.com.evil.com',
      'https://portal.nousresearch.com/agents',
    ]) {
      expect(
        ManualConnectPageHosts.nousCloudHostIn(text),
        isNull,
        reason: text,
      );
    }
  });
}
