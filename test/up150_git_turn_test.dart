import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/models/desktop_control_center.dart';
import 'package:hermes_android/core/models/git_review.dart';
import 'package:hermes_android/core/screens/git_hub_screen.dart';
import 'package:hermes_android/core/services/git_review_controller.dart';
import 'package:hermes_android/core/theme/app_theme.dart';
import 'package:hermes_android/core/widgets/workspace/chat_workspace.dart';
import 'package:hermes_android/core/widgets/workspace/chat_workspace_host.dart';
import 'package:hermes_android/l10n/app_localizations.dart';

import 'support/fake_git_hub_gateway.dart';

Future<FakeGitHubGateway> _pump(WidgetTester tester) async {
  GitStatusCache.instance.clear();
  tester.view.physicalSize = const Size(412, 892);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final gateway = FakeGitHubGateway(
    status: const GitRepoStatus(branch: 'main'),
    branches: const [ProjectGitBranch(name: 'feature')],
  );
  await tester.pumpWidget(MaterialApp(
    theme: AppTheme.hermesRedDark,
    locale: const Locale('en'),
    localizationsDelegates: Strings.localizationsDelegates,
    supportedLocales: Strings.supportedLocales,
    home: ChatWorkspacePaneScope(
      tab: ChatWorkspaceTab.git,
      child: GitHubScreen(gateway: gateway, connectionId: 'up150', repoPath: '/srv/repo', confirmCleanCheckout: true),
    ),
  ));
  await tester.pumpAndSettle();
  return gateway;
}

void main() {
  testWidgets('no Last turn scope or fabricated baseline on this backend', (tester) async {
    final gateway = await _pump(tester);
    expect(find.text('Last turn'), findsNothing);
    expect(gateway.calls.where((call) => call.startsWith('list')), ['list']);
    expect(gateway.calls.where((call) => call.startsWith('rev-parse')), isEmpty);
  });

  testWidgets('a chat Git checkout asks before switching even on a clean tree', (tester) async {
    final gateway = await _pump(tester);
    Future<void> choice() async {
      await tester.tap(find.byKey(const ValueKey('ght-branch-button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('ght-branch-feature')));
      await tester.pumpAndSettle();
    }
    await choice();
    expect(find.text('Switch to feature?'), findsOneWidget);
    expect(gateway.switched, isEmpty);
    await tester.tap(find.text('Cancel').last);
    await tester.pumpAndSettle();
    expect(gateway.switched, isEmpty);
    await choice();
    await tester.tap(find.text('Switch').last);
    await tester.pumpAndSettle();
    expect(gateway.switched, ['feature']);
  });
}
