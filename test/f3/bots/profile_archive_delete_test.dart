import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/bots/data/profile_lifecycle.dart';
import 'package:hermes_android/core/bots/state/bot_phone_archive.dart';
import 'package:hermes_android/core/bots/ui/profile/f3_profile_actions.dart';
import 'package:hermes_android/core/bots/ui/profile/profile_delete_flow.dart';
import 'package:hermes_android/core/bots/ui/roster/dots_home_model.dart';
import 'package:hermes_android/core/bots/ui/roster/dots_home_view.dart';
import 'package:hermes_android/core/bots/ui/roster/living_bot_face.dart';
import 'package:hermes_android/core/bots/ui/roster/roster_model.dart';
import 'package:hermes_android/core/models/agent_profile.dart';
import 'package:hermes_android/core/models/mission_control.dart';
import 'package:hermes_android/core/theme/app_theme.dart';
import 'package:hermes_android/l10n/app_localizations.dart';

Future<void> _pump(WidgetTester tester, Widget child) {
  tester.view.physicalSize = const Size(360, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  return tester.pumpWidget(
    MaterialApp(
      locale: const Locale('en'),
      localizationsDelegates: Strings.localizationsDelegates,
      supportedLocales: Strings.supportedLocales,
      theme: AppTheme.hermesRedDark,
      home: Scaffold(body: child),
    ),
  );
}

BotRosterEntry _bot(String name, {bool isDefault = false}) => BotRosterEntry(
  agent: MissionAgent(
    profile: AgentProfile(name: name, isDefault: isDefault),
    status: MissionAgentStatus.idle,
    statusEvidence: '',
    usage: const MissionUsage(),
  ),
  signal: BotFaceSignal.idle,
);

void main() {
  setUp(BotPhoneArchive.instance.debugReset);

  test('archive is phone-only and the gateway receives no method', () async {
    final archive = BotPhoneArchive.instance;
    expect(archive.phoneOnly, isTrue);
    final methods = <String>[];
    await archiveOnThisPhone(
      archive: archive,
      name: 'nova',
      gateway: (method, params) async {
        methods.add(method);
        return const {};
      },
    );
    expect(methods, isEmpty);
    expect(archive.names, {'nova'});
    await archive.archive('default');
    expect(archive.names, {'nova'});
    await archive.restore('nova');
    expect(archive.names, isEmpty);
  });

  testWidgets('archive hides the bot on this phone and says so', (tester) async {
    await BotPhoneArchive.instance.archive('nova');
    await _pump(
      tester,
      DotsHomeView(
        bots: [_bot('default', isDefault: true), _bot('nova'), _bot('atlas')],
        rooms: const [],
        avatarCache: null,
        searchOpen: ValueNotifier(false),
        onOpenBot: (_) {},
        onBotActions: (_) {},
        onOpenRoom: (_) {},
      ),
    );
    await tester.pump();
    expect(find.byKey(const ValueKey('dots-tile-nova')), findsNothing);
    expect(find.byKey(const ValueKey('dots-tile-atlas')), findsOneWidget);
    expect(find.textContaining('Only on this phone'), findsNothing);
    expect(find.textContaining('archived on this phone'), findsOneWidget);

    final layout = DotsHomeLayout.build(
      bots: [_bot('default', isDefault: true), _bot('nova')],
      rooms: const [],
      phoneArchived: const {'nova'},
    );
    expect(layout.team.map((bot) => bot.profile.name), isEmpty);
    expect(layout.main!.profile.name, 'default');
    expect(layout.phoneArchivedCount, 1);
  });

  testWidgets('the actions label archive as this phone only', (tester) async {
    var serverWrites = 0;
    await _pump(
      tester,
      F3ProfileActions(
        profileName: 'nova',
        principal: false,
        readOnly: false,
        archived: false,
        onArchive: () async => serverWrites += 1,
      ),
    );
    expect(
      find.text('Only on this phone. Nothing is deleted on Hermes.'),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('f3-archive')));
    await tester.pumpAndSettle();
    expect(BotPhoneArchive.instance.contains('nova'), isTrue);
    expect(serverWrites, 1);
    expect(find.byKey(const ValueKey('f3-restore')), findsOneWidget);
  });

  test('failed export blocks delete', () async {
    var deleted = 0;
    final blocked = await runProfileDelete(
      name: 'nova',
      typed: 'nova',
      confirmed: true,
      isPrincipal: false,
      export: () async => throw StateError('export failed'),
      delete: () async => deleted += 1,
    );
    expect(blocked.status, ProfileDeleteStatus.exportFailed);
    expect(deleted, 0);

    final principal = await runProfileDelete(
      name: 'default',
      typed: 'default',
      confirmed: true,
      isPrincipal: true,
      export: () async {},
      delete: () async => deleted += 1,
    );
    expect(principal.status, ProfileDeleteStatus.blocked);
    expect(deleted, 0);
  });

  testWidgets('delete asks for the typed name, exports, then deletes', (
    tester,
  ) async {
    final order = <String>[];
    await _pump(
      tester,
      ProfileDeleteDialog(
        name: 'nova',
        isPrincipal: false,
        export: () async => order.add('export'),
        delete: () async => order.add('delete'),
      ),
    );
    expect(find.textContaining('failed export deletes nothing'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('f3-delete-typed')), 'nope');
    await tester.tap(find.byKey(const ValueKey('f3-delete-confirm')));
    await tester.pumpAndSettle();
    expect(order, isEmpty);

    await tester.enterText(find.byKey(const ValueKey('f3-delete-typed')), 'nova');
    await tester.tap(find.byKey(const ValueKey('f3-delete-confirm')));
    await tester.pumpAndSettle();
    expect(order, ['export', 'delete']);
  });
}
