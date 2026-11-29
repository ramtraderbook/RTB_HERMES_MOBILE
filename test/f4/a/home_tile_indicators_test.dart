import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/bots/ui/roster/roster_model.dart';
import 'package:hermes_android/core/bots/ui/roster/living_bot_face.dart';
import 'package:hermes_android/core/models/agent_profile.dart';
import 'package:hermes_android/core/models/mission_control.dart';
import 'package:hermes_android/core/models/room_member_status.dart';

import 'home_search_favorites_test.dart' as fixtures;

void main() {
  testWidgets('home tile shows the canonical chat preview on one line', (tester) async {
    final search = ValueNotifier(false);
    addTearDown(search.dispose);
    final agent = MissionAgent(
      profile: const AgentProfile(name: 'atlas', canonicalSession: AgentProfileSessionSummary(id: 'session', preview: 'Latest message')),
      status: MissionAgentStatus.idle,
      statusEvidence: '',
      usage: const MissionUsage(),
    );
    final entry = BotRosterEntry.from(agent: agent, live: const BotLiveStatus(RoomPresence.idle));
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(fixtures.home([entry], search));
    final preview = tester.widget<Text>(find.byKey(const ValueKey('roster-line-atlas')));
    expect(preview.data, 'Latest message');
    expect(preview.maxLines, 1);
    expect(preview.overflow, TextOverflow.ellipsis);
  });

  testWidgets('pinned idle preview stays hidden and empty preview shows time', (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final search = ValueNotifier(false);
    addTearDown(search.dispose);
    final pinned = fixtures.bot('atlas', pinned: true);
    final timed = fixtures.bot('beacon');
    await tester.pumpWidget(fixtures.home([
      BotRosterEntry(agent: pinned.agent, signal: BotFaceSignal.idle, preview: 'Pinned preview'),
      BotRosterEntry(agent: timed.agent, signal: BotFaceSignal.idle, at: DateTime.now()),
    ], search));
    expect(tester.widget<Text>(find.byKey(const ValueKey('roster-line-atlas'))).data!.trim(), isEmpty);
    expect(tester.widget<Text>(find.byKey(const ValueKey('roster-line-beacon'))).data!.trim(), isNotEmpty);
  });

  testWidgets('working tile shows its working status instead of preview', (tester) async {
    final search = ValueNotifier(false);
    addTearDown(search.dispose);
    final entry = BotRosterEntry(
      agent: MissionAgent(
        profile: const AgentProfile(name: 'atlas'),
        status: MissionAgentStatus.idle,
        statusEvidence: '',
        usage: const MissionUsage(),
      ),
      signal: BotFaceSignal.working,
      workingOn: 'Reviewing changes',
      preview: 'Latest message',
    );
    await tester.pumpWidget(fixtures.home([entry], search));
    final status = find.text('Working');
    expect(status, findsOneWidget);
    expect(tester.widget<Text>(status).maxLines, 1);
    expect(find.textContaining('Latest message'), findsNothing);
  });
}
