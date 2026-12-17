import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/models/agent_profile.dart';
import 'package:hermes_android/core/models/desktop_control_center.dart';
import 'package:hermes_android/core/screens/projects_center_screen.dart';
import 'package:hermes_android/core/services/bot_roster_store.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/desktop_control_gateway.dart';
import 'package:hermes_android/core/theme/app_theme.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/pj1215_fake_projects_gateway.dart';

const _root = '/home/demo/code/hermes-console';
Finder _key(String value) => find.byKey(ValueKey(value));

Future<List<ProjectChatRequest>> _pump(
  WidgetTester tester,
  Pj1215FakeProjectsGateway gateway, {
  bool severalBots = false,
}) async {
  SharedPreferences.setMockInitialValues({});
  final manager = await ConnectionManager.create(await SharedPreferences.getInstance());
  final connection = SavedConnection(
    id: 'up150-project-threads', label: 'Hermes QA', host: '127.0.0.1', port: 8642, apiKey: 'fixture',
  );
  final roster = BotRosterRegistry.shared;
  roster.publish(connection.id, connection.label, [
    AgentProfile.fromJson({'name': 'default'}),
    if (severalBots) AgentProfile.fromJson({'name': 'bob'}),
  ]);
  addTearDown(() => roster.forget(connection.id));
  tester.view.physicalSize = const Size(412, 915);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final launched = <ProjectChatRequest>[];
  await tester.pumpWidget(MaterialApp(
    locale: const Locale('en'),
    localizationsDelegates: Strings.localizationsDelegates,
    supportedLocales: Strings.supportedLocales,
    theme: AppTheme.fromId('dark'),
    home: ProjectsCenterScreen(
      connection: connection,
      connectionManager: manager,
      gateway: gateway,
      chatLauncher: (_, request) => launched.add(request),
    ),
  ));
  await tester.pumpAndSettle();
  return launched;
}

Future<void> _tap(WidgetTester tester, String key) async {
  final item = _key(key);
  await tester.ensureVisible(item);
  await tester.pumpAndSettle();
  await tester.tap(item);
  await tester.pumpAndSettle();
}

Future<void> _menu(WidgetTester tester, String item) async {
  await tester.longPress(_key('pj1215-card-p_console'));
  await tester.pumpAndSettle();
  await _tap(tester, item);
}

Future<void> _createWorktree(WidgetTester tester) async {
  await _menu(tester, 'pj1215-menu-new-worktree');
  await tester.enterText(_key('pj1215-worktree-name'), 'fix-login');
  await tester.pumpAndSettle();
  await _tap(tester, 'pj1215-worktree-create');
}

class _ScopedGateway extends Pj1215FakeProjectsGateway
    implements HermesProjectProfileScope {
  @override
  HermesPinnedProjects pinProjectProfile(String profile) => _Pinned(profile);
}

class _Pinned implements HermesPinnedProjects {
  @override
  final String profile;
  _Pinned(this.profile);

  ProjectNode get _project => ProjectNode.tryParse({
    'id': 'p_$profile',
    'path': _root,
    'label': 'Shared folder',
    'sessionCount': 1,
    'previewSessions': [
      {'id': 'same-id', 'title': 'Conversation $profile'},
    ],
    'repos': [
      {
        'id': _root,
        'path': _root,
        'sessionCount': 1,
        'groups': [
          {
            'id': 'main',
            'path': _root,
            'isMain': true,
            'sessions': [
              {'id': 'same-id', 'title': 'Conversation $profile'},
            ],
          },
        ],
      },
    ],
  })!;

  @override
  Future<ProjectTreeSnapshot> projectTree() async =>
      ProjectTreeSnapshot(projects: [_project]);

  @override
  Future<ProjectNode?> projectSessions(String projectId) async =>
      projectId == _project.id ? _project : null;

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

void main() {
  testWidgets('all bots combines a shared folder and keeps each chat owner', (tester) async {
    final launched = await _pump(tester, _ScopedGateway(), severalBots: true);
    final semantics = tester.ensureSemantics();
    try {
      expect(tester.getSemantics(_key('up150-all-project-bots')).label, contains('All profiles'));
    } finally {
      semantics.dispose();
    }
    await _tap(tester, 'up150-all-project-bots');
    expect(find.text('Shared folder'), findsOneWidget);
    await tester.tap(find.text('Shared folder'));
    await tester.pumpAndSettle();
    expect(find.text('Conversation default'), findsOneWidget);
    expect(find.text('Conversation bob'), findsOneWidget);
    expect(find.text('bob'), findsOneWidget);
    await tester.tap(find.text('Conversation bob'));
    await tester.pumpAndSettle();
    expect(launched.single.existing?.id, 'same-id');
    expect(launched.single.profile, 'bob');
  });

  testWidgets('a newly created worktree waits for the selected bot', (tester) async {
    final launched = await _pump(tester, Pj1215FakeProjectsGateway.sample(), severalBots: true);
    await _createWorktree(tester);
    expect(_key('proj-new-thread-sheet'), findsOneWidget);
    expect(launched, isEmpty);
    await _tap(tester, 'proj-new-thread-bot-bob');
    expect(launched.single.workspace, endsWith('/fix-login'));
    expect(launched.single.profile, 'bob');
  });

  testWidgets('a single bot starts the worktree chat without a sheet', (tester) async {
    final launched = await _pump(tester, Pj1215FakeProjectsGateway.sample());
    await _createWorktree(tester);
    expect(_key('proj-new-thread-sheet'), findsNothing);
    expect(launched.single.workspace, endsWith('/fix-login'));
    expect(launched.single.profile, 'default');
  });

  testWidgets('a project thread opens with the selected bot and folder', (tester) async {
    final launched = await _pump(tester, Pj1215FakeProjectsGateway.sample(), severalBots: true);
    await _tap(tester, 'pj1215-card-p_console');
    await _tap(tester, 'pj1215-detail-new-chat');
    expect(launched, isEmpty);
    await _tap(tester, 'proj-new-thread-bot-bob');
    expect(launched.single.workspace, _root);
    expect(launched.single.profile, 'bob');
  });

  testWidgets('switching a checkout requires confirmation; cancel does nothing', (tester) async {
    final gateway = Pj1215FakeProjectsGateway.sample()
      ..branches = const [ProjectGitBranch(name: 'main', isDefault: true)];
    final launched = await _pump(tester, gateway);
    await _menu(tester, 'pj1215-menu-open-branch');
    await _tap(tester, 'pj1215-branch-main');
    expect(find.text('Switch to main?'), findsOneWidget);
    expect(gateway.writes.where((write) => write.$1.contains('switch')), isEmpty);
    expect(launched, isEmpty);
    await tester.tap(find.text('Cancel').last);
    await tester.pumpAndSettle();
    expect(gateway.writes.where((write) => write.$1.contains('switch')), isEmpty);
    expect(launched, isEmpty);
    await _tap(tester, 'pj1215-branch-main');
    await tester.tap(find.text('Switch branch').last);
    await tester.pumpAndSettle();
    expect(gateway.writes.where((write) => write.$1.contains('switch')), hasLength(1));
    expect(launched.single.workspace, _root);
  });
}
