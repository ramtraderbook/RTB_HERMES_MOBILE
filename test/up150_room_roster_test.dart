import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/bots/ui/room/room_prefs.dart';
import 'package:hermes_android/core/models/agent_profile.dart';
import 'package:hermes_android/core/models/hosted_groups.dart';
import 'package:hermes_android/core/models/kanban.dart';
import 'package:hermes_android/core/models/mission_control.dart';
import 'package:hermes_android/core/screens/mission_control_screen.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/mission_control_repository.dart';
import 'package:hermes_android/core/theme/app_theme.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'bots/room/room_fixtures.dart';

void main() {
  for (final (label, seatable, explicitName, expected) in const [
    ('seatable roster', ['builder', 'review'], '', 'builder, review'),
    ('legacy with blank name', null, '', 'builder, review'),
    ('legacy roster', null, 'Custom room', 'Custom room'),
  ]) {
    testWidgets('$label keeps the correct choices and submits the right name', (tester) async {
      final source = _Source(seatable: seatable);
      await _pump(tester, source);
      await tester.tap(_key('bot-mode-dock-create'));
      await tester.pumpAndSettle();
      await tester.tap(_key('bot-mode-create-room'));
      await tester.pumpAndSettle();
      expect(_key('mission-hosted-create-member-radar'), seatable == null ? findsOneWidget : findsNothing);
      if (explicitName.isNotEmpty) {
        await tester.enterText(_key('mission-hosted-create-name'), explicitName);
      }
      for (final profile in ['builder', 'review']) {
        final row = _key('mission-hosted-create-member-$profile');
        await tester.ensureVisible(row);
        await tester.tap(row);
        await tester.pumpAndSettle();
      }
      await tester.tap(_key('mission-hosted-create-confirm'));
      await tester.pumpAndSettle();
      expect(source.created, hasLength(1));
      final (name, profiles, generation) = source.created.single;
      expect(name, expected);
      expect(profiles, ['builder', 'review']);
      expect(generation, 3);
      expect(_key('mission-hosted-create-dialog'), findsNothing);
    });
  }

  testWidgets('room list counts replies after the device marker, not owner messages', (tester) async {
    final semantics = tester.ensureSemantics();
    try {
      final seq = EventSeq();
      final first = seq.user('opening');
      final discussion = first['event_id'] as String;
      final log = buildLog([
        first,
        seq.member('m-builder', 'builder', 'seen', discussion),
        seq.user('thanks'),
        seq.member('m-review', 'review', 'new one', discussion),
        seq.member('m-builder', 'builder', 'new two', discussion),
      ]);
      final room = buildRoom(latestSeq: log.latestSeq);
      final source = _Source(room: room, log: log);
      final prefs = await _pump(tester, source);
      final count = find.byWidgetPredicate((w) {
        final key = w.key;
        return key is ValueKey<String> && key.value.startsWith('roster-room-unread-');
      });
      expect(count, findsNothing, reason: 'no marker until the room was read');
      final marker = SharedPreferencesRoomPrefs(prefs);
      await marker.setLastSeenSeq(roomPrefsKey(room), 2);
      await tester.pumpAndSettle();
      expect(count, findsOneWidget);
      expect(find.text('2 unread'), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp('2 unread')), findsOneWidget);
      await marker.setLastSeenSeq(roomPrefsKey(room), 5);
      await tester.pumpAndSettle();
      expect(count, findsNothing);
    } finally {
      semantics.dispose();
    }
  });
}

Finder _key(String key) => find.byKey(ValueKey(key));
const _id = 'screen-connection';

Future<SharedPreferences> _pump(WidgetTester tester, _Source source, {Map<String, Object> values = const {}}) async {
  SharedPreferences.setMockInitialValues(values);
  final prefs = await SharedPreferences.getInstance();
  final manager = await ConnectionManager.create(prefs);
  addTearDown(manager.dispose);
  await tester.pumpWidget(MaterialApp(
    locale: const Locale('en'),
    localizationsDelegates: Strings.localizationsDelegates,
    supportedLocales: Strings.supportedLocales,
    theme: AppTheme.fromId('dark'),
    home: MissionControlScreen(
      connection: SavedConnection(id: _id, label: 'Screen', host: 'localhost', port: 8642, apiKey: 'unused'),
      connManager: manager,
      dataSource: source,
    ),
  ));
  await tester.pumpAndSettle();
  return prefs;
}

class _Source implements MissionControlDataSource, MissionHostedGroupsDataSource {
  final List<String>? seatable;
  final HostedGroupRoom? room;
  final HostedGroupLogPage? log;
  final created = <(String, List<String>, int)>[];
  _Source({this.seatable, this.room, this.log});

  @override
  Future<MissionBackendSnapshot> load() async => MissionBackendSnapshot(
    profiles: const [
      AgentProfile(name: 'builder'),
      AgentProfile(name: 'review'),
      AgentProfile(name: 'radar'),
    ],
    board: const KanbanBoard(columns: []),
    profilesCapability: MissionCapabilityState.available,
    sessionsCapability: MissionCapabilityState.available,
    kanbanCapability: MissionCapabilityState.available,
    hostedGroupsCapability: MissionCapabilityState.available,
    hostedGroups: HostedGroupsSnapshot(
      capabilities: GroupsCapabilities.tryParse({
        'protocol_version': 2,
        'driver': true,
        'methods': ['groups.capabilities', 'groups.create', 'groups.log', 'groups.list', 'groups.state'],
        'max_log_limit': 50,
        if (seatable != null) 'seatable_profiles': seatable,
      }, connectionId: _id, generation: 3),
      rooms: [?room],
      logs: [?log],
    ),
    loadedAt: DateTime.fromMillisecondsSinceEpoch(1),
  );

  @override
  Future<HostedGroupRoom> createHostedGroup({required String name, required List<HostedGroupCreateMember> members, required int generation}) async {
    created.add((name, members.map((m) => m.profile).toList(), generation));
    return buildRoom(name: name);
  }

  @override
  Stream<KanbanEvent>? watchKanban({required int since}) => null;

  @override
  void close() {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
