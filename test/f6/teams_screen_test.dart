import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/bots/state/logical_teams.dart';
import 'package:hermes_android/core/bots/ui/teams/teams_screen.dart';
import 'package:hermes_android/core/models/kanban.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:hermes_android/l10n/app_localizations.dart';

void main() {
  testWidgets('team list shows phone-only notice', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(MaterialApp(localizationsDelegates: Strings.localizationsDelegates, supportedLocales: Strings.supportedLocales, home: TeamsScreen(
      loadTasks: () async => [],
      onOpenChat: (_) => true,
    )));
    await tester.pumpAndSettle();
    final context = tester.element(find.byType(TeamsScreen));
    expect(find.text(Strings.of(context).rtbTeamsNotice), findsOneWidget);
  });

  testWidgets('coordinator chat is available from team detail', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final store = LogicalTeams();
    await store.create(LogicalTeam(id: 'one', name: 'Team', coordinator: 'General', members: []));
    String? opened;
    await tester.pumpWidget(MaterialApp(localizationsDelegates: Strings.localizationsDelegates, supportedLocales: Strings.supportedLocales, home: TeamsScreen(
      teamsFactory: () => store,
      loadTasks: () async => [],
      onOpenChat: (name) { opened = name; return true; },
    )));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Team'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Open chat'));
    expect(opened, 'General');
  });

  testWidgets('pull to refresh reloads team tasks', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final store = LogicalTeams();
    await store.create(LogicalTeam(id: 'one', name: 'Team', members: []));
    var loads = 0;
    await tester.pumpWidget(MaterialApp(localizationsDelegates: Strings.localizationsDelegates, supportedLocales: Strings.supportedLocales, home: TeamsScreen(
      teamsFactory: () => store,
      loadTasks: () async { loads++; return []; },
      onOpenChat: (_) => true,
    )));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Team'));
    await tester.pumpAndSettle();
    expect(loads, 1);
    await tester.drag(find.byType(CustomScrollView), const Offset(0, 400));
    await tester.pumpAndSettle();
    expect(loads, 2);
  });

  testWidgets('includes coordinator and members regardless of case', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final store = LogicalTeams();
    await store.create(LogicalTeam(id: 'one', name: 'Team', coordinator: 'General', members: ['Worker']));
    await tester.pumpWidget(MaterialApp(localizationsDelegates: Strings.localizationsDelegates, supportedLocales: Strings.supportedLocales, home: TeamsScreen(
      teamsFactory: () => store,
      loadTasks: () async => [
        const KanbanTask(id: '1', title: 'Coordinator task', body: '', status: 'ready', assignee: 'general', blockReason: 'waiting', latestSummary: 'progress', consecutiveFailures: 2),
        const KanbanTask(id: '2', title: 'Worker task', body: '', status: 'ready', assignee: 'worker'),
        const KanbanTask(id: '3', title: 'Outside task', body: '', status: 'ready', assignee: 'other'),
      ],
      onOpenChat: (_) => true,
    )));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Team'));
    await tester.pumpAndSettle();
    expect(find.text('Coordinator task'), findsOneWidget);
    expect(find.textContaining('waiting'), findsOneWidget);
    expect(find.textContaining('progress'), findsOneWidget);
    expect(find.textContaining('Failed attempts: 2'), findsOneWidget);
    expect(find.text('Worker task'), findsOneWidget);
    expect(find.text('Outside task'), findsNothing);
  });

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
      onOpenChat: (name) { opened = name; return true; },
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
    await tester.tap(find.descendant(of: find.widgetWithText(ListTile, 'bot29'), matching: find.byTooltip('Open chat')));
    expect(opened, 'bot29');
  });

  testWidgets('chat target missing from the roster shows an error', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final store = LogicalTeams();
    await store.create(LogicalTeam(id: 'one', name: 'Team', coordinator: 'ghost', members: []));
    await tester.pumpWidget(MaterialApp(localizationsDelegates: Strings.localizationsDelegates, supportedLocales: Strings.supportedLocales, locale: const Locale('en'), home: TeamsScreen(
      teamsFactory: () => store,
      loadTasks: () async => [],
      onOpenChat: (_) => false,
    )));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Team'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Open chat'));
    await tester.pump();
    expect(find.text('ghost is not in the bot roster'), findsOneWidget);
  });
}
