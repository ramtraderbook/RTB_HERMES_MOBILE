import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/bots/data/bot_mode_repository.dart';
import 'package:hermes_android/core/bots/data/gateway_socket_meter.dart';
import 'package:hermes_android/core/bots/ui/roster/dots_home_model.dart';
import 'package:hermes_android/core/bots/ui/roster/dots_home_view.dart';
import 'package:hermes_android/core/bots/ui/roster/living_bot_face.dart';
import 'package:hermes_android/core/bots/ui/roster/roster_model.dart';
import 'package:hermes_android/core/models/agent_profile.dart';
import 'package:hermes_android/core/models/desktop_active_session.dart';
import 'package:hermes_android/core/models/hosted_groups.dart';
import 'package:hermes_android/core/models/mission_control.dart';
import 'package:hermes_android/core/theme/app_theme.dart';
import 'package:hermes_android/l10n/app_localizations.dart';

BotRosterEntry _bot(String name, {bool isDefault = false}) => BotRosterEntry(
  agent: MissionAgent(
    profile: AgentProfile(name: name, isDefault: isDefault),
    status: MissionAgentStatus.idle,
    statusEvidence: '',
    usage: const MissionUsage(),
  ),
  signal: BotFaceSignal.idle,
);

final class _RosterGateway implements BotModeGateway {
  final calls = <String>[];
  final List<AgentProfile> profiles;

  _RosterGateway(this.profiles);

  @override
  Future<List<AgentProfile>> listProfiles() async {
    calls.add('profiles.list');
    return profiles;
  }

  @override
  Future<DesktopActiveSessionList> listActiveSessions() async {
    calls.add('session.active_list');
    return const DesktopActiveSessionList();
  }

  @override
  Future<GroupsCapabilities> groupCapabilities() async {
    calls.add('groups.capabilities');
    throw StateError('rooms stay unloaded');
  }

  @override
  Future<List<HostedGroupRoom>> listGroups({required int generation}) async {
    calls.add('groups.list');
    return const [];
  }

  @override
  Future<({HostedGroupRoom room, RoomDriverStatus? driverStatus})> groupState(
    String roomId, {
    required int generation,
  }) async =>
      throw UnimplementedError();

  @override
  Future<HostedGroupLogPage> groupLog(
    String roomId, {
    required int sinceSeq,
    required int limit,
    required int generation,
  }) async => throw UnimplementedError();

  @override
  Future<HostedGroupRoom> stopGroup(
    String roomId, {
    required int generation,
  }) async => throw UnimplementedError();

  @override
  Future<HostedGroupRoom> retryGroupTask(
    String roomId, {
    required String taskId,
    required int generation,
  }) async => throw UnimplementedError();

  @override
  Future<HostedGroupRoom> approveGroupTask(
    String roomId, {
    required RoomApprovalAction action,
    required String choice,
    required int generation,
  }) async => throw UnimplementedError();

  @override
  Future<AgentProfileSessionSummary?> findBotChatByTitle(
    String profile,
  ) async => null;
}

List<AgentProfile> _fiveHundred() => [
  for (var i = 0; i < 499; i++)
    AgentProfile(name: 'b${i.toString().padLeft(3, '0')}'),
  const AgentProfile(name: 'default', isDefault: true),
];

void main() {
  test('500 profiles keep one principal and do not preload history or sockets', () async {
    final profiles = _fiveHundred();
    expect(profiles, hasLength(500));
    expect(hermesGeneral(profiles)!.name, 'default');
    expect(profiles.where(isHermesGeneral), hasLength(1));
    expect(
      isHermesGeneral(const AgentProfile(name: 'hermes', isDefault: true)),
      isFalse,
    );

    final gateway = _RosterGateway(profiles);
    final before = GatewaySocketMeter.instance.totalOpened;
    final snapshot = await BotModeRepository(gateway: gateway).load();
    expect(snapshot.bots, hasLength(500));
    expect(gateway.calls, isNot(contains('session.history')));
    expect(gateway.calls.where((call) => call == 'profiles.list'), ['profiles.list']);
    expect(GatewaySocketMeter.instance.totalOpened, before);
  });

  testWidgets('the roster virtualizes a 500 profile fixture', (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final bots = [
      for (var i = 0; i < 499; i++) _bot('b${i.toString().padLeft(3, '0')}'),
      _bot('default', isDefault: true),
    ];
    expect(bots, hasLength(500));
    final layout = DotsHomeLayout.build(bots: bots, rooms: const []);
    expect(layout.main!.profile.name, 'default');
    expect(layout.team, hasLength(499));
    expect(hermesGeneral(bots.map((bot) => bot.profile))!.name, 'default');

    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: Strings.localizationsDelegates,
        supportedLocales: Strings.supportedLocales,
        theme: AppTheme.hermesRedDark,
        home: Scaffold(
          body: DotsHomeView(
            bots: bots,
            rooms: const [],
            avatarCache: null,
            searchOpen: ValueNotifier(false),
            onOpenBot: (_) {},
            onBotActions: (_) {},
            onOpenRoom: (_) {},
          ),
        ),
      ),
    );
    await tester.pump();
    final mounted = find
        .byWidgetPredicate(
          (widget) =>
              widget.key is ValueKey<String> &&
              (widget.key! as ValueKey<String>).value.startsWith('dots-tile-'),
        )
        .evaluate()
        .length;
    expect(mounted, greaterThan(0));
    expect(mounted, lessThan(40));
    expect(find.byKey(const ValueKey('dots-tile-b498')), findsNothing);
  });
}
