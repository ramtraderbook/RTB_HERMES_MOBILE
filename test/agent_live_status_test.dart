import 'package:flutter/material.dart';
import 'package:hermes_android/core/characters/bot_motion.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/bots/agent_live_status.dart';
import 'package:hermes_android/core/bots/state/mission_live_chats.dart';
import 'package:hermes_android/core/bots/ui/roster/dots_home_view.dart';
import 'package:hermes_android/core/bots/ui/roster/living_bot_face.dart';
import 'package:hermes_android/core/bots/ui/roster/roster_model.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:hermes_android/core/models/agent_profile.dart';
import 'package:hermes_android/core/models/mission_control.dart';
import 'package:hermes_android/core/theme/app_theme.dart';
import 'package:hermes_android/core/screens/chat_screen.dart';
import 'package:hermes_android/core/models/session.dart';
import 'package:hermes_android/core/services/tui_gateway_client.dart';
import 'chat_markdown_collapsible_test.dart' as harness;

void main() {
  testWidgets('halo respects bot motion preference', (tester) async {
    final prefs = BotMotionPrefs.shared;
    await prefs.setAnimate(false);
    addTearDown(() => prefs.setAnimate(true));
    await tester.pumpWidget(MaterialApp(home: BotMotionScope(prefs: prefs, child: const AgentLiveHalo(status: AgentLiveStatus.working, child: SizedBox(width: 40, height: 40)))));
    await tester.pump(const Duration(milliseconds: 600));
    expect(tester.hasRunningAnimations, isFalse);
  });
  test('waiting takes precedence, then working, failure and idle', () {
    expect(agentLiveStatus(running: true, waiting: true, failed: true), AgentLiveStatus.waiting);
    expect(agentLiveStatus(running: true, waiting: false, failed: true), AgentLiveStatus.working);
    expect(agentLiveStatus(running: false, waiting: false, failed: true), AgentLiveStatus.failed);
    expect(agentLiveStatus(running: false, waiting: false, failed: false), AgentLiveStatus.idle);
  });

  test('projection exposes only canonical chat failure', () {
    final snapshot = MissionBackendSnapshot(profiles: [const AgentProfile(name: 'bot')], loadedAt: DateTime(2025));
    MissionAgent project(MissionLivePhase phase, bool canonical) => MissionProjector.build(snapshot: snapshot, liveChats: [MissionLiveChat(profileName: 'bot', sessionId: 'session', title: 'chat', phase: phase, botChat: canonical)]).agents.single;
    expect(project(MissionLivePhase.error, true).botChatFailed, isTrue);
    expect(project(MissionLivePhase.error, false).botChatFailed, isFalse);
    expect(project(MissionLivePhase.idle, true).botChatFailed, isFalse);
  });

  testWidgets('interactive prompts project as waiting', (tester) async {
    final service = await harness.pumpChat(tester, 'Hello');
    final chat = service.of(harness.connection.id, 'details-session', profile: 'default')!;
    chat.adoptDesktopRuntimeForTesting('test-runtime');
    expect(missionPhaseOf(chat), MissionLivePhase.idle);
    for (final (type, payload) in [
      ('clarify.request', {'request_id': 'c1', 'question': 'Continue?'}),
      ('secret.request', {'request_id': 's1', 'env_var': 'TOKEN', 'prompt': 'Token'}),
    ]) {
      chat.deliverDesktopEventForTesting(TuiGatewayEvent(type: type, sessionId: 'test-runtime', payload: payload));
      await tester.pump();
      expect(chat.pendingInteractivePrompt, isNotNull);
      expect(missionPhaseOf(chat), MissionLivePhase.approvalRequired);
      chat.deliverDesktopEventForTesting(TuiGatewayEvent(type: type.replaceFirst('request', 'expire'), sessionId: 'test-runtime', payload: {'request_id': payload['request_id']}));
      await tester.pump();
    }
    await tester.pumpWidget(const SizedBox.shrink());
    service.dispose();
    await tester.pump(const Duration(minutes: 5));
  });

  testWidgets('bot ChatScreen shows live status and halo', (tester) async {
    final service = await harness.pumpChat(tester, 'Hello');
    const botSession = Session(id: 'details-session', title: 'Details', model: 'hermes-agent', source: 'mobile-bot', messageCount: 2, isActive: false, preview: '', startedAt: 0);
    Navigator.of(tester.element(find.byType(Navigator).first)).push(PageRouteBuilder<void>(transitionDuration: Duration.zero, pageBuilder: (_, _, _) => ChatScreen(connection: harness.connection, session: botSession, missionBotProfile: const AgentProfile(name: 'default'))));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    final chat = service.of(harness.connection.id, botSession.id, profile: 'default')!;
    chat.adoptDesktopRuntimeForTesting('test-runtime');
    Future<void> check(String type, Map<String, dynamic> payload, String label, AgentLiveStatus status, Color color) async {
      chat.deliverDesktopEventForTesting(TuiGatewayEvent(type: type, sessionId: 'test-runtime', payload: payload));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      final labelFinder = find.byKey(const ValueKey('agent-live-status-label'));
      expect(labelFinder, findsOneWidget);
      expect(tester.widget<Text>(labelFinder).data, label);
      final halo = find.byKey(ValueKey('agent-live-${status.name}'));
      expect(halo, findsOneWidget);
      final decoration = tester.widget<DecoratedBox>(halo).decoration as BoxDecoration;
      expect((decoration.border! as Border).top.color, color);
    }
    await check('message.start', {}, 'Working', AgentLiveStatus.working, Colors.green);
    final warning = Theme.of(tester.element(find.byKey(const ValueKey('bot-chat-header')))).hermes.warning;
    await check('approval.request', {'request_id': 'approval'}, 'Waiting for you', AgentLiveStatus.waiting, warning);
    await check('error', {'message': 'failed'}, 'Failed', AgentLiveStatus.failed, Colors.red);
    await tester.pumpWidget(const SizedBox.shrink());
    service.dispose();
    await tester.pump(const Duration(minutes: 5));
  });

  testWidgets('roster shows the canonical failed halo', (tester) async {
    final search = ValueNotifier(false);
    addTearDown(search.dispose);
    final agent = MissionAgent(profile: const AgentProfile(name: 'bot'), status: MissionAgentStatus.error, statusEvidence: 'chat.failed:session', usage: const MissionUsage(), botChatFailed: true);
    await tester.pumpWidget(MaterialApp(localizationsDelegates: Strings.localizationsDelegates, supportedLocales: Strings.supportedLocales, home: Scaffold(body: DotsHomeView(bots: [BotRosterEntry(agent: agent, signal: BotFaceSignal.idle)], rooms: const [], avatarCache: null, searchOpen: search, onOpenBot: (_) {}, onBotActions: (_) {}, onOpenRoom: (_) {}))));
    await tester.pump();
    expect(find.byKey(const ValueKey('agent-live-failed')), findsOneWidget);
    expect(tester.getSemantics(find.byKey(const ValueKey('mission-bot-bot'))).label, contains('Failed'));
    await tester.pumpWidget(const SizedBox());
    expect(tester.takeException(), isNull);
  });

  testWidgets('pinned off-screen halos stop and resume on scroll', (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 800));
    final search = ValueNotifier(false);
    addTearDown(() async { search.dispose(); await tester.binding.setSurfaceSize(null); });
    final bots = List.generate(8, (i) => BotRosterEntry(
      agent: MissionAgent(profile: AgentProfile(name: 'p$i', botModeUiMeta: const {'pinned': true}), status: MissionAgentStatus.idle, statusEvidence: '', usage: const MissionUsage()),
      signal: BotFaceSignal.working,
    ));
    await tester.pumpWidget(MaterialApp(localizationsDelegates: Strings.localizationsDelegates, supportedLocales: Strings.supportedLocales, home: Scaffold(body: DotsHomeView(bots: bots, rooms: const [], avatarCache: null, searchOpen: search, onOpenBot: (_) {}, onBotActions: (_) {}, onOpenRoom: (_) {}))));
    await tester.pump();
    bool ticking(String name) => TickerMode.valuesOf(tester.element(find.byKey(ValueKey('dots-pinned-$name'), skipOffstage: false))).enabled;
    expect(ticking('p0'), isTrue);
    expect(ticking('p7'), isFalse);
    await tester.drag(find.byKey(const ValueKey('dots-row-pinned')), const Offset(-900, 0));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    expect(ticking('p0'), isFalse);
    expect(ticking('p7'), isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('halo paints the status colors', (tester) async {
    for (final status in [AgentLiveStatus.working, AgentLiveStatus.waiting, AgentLiveStatus.failed]) {
      await tester.pumpWidget(MaterialApp(home: AgentLiveHalo(status: status, child: const SizedBox(width: 40, height: 40))));
      final finder = find.byKey(ValueKey('agent-live-${status.name}'));
      final box = tester.widget<DecoratedBox>(finder);
      final color = ((box.decoration as BoxDecoration).border! as Border).top.color;
      expect(color, switch (status) { AgentLiveStatus.working => Colors.green, AgentLiveStatus.waiting => Theme.of(tester.element(finder)).hermes.warning, AgentLiveStatus.failed => Colors.red, AgentLiveStatus.idle => Colors.transparent });
    }
    await tester.pumpWidget(const SizedBox());
    expect(tester.takeException(), isNull);
  });

  testWidgets('working avatar moves and stops with reduced motion', (tester) async {
    Widget app(bool reduced) => MaterialApp(
      home: MediaQuery(data: MediaQueryData(disableAnimations: reduced), child: const Center(child: AgentLiveHalo(status: AgentLiveStatus.working, child: SizedBox(key: ValueKey('avatar'), width: 40, height: 40)))),
    );
    await tester.pumpWidget(app(false));
    final before = tester.getTopLeft(find.byKey(const ValueKey('avatar')));
    await tester.pump(const Duration(milliseconds: 600));
    expect(tester.getTopLeft(find.byKey(const ValueKey('avatar'))), isNot(before));
    await tester.pumpWidget(app(true));
    final still = tester.getTopLeft(find.byKey(const ValueKey('avatar')));
    await tester.pump(const Duration(milliseconds: 600));
    expect(tester.getTopLeft(find.byKey(const ValueKey('avatar'))), still);
    await tester.pumpWidget(const SizedBox());
    expect(tester.takeException(), isNull);
  });

  testWidgets('halo is static with reduced motion and returns to idle without a ticker leak', (tester) async {
    Widget app(AgentLiveStatus status, {bool reduced = false}) => MaterialApp(
      home: MediaQuery(data: MediaQueryData(disableAnimations: reduced), child: AgentLiveHalo(status: status, child: const SizedBox(width: 40, height: 40))),
    );
    for (final status in [AgentLiveStatus.working, AgentLiveStatus.waiting, AgentLiveStatus.failed]) {
      await tester.pumpWidget(app(status, reduced: true));
      expect(find.byKey(ValueKey('agent-live-${status.name}')), findsOneWidget);
      expect(tester.hasRunningAnimations, isFalse);
    }
    await tester.pumpWidget(app(AgentLiveStatus.working));
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.hasRunningAnimations, isTrue);
    await tester.pumpWidget(app(AgentLiveStatus.idle));
    expect(find.byKey(const ValueKey('agent-live-idle')), findsNothing);
    await tester.pumpWidget(const SizedBox());
    expect(tester.takeException(), isNull);
  });
}
