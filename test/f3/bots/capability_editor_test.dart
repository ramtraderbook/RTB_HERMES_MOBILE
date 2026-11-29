import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/bots/data/effective_capabilities.dart';
import 'package:hermes_android/core/bots/ui/profile/profile_capability_editor.dart';
import 'package:hermes_android/core/services/bot_profile_client.dart';
import 'package:hermes_android/core/theme/app_theme.dart';
import 'package:hermes_android/l10n/app_localizations.dart';

final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
);

final class _Gateway implements BotProfileGateway {
  final configures = <Map<String, dynamic>>[];
  final patches = <Map<String, dynamic>>[];
  var described = <String, dynamic>{
    'name': 'nova',
    'soul': 'Calm',
    'description': 'Notes',
    'model': {'model': 'gpt', 'provider': 'openai'},
    'toolsets_pinned': true,
    'skills': [
      {'name': 'memory', 'enabled': true},
    ],
    'toolsets': [
      {'name': 'web', 'enabled': false},
      {'name': 'files', 'enabled': true},
    ],
    'mcp_servers': [
      {'name': 'docs', 'enabled': true},
    ],
    'restart_required': true,
  };

  @override
  Future<Map<String, dynamic>> describeBotProfile(String profile) async =>
      described;

  @override
  Future<Map<String, dynamic>> configureBotProfile(
    String profile,
    Map<String, dynamic> changes,
  ) async {
    configures.add(changes);
    described = {
      ...described,
      'soul': changes['soul'] ?? described['soul'],
      'toolsets': [
        for (final name in ['web', 'files'])
          {
            'name': name,
            'enabled': (changes['enabled_toolsets'] as List?)?.contains(name) ??
                (described['toolsets'] as List).cast<Map>().any(
                  (row) => row['name'] == name && row['enabled'] == true,
                ),
          },
      ],
    };
    return {'ok': true, 'applied': changes};
  }

  @override
  Future<void> patchBotMetadata(
    String profile,
    Map<String, dynamic> patch, {
    Set<String> remove = const {},
  }) async {
    patches.add(patch);
  }

  @override
  Future<String> duplicateBotProfile(String profile) async => profile;
}

Future<void> _pump(WidgetTester tester, Widget child) {
  tester.view.physicalSize = const Size(800, 1400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  return tester.pumpWidget(
    MaterialApp(
      locale: const Locale('en'),
      localizationsDelegates: Strings.localizationsDelegates,
      supportedLocales: Strings.supportedLocales,
      theme: AppTheme.hermesRedDark,
      home: child,
    ),
  );
}

void main() {
  test('effective capabilities come from describe, and toolsets need a yes', () {
    final parsed = EffectiveProfile.parse({
      'name': 'nova',
      'toolsets': [
        {'name': 'web', 'enabled': false},
      ],
      'skills': [
        {'name': 'memory', 'enabled': true},
      ],
      'new_session_required': true,
    });
    expect(parsed.toolsets.single.enabled, isFalse);
    expect(parsed.skills.single.enabled, isTrue);
    expect(parsed.newSessionRequired, isTrue);
    expect(toolsetChangeNeedsAuthorization(['web']), isTrue);
    expect(toolsetChangeNeedsAuthorization(null), isFalse);
    final changes = officialProfileChanges(
      soul: 'Calm',
      enabledToolsets: const ['web'],
    );
    expect(changes.containsKey('yaml'), isFalse);
    expect(changes.keys, isNot(contains('api_key')));
  });

  test('avatar uses the official set_asset payload', () async {
    final calls = <(String, Map<String, dynamic>)>[];
    final client = BotProfileClient((method, params) async {
      calls.add((method, params));
      return {'ok': true};
    });
    final uri =
        'data:image/png;base64,${base64Encode(_png)}';
    await client.setProfileAvatar('nova', uri);
    expect(calls.single.$1, 'profiles.set_asset');
    expect(calls.single.$2['asset'], 'avatar');
    expect(calls.single.$2['data'], uri);
    expect(calls.single.$2.containsKey('yaml'), isFalse);
  });

  testWidgets('editor shows effective toolsets and asks before applying them', (
    tester,
  ) async {
    final gateway = _Gateway();
    await _pump(
      tester,
      ProfileCapabilityEditor(profile: 'nova', gateway: gateway),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('f3-effective-toolset-web')), findsOneWidget);
    expect(find.text('toolset: web'), findsOneWidget);
    expect(gateway.configures, isEmpty);

    await tester.enterText(find.byKey(const ValueKey('f3-soul')), 'Brisk');
    await tester.enterText(find.byKey(const ValueKey('f3-alias')), 'Nova');
    await tester.ensureVisible(find.byKey(const ValueKey('f3-save')));
    await tester.tap(find.byKey(const ValueKey('f3-save')));
    await tester.pumpAndSettle();
    expect(gateway.patches.single['title'], 'Nova');
    expect(gateway.configures.single['soul'], 'Brisk');
    expect(gateway.configures.single.containsKey('enabled_toolsets'), isFalse);

    await tester.ensureVisible(find.byKey(const ValueKey('f3-toolset-web')));
    await tester.tap(find.byKey(const ValueKey('f3-toolset-web')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('f3-toolset-notice')));
    expect(find.textContaining('new session or a restart'), findsOneWidget);
    expect(gateway.configures, hasLength(1));
    await tester.tap(find.byKey(const ValueKey('f3-authorize')));
    await tester.pumpAndSettle();
    expect(gateway.configures, hasLength(2));
    expect(gateway.configures.last['enabled_toolsets'], contains('web'));
  });

  testWidgets('a soul save does not rewrite skills or MCP, and a skill toggle does', (
    tester,
  ) async {
    final gateway = _Gateway();
    await _pump(
      tester,
      ProfileCapabilityEditor(profile: 'nova', gateway: gateway),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('f3-soul')), 'Brisk');
    await tester.ensureVisible(find.byKey(const ValueKey('f3-save')));
    await tester.tap(find.byKey(const ValueKey('f3-save')));
    await tester.pumpAndSettle();
    expect(gateway.configures.single.containsKey('disabled_skills'), isFalse);
    expect(
      gateway.configures.single.containsKey('enabled_mcp_servers'),
      isFalse,
    );

    await tester.ensureVisible(find.byKey(const ValueKey('f3-skill-memory')));
    await tester.tap(find.byKey(const ValueKey('f3-skill-memory')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('f3-save')));
    await tester.tap(find.byKey(const ValueKey('f3-save')));
    await tester.pumpAndSettle();
    expect(gateway.configures.last['disabled_skills'], ['memory']);
    expect(find.byKey(const ValueKey('f3-mcp-docs')), findsOneWidget);
  });

  testWidgets('provider text is scanned for credentials before configure', (
    tester,
  ) async {
    final gateway = _Gateway();
    await _pump(
      tester,
      ProfileCapabilityEditor(profile: 'nova', gateway: gateway),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('f3-provider')),
      'api_key=sk-test',
    );
    await tester.ensureVisible(find.byKey(const ValueKey('f3-save')));
    await tester.tap(find.byKey(const ValueKey('f3-save')));
    await tester.pumpAndSettle();
    expect(gateway.configures, isEmpty);
    expect(find.text('Credentials do not belong in this form.'), findsOneWidget);
  });
}
