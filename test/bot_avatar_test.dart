import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/bots/ui/roster/dots_home_view.dart';
import 'package:hermes_android/core/bots/ui/roster/living_bot_face.dart';
import 'package:hermes_android/core/bots/ui/roster/roster_model.dart';
import 'package:hermes_android/core/characters/bot_character.dart';
import 'package:hermes_android/core/characters/bot_character_store.dart';
import 'package:hermes_android/core/characters/character_face.dart';
import 'package:hermes_android/core/design/tokens.dart';
import 'package:hermes_android/core/home/board/home_board_data.dart';
import 'package:hermes_android/core/home/board/home_board_tiles.dart';
import 'package:hermes_android/core/models/agent_profile.dart';
import 'package:hermes_android/core/models/profile_identity.dart';
import 'package:hermes_android/core/models/mission_control.dart';
import 'package:hermes_android/core/screens/chat_screen.dart';
import 'package:hermes_android/core/services/active_chat_service.dart';
import 'package:hermes_android/core/services/app_lock.dart';
import 'package:hermes_android/core/services/approval_policy.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/font_size_service.dart';
import 'package:hermes_android/core/services/notifications/notification_service.dart';
import 'package:hermes_android/core/services/secure_storage.dart';
import 'package:hermes_android/core/services/sftp_transfer_service.dart';
import 'package:hermes_android/core/services/ssh_manager.dart';
import 'package:hermes_android/core/services/ssh_session_service.dart';
import 'package:hermes_android/core/theme/app_theme.dart';
import 'package:hermes_android/core/theme/look_feel.dart';
import 'package:hermes_android/core/widgets/bot_avatar.dart';
import 'package:hermes_android/core/widgets/hermes_bot_face.dart';
import 'package:hermes_android/core/widgets/room_team_row.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:hermes_android/main.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/test_api_client.dart';

Finder get _avatar => find.byType(BotAvatar);
const _generated = ValueKey('generated-bot-avatar');

Widget _host(Widget child, {ThemeData? theme}) => MaterialApp(
  theme: theme ?? AppTheme.fromId(AppTheme.defaultThemeId),
  locale: const Locale('es'),
  localizationsDelegates: Strings.localizationsDelegates,
  supportedLocales: Strings.supportedLocales,
  home: Scaffold(body: TickerMode(enabled: false, child: child)),
);

Widget _homeFace(AgentProfile profile, {bool announce = false}) => HomeFace(
  profileName: profile.name,
  data: HomeBoardData(now: DateTime(2026), profiles: [profile]),
  dot: false,
  announce: announce,
);

Widget _noFace(String id, String title) => RoomMemberAvatar(
  profileName: id,
  profile: null,
  avatarCache: null,
  botId: id,
  displayName: title,
  size: HermesSpace.x8,
);

HermesBlobatarFaceVisual _visual(WidgetTester tester, Finder face) =>
    tester.widget<HermesBotFace>(face).visual as HermesBlobatarFaceVisual;

double _contrast(Color a, Color b) {
  final x = a.computeLuminance();
  final y = b.computeLuminance();
  return x > y ? (x + .05) / (y + .05) : (y + .05) / (x + .05);
}

void main() {
  testWidgets('a configured face is kept in Home and rooms', (tester) async {
    const profile = AgentProfile(
      name: 'rtb-web',
      botModeUiMeta: {'title': 'RTB WEB', 'shape': 'blobatar::triangle'},
    );
    await tester.pumpWidget(_host(Row(children: [
      _homeFace(profile),
      const RoomMemberAvatar(
        profileName: 'rtb-web', profile: profile, avatarCache: null,
      ),
    ])));
    expect(_avatar, findsNWidgets(2));
    expect(find.byType(HermesBotFace), findsNWidgets(2));
    expect(find.byKey(_generated), findsNothing);
  });

  testWidgets('unconfigured profiles keep their original coloured robots', (tester) async {
    const social = AgentProfile(name: 'rtb-social');
    const web = AgentProfile(name: 'rtb-web');
    await tester.pumpWidget(_host(Row(children: [
      _homeFace(social),
      _homeFace(web),
      const RoomMemberAvatar(
        profileName: 'rtb-web', profile: web, avatarCache: null,
      ),
    ])));
    expect(_avatar, findsNWidgets(3));
    expect(find.byKey(_generated), findsNothing);
    final faces = find.byType(HermesBotFace);
    expect(faces, findsNWidgets(3));
    for (final (index, id) in ['rtb-social', 'rtb-web', 'rtb-web'].indexed) {
      final expected = HermesBlobatarFaceVisual.tryParse(
        profileName: id,
        shapeWire: 'blobatar',
      )!;
      final actual = _visual(tester, faces.at(index));
      expect(actual.seed, expected.seed);
      expect(actual.headColor, expected.headColor);
    }
  });

  testWidgets('the saved Studio character still wins over generation', (tester) async {
    const character = BotCharacter(kind: 'cloud', colorHex: '#8b5cf6');
    final store = BotCharacterStore.shared;
    await store.save(null, 'rtb-social', character);
    try {
      await tester.pumpWidget(_host(_homeFace(const AgentProfile(name: 'rtb-social'))));
      expect(_avatar, findsOneWidget);
      expect(tester.widget<CharacterFace>(find.byType(CharacterFace)).character, character);
      expect(find.byKey(_generated), findsNothing);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await store.reset(null, 'rtb-social');
    }
  });

  testWidgets('Bots roster renders the shared avatar in its actionable tile', (tester) async {
    final search = ValueNotifier(false);
    BotRosterEntry? opened;
    const entry = BotRosterEntry(
      signal: BotFaceSignal.idle,
      agent: MissionAgent(
        profile: AgentProfile(name: 'atlas', botModeUiMeta: {'title': 'Atlas'}),
        status: MissionAgentStatus.idle,
        statusEvidence: '',
        usage: MissionUsage(),
      ),
    );
    try {
      await tester.pumpWidget(_host(DotsHomeView(
        bots: const [entry],
        rooms: const [],
        avatarCache: null,
        searchOpen: search,
        onOpenBot: (bot) => opened = bot,
        onBotActions: (_) {},
        onOpenRoom: (_) {},
      )));
      final tile = find.byKey(const ValueKey('mission-bot-row-atlas'));
      expect(find.descendant(of: tile, matching: _avatar), findsOneWidget);
      expect(find.descendant(of: tile, matching: find.byType(HermesBotFace)), findsOneWidget);
      expect(find.byKey(_generated), findsNothing);
      await tester.tap(find.descendant(of: tile, matching: find.text('Atlas')));
      expect(opened, same(entry));
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      search.dispose();
    }
  });

  testWidgets('the no-face fallback keeps its colour across display names', (tester) async {
    Future<Color> render(String id, String title) async {
      await tester.pumpWidget(_host(_noFace(id, title)));
      expect(_avatar, findsOneWidget);
      expect(find.text(title.characters.first), findsOneWidget);
      final box = tester.widget<DecoratedBox>(find.byKey(_generated));
      return (box.decoration as BoxDecoration).color!;
    }

    final atlas = await render('atlas', 'Atlas');
    expect(await render('atlas', 'Renamed'), atlas);
    expect(await render('nora', 'Renamed'), isNot(atlas));
    expect(await render('atlas', 'Atlas'), atlas);
  });

  testWidgets('generated glyph and outline contrast on light, dark and AMOLED', (tester) async {
    final dark = AppTheme.defaultThemeId;
    final amoled = AppTheme.fromPreset(LookFeel.preset(
      const LookFeelSettings(darkBackground: LookDarkBackground.amoled),
      Brightness.dark,
    ));
    final light = AppTheme.fromId(AppTheme.variantFor(dark, Brightness.light));
    expect(light.brightness, Brightness.light);
    expect(amoled.hermes.isAmoled, isTrue);
    for (final theme in [light, AppTheme.fromId(dark), amoled]) {
      await tester.pumpWidget(_host(Wrap(children: [
        for (var i = 0; i < 24; i++) _noFace('bot-$i', 'Bot $i'),
      ]), theme: theme));
      final generated = find.byKey(_generated);
      final fills = <Color>{};
      expect(generated, findsNWidgets(24));
      for (final element in generated.evaluate()) {
        final tile = element.widget as DecoratedBox;
        final decoration = tile.decoration as BoxDecoration;
        fills.add(decoration.color!);
        final glyph = tester.widget<Text>(find.descendant(
          of: find.byWidget(tile), matching: find.byType(Text),
        ));
        expect(_contrast(glyph.style!.color!, decoration.color!), greaterThanOrEqualTo(4.5));
        final outline = (decoration.border! as Border).top.color;
        final ink = Theme.of(element).hermes;
        for (final surface in [ink.background, ink.surface, ink.surfaceVariant]) {
          expect(_contrast(outline, surface), greaterThanOrEqualTo(3));
        }
      }
      expect(fills, unorderedEquals(HermesBotAvatarTokens.fills));
    }
  });

  testWidgets('generated room avatars do not repeat the name or read the initials', (tester) async {
    final semantics = tester.ensureSemantics();
    try {
      await tester.pumpWidget(_host(Row(children: [
        _noFace('atlas', 'Atlas'),
        const Text('Atlas'),
      ])));
      expect(_avatar, findsOneWidget);
      expect(find.bySemanticsLabel('Atlas'), findsOneWidget);
      expect(find.bySemanticsLabel('A'), findsNothing);
      expect(find.bySemanticsLabel('Avatar de Atlas'), findsNothing);
      await tester.pumpWidget(_host(_homeFace(
        const AgentProfile(name: 'atlas', botModeUiMeta: {'title': 'Atlas'}),
        announce: true,
      )));
      expect(find.bySemanticsLabel('Avatar de Atlas'), findsOneWidget);
      expect(find.bySemanticsLabel('A'), findsNothing);
    } finally {
      semantics.dispose();
    }
  });

  testWidgets('Bot Chat header and reply both keep the established robot', (tester) async {
    SharedPreferences.setMockInitialValues({'onboarding_done': true});
    final prefs = await SharedPreferences.getInstance();
    final manager = await ConnectionManager.create(prefs);
    final chats = ActiveChatService(attachDesktopRuntimeOnLoad: false);
    final ssh = SshManager(SecureStorage(), manager);
    final notifications = NotificationService(prefs);
    final connection = SavedConnection(id: 'avatar-chat', label: 'Avatar QA', host: 'example.test', port: 8642, apiKey: 'test-key');
    const profile = AgentProfile(name: 'atlas', botModeUiMeta: {'title': 'Atlas'});
    const session = Session(id: 'mob-bot-avatar', title: 'Bot Chat', model: 'hermes-agent', source: 'bot-mode', messageCount: 1, isActive: false, preview: '', startedAt: 1, profile: 'atlas');
    const secure = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(secure, (_) async => null);
    ProfileIdentities.instance.publish(connection.id, profile.name, null);
    addTearDown(() {
      messenger.setMockMethodCallHandler(secure, null);
      ProfileIdentities.instance.reset();
    });
    final chat = chats.attach(
      connection: connection,
      sessionId: session.id,
      sessionTitle: session.title,
      sessionProfile: profile.name,
      sessionSnapshot: session,
      api: testApiClient(
        baseUrl: 'http://example.test',
        httpClient: MockClient((_) async => http.Response('not found', 404)),
      ),
      disableForegroundKeepAlive: true,
    );
    chat.internalMessagesForTesting = [
      {'role': 'user', 'content': 'Question'},
      {'role': 'assistant', 'content': 'Atlas reply'},
    ];
    chat.messagesLoaded = true;
    try {
      await tester.pumpWidget(HermesApp(
        connManager: manager, appLock: AppLockService(prefs),
        approvalPolicy: ApprovalPolicyService(prefs), fontSize: FontSizeService(prefs),
        sshManager: ssh, sftpTransfers: SftpTransferService(ssh, notifications),
        sshSessions: SshSessionService(ssh), notifications: notifications, activeChats: chats,
      ));
      await tester.pump(const Duration(seconds: 5));
      await tester.pump(const Duration(seconds: 1));
      Navigator.of(tester.element(find.byType(Navigator).first)).push(
        MaterialPageRoute(builder: (_) => ChatScreen(
          connection: connection, session: session, missionBotProfile: profile,
        )),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.text('Atlas reply'), findsOneWidget);
      Finder avatarIn(String slot) => find.descendant(
        of: find.byKey(ValueKey(slot)), matching: _avatar,
      );
      HermesBlobatarFaceVisual robotIn(String slot) => _visual(
        tester,
        find.descendant(of: avatarIn(slot), matching: find.byType(HermesBotFace)),
      );
      expect(find.byKey(_generated), findsNothing);
      expect(avatarIn('bot-chat-header'), findsOneWidget);
      expect(avatarIn('answer-face-slot'), findsOneWidget);
      final header = robotIn('bot-chat-header');
      final reply = robotIn('answer-face-slot');
      expect(header.seed, 'atlas');
      expect(reply.seed, header.seed);
      expect(reply.headColor, header.headColor);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      chats.dispose();
    }
  });
}
