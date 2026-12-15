import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/models/agent_profile.dart';
import 'package:hermes_android/core/screens/profiles_screen.dart';
import 'package:hermes_android/core/services/bot_roster_store.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/theme/app_theme.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _connection = SavedConnection(
  id: 'unfinished',
  label: 'QA',
  host: 'hermes.local',
  port: 8642,
  apiKey: 'k',
  useHttps: true,
);

const _remedy =
    'Delete incomplete: finish it with `hermes profile remove half --force` '
    'or keep it with `hermes profile remove half --keep`';

String _payload({bool withUnfinished = true}) => jsonEncode({
  'profiles': [
    {'name': 'default', 'is_default': true},
    {'name': 'ops'},
    {'name': 'half'},
  ],
  if (withUnfinished)
    'unfinished_deletes': [
      {'name': 'half', 'path': '/home/u/.hermes/profiles/half', 'message': _remedy},
    ],
});

DashboardClient _client(String body) => DashboardClient(
  host: 'hermes.local',
  useHttps: true,
  manualToken: 'token',
  httpClientOverride: MockClient((request) async {
    if (request.url.path == '/api/profiles' && request.method == 'GET') {
      return http.Response(body, 200);
    }
    return http.Response('{}', 404);
  }),
);

Future<ConnectionManager> _manager() async {
  SharedPreferences.setMockInitialValues({});
  return ConnectionManager.create(await SharedPreferences.getInstance());
}

Future<void> _pumpScreen(
  WidgetTester tester,
  DashboardClient client, {
  BotRosterRegistry? registry,
}) async {
  final manager = await _manager();
  await tester.pumpWidget(
    MaterialApp(
      locale: const Locale('en'),
      localizationsDelegates: Strings.localizationsDelegates,
      supportedLocales: Strings.supportedLocales,
      theme: AppTheme.fromId('dark'),
      home: ProfilesScreen(
        connection: _connection,
        connManager: manager,
        rosterRegistry: registry ?? BotRosterRegistry(),
        clientOverride: client,
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  group('AgentProfileListing', () {
    test('keeps unfinished deletes off the active roster and carries the remedy', () {
      final listing = AgentProfileListing.fromJson(
        jsonDecode(_payload()) as Map<String, dynamic>,
      );
      expect(listing.profiles.map((p) => p.name), ['default', 'ops']);
      expect(listing.unfinishedDeletes, hasLength(1));
      expect(listing.unfinishedDeletes.single.name, 'half');
      expect(listing.unfinishedDeletes.single.path,
          '/home/u/.hermes/profiles/half');
      expect(listing.unfinishedDeletes.single.message, _remedy);
    });

    test('an older server without the field lists every profile', () {
      final listing = AgentProfileListing.fromJson(
        jsonDecode(_payload(withUnfinished: false)) as Map<String, dynamic>,
      );
      expect(listing.profiles.map((p) => p.name), ['default', 'ops', 'half']);
      expect(listing.unfinishedDeletes, isEmpty);
    });

    test('a malformed unfinished_deletes row is ignored, never fatal', () {
      final listing = AgentProfileListing.fromJson({
        'profiles': [
          {'name': 'default', 'is_default': true},
        ],
        'unfinished_deletes': [
          'nope',
          {'path': '/no-name'},
          {'name': '  '},
          {'name': 'half', 'message': 42},
        ],
      });
      expect(listing.profiles.map((p) => p.name), ['default']);
      expect(listing.unfinishedDeletes.map((u) => u.name), ['half']);
      expect(listing.unfinishedDeletes.single.message, '42');
    });
  });

  testWidgets('getProfiles never returns an unfinished delete as active', (
    tester,
  ) async {
    final profiles = await _client(_payload()).getProfiles();
    expect(profiles.map((p) => p.name), ['default', 'ops']);
  });

  testWidgets('profiles screen hides the unfinished delete and shows the remedy', (
    tester,
  ) async {
    await _pumpScreen(tester, _client(_payload()));
    expect(find.byKey(const ValueKey('profile-row-ops')), findsOneWidget);
    expect(find.byKey(const ValueKey('profile-row-half')), findsNothing);
    expect(find.byKey(const ValueKey('profiles-recovery-notice')), findsOneWidget);
    expect(find.text(_remedy), findsOneWidget);
  });

  testWidgets('the recovery notice is dismissible and stays dismissed', (
    tester,
  ) async {
    await _pumpScreen(tester, _client(_payload()));
    expect(find.byKey(const ValueKey('profiles-recovery-notice')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('profiles-recovery-dismiss')));
    await tester.pumpAndSettle();
    expect(find.text(_remedy), findsNothing);
    // A reload does not bring the same dismissed notice back.
    await tester.tap(find.byTooltip('Reload'));
    await tester.pumpAndSettle();
    expect(find.text(_remedy), findsNothing);
  });

  testWidgets('a legacy server shows no recovery notice', (tester) async {
    await _pumpScreen(tester, _client(_payload(withUnfinished: false)));
    expect(find.byKey(const ValueKey('profiles-recovery-notice')), findsNothing);
    expect(find.byKey(const ValueKey('profile-row-half')), findsOneWidget);
  });
}
