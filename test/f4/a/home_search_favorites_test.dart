import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/bots/ui/roster/dots_home_view.dart';
import 'package:hermes_android/core/bots/ui/roster/living_bot_face.dart';
import 'package:hermes_android/core/bots/ui/roster/roster_model.dart';
import 'package:hermes_android/core/models/agent_profile.dart';
import 'package:hermes_android/core/models/mission_control.dart';
import 'package:hermes_android/core/theme/app_theme.dart';
import 'package:hermes_android/l10n/app_localizations.dart';

BotRosterEntry bot(String name, {String description = '', bool pinned = false}) =>
    BotRosterEntry(
      agent: MissionAgent(
        profile: AgentProfile(name: name, description: description, isDefault: name == 'default', botModeUiMeta: {'pinned': pinned}),
        status: MissionAgentStatus.idle,
        statusEvidence: '',
        usage: const MissionUsage(),
      ),
      signal: BotFaceSignal.idle,
      preview: '',
    );

Widget home(List<BotRosterEntry> bots, ValueNotifier<bool> search) => MaterialApp(
  locale: const Locale('en'),
  localizationsDelegates: Strings.localizationsDelegates,
  supportedLocales: Strings.supportedLocales,
  theme: AppTheme.hermesRedDark,
  home: Scaffold(body: DotsHomeView(
    bots: bots, rooms: const [], avatarCache: null, searchOpen: search,
    onOpenBot: (_) {}, onBotActions: (_) {}, onOpenRoom: (_) {},
  )),
);

void main() {
  testWidgets('a search filters by name and description', (tester) async {
    final search = ValueNotifier(true);
    addTearDown(search.dispose);
    await tester.pumpWidget(home([bot('atlas', description: 'navigation'), bot('beacon', description: 'research')], search));
    await tester.enterText(find.byKey(const ValueKey('mission-bot-search')), 'atlas');
    await tester.pump();
    expect(find.byKey(const ValueKey('dots-tile-atlas')), findsOneWidget);
    expect(find.byKey(const ValueKey('dots-tile-beacon')), findsNothing);
    await tester.enterText(find.byKey(const ValueKey('mission-bot-search')), 'research');
    await tester.pump();
    expect(find.byKey(const ValueKey('dots-tile-beacon')), findsOneWidget);
    expect(find.byKey(const ValueKey('dots-tile-atlas')), findsNothing);
  });

  testWidgets('b favorite appears in a favorites section', (tester) async {
    final search = ValueNotifier(false);
    addTearDown(search.dispose);
    await tester.pumpWidget(home([bot('atlas', pinned: true), bot('beacon')], search));
    expect(find.byKey(const ValueKey('dots-pinned-header')), findsOneWidget);
    expect(find.byKey(const ValueKey('dots-pinned-atlas')), findsOneWidget);
    expect(find.byKey(const ValueKey('dots-tile-atlas')), findsNothing);
  });

  testWidgets('c Hermes General can be pinned', (tester) async {
    final search = ValueNotifier(false);
    addTearDown(search.dispose);
    await tester.pumpWidget(home([bot('default', pinned: true)], search));
    expect(find.byKey(const ValueKey('dots-pinned-header')), findsOneWidget);
    expect(find.byKey(const ValueKey('dots-pinned-default')), findsOneWidget);
    expect(find.byKey(const ValueKey('dots-tile-default')), findsNothing);
  });
}
