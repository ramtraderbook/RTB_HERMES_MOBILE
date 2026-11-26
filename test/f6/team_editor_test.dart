import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/bots/state/logical_teams.dart';
import 'package:hermes_android/core/bots/ui/teams/teams_screen.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

Widget _app(LogicalTeams store, List<String> roster) => MaterialApp(
      localizationsDelegates: Strings.localizationsDelegates,
      supportedLocales: Strings.supportedLocales,
      locale: const Locale('en'),
      home: TeamsScreen(
        teamsFactory: () => store,
        loadTasks: () async => [],
        onOpenChat: (_) => true,
        rosterNames: roster,
      ),
    );

void main() {
  final roster = List.generate(30, (i) => 'bot$i');

  testWidgets('empty state, then a 30-member team created through the editor', (tester) async {
    tester.view.physicalSize = const Size(1080, 4000);
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final store = LogicalTeams();
    await tester.pumpWidget(_app(store, roster));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('teams-empty')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('teams-new')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('team-editor-name')), 'Research');
    await tester.tap(find.byKey(const ValueKey('team-editor-select-all')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('team-editor-save')));
    await tester.pumpAndSettle();

    expect(find.text('Research'), findsOneWidget);
    expect(store.teams.single.members, roster);
    expect(store.teams.single.coordinator, 'default');
    expect(find.byKey(const ValueKey('teams-empty')), findsNothing);
  });

  testWidgets('edit renames a team and delete asks for confirmation', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final store = LogicalTeams();
    await store.create(LogicalTeam(id: 't1', name: 'Alpha', members: ['bot1']));
    await tester.pumpWidget(_app(store, roster));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('team-edit-t1')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('team-editor-name')), 'Beta');
    await tester.tap(find.byKey(const ValueKey('team-editor-save')));
    await tester.pumpAndSettle();
    expect(find.text('Beta'), findsOneWidget);
    expect(store.teams.single.members, ['bot1']);

    await tester.tap(find.byKey(const ValueKey('team-delete-t1')));
    await tester.pumpAndSettle();
    expect(store.teams, hasLength(1));
    await tester.tap(find.byKey(const ValueKey('team-delete-confirm')));
    await tester.pumpAndSettle();
    expect(store.teams, isEmpty);
    expect(find.byKey(const ValueKey('teams-empty')), findsOneWidget);
  });

  testWidgets('stale edit and delete show errors instead of throwing', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final store = LogicalTeams();
    await store.create(LogicalTeam(id: 't1', name: 'Alpha', members: []));
    await tester.pumpWidget(_app(store, roster));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('team-edit-t1')));
    await tester.pumpAndSettle();
    await store.delete('t1');
    await tester.tap(find.byKey(const ValueKey('team-editor-save')));
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsOneWidget);
    expect(store.teams, isEmpty);

    await store.create(LogicalTeam(id: 't2', name: 'Beta', members: []));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('team-delete-t2')));
    await tester.pumpAndSettle();
    await store.delete('t2');
    await tester.tap(find.byKey(const ValueKey('team-delete-confirm')));
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsOneWidget);
    expect(store.teams, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a team without a name is not saved', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final store = LogicalTeams();
    await tester.pumpWidget(_app(store, roster));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('teams-new')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('team-editor-save')));
    await tester.pumpAndSettle();
    expect(store.teams, isEmpty);
    expect(find.byKey(const ValueKey('team-editor-error')), findsOneWidget);
  });

  testWidgets('a blank coordinator is reported on the coordinator field, not the name', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final store = LogicalTeams();
    await tester.pumpWidget(_app(store, roster));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('teams-new')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('team-editor-name')), 'Ops');
    await tester.enterText(find.byKey(const ValueKey('team-editor-coordinator')), '');
    await tester.tap(find.byKey(const ValueKey('team-editor-save')));
    await tester.pumpAndSettle();
    expect(store.teams, isEmpty);
    expect(find.text('Enter the coordinator profile'), findsOneWidget);
    expect(find.text('Enter a name'), findsNothing);
  });
}
