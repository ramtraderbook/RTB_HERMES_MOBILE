import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/bots/state/logical_teams.dart';
import 'package:hermes_android/core/bots/ui/teams/teams_screen.dart';
import 'package:hermes_android/core/models/kanban.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:hermes_android/l10n/app_localizations.dart';

void main() {
  testWidgets('filters a 30 member roster, tasks and opens member chat', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final store = LogicalTeams();
    await store.create(LogicalTeam(id: 'one', name: 'Team', members: List.generate(30, (i) => 'bot$i')));
    String? opened;
    await tester.pumpWidget(MaterialApp(localizationsDelegates: Strings.localizationsDelegates, supportedLocales: Strings.supportedLocales, home: TeamsScreen(
      teamsFactory: () => store,
      loadTasks: () async => [
        const KanbanTask(id: '1', title: 'Member task', body: '', status: 'ready', assignee: 'bot29'),
        const KanbanTask(id: '2', title: 'Other task', body: '', status: 'done', assignee: 'outsider'),
      ],
      onOpenChat: (name) => opened = name,
    )));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Team'));
    await tester.pumpAndSettle();
    expect(find.text('Member task'), findsOneWidget);
    expect(find.text('Other task'), findsNothing);
    expect(find.text('bot29'), findsNothing);
    await tester.enterText(find.byType(TextField), 'bot29');
    await tester.pumpAndSettle();
    expect(find.descendant(of: find.byType(ListTile), matching: find.text('bot29')), findsOneWidget);
    await tester.tap(find.byTooltip('Open chat'));
    expect(opened, 'bot29');
  });
}
