import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/bots/state/bot_phone_archive.dart';
import 'home_search_favorites_test.dart' as fixtures;

void main() {
  testWidgets('search filter narrows the roster', (tester) async {
    final search = ValueNotifier(true);
    addTearDown(search.dispose);
    await tester.pumpWidget(fixtures.home([
      fixtures.bot('atlas', description: 'navigation'),
      fixtures.bot('beacon', description: 'research'),
    ], search));
    await tester.enterText(find.byKey(const ValueKey('mission-bot-search')), 'research');
    await tester.pump();
    expect(find.byKey(const ValueKey('dots-tile-atlas')), findsNothing);
    expect(find.byKey(const ValueKey('dots-tile-beacon')), findsOneWidget);
  });

  testWidgets('phone archive hides a bot and restore returns it', (tester) async {
    final archive = BotPhoneArchive.instance;
    archive.debugReset();
    addTearDown(archive.debugReset);
    final search = ValueNotifier(false);
    addTearDown(search.dispose);
    await tester.pumpWidget(fixtures.home([fixtures.bot('atlas')], search));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('dots-tile-atlas')), findsOneWidget);
    await archive.archive('atlas');
    await tester.pump();
    expect(find.byKey(const ValueKey('dots-tile-atlas')), findsNothing);
    await archive.restore('atlas');
    await tester.pump();
    expect(find.byKey(const ValueKey('dots-tile-atlas')), findsOneWidget);
  });
}
