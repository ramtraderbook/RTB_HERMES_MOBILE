import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/models/desktop_control_center.dart';
import 'package:hermes_android/core/models/git_hub.dart';
import 'package:hermes_android/core/models/git_review.dart';
import 'package:hermes_android/core/screens/git_hub_screen.dart';
import 'package:hermes_android/core/services/git_review_controller.dart';
import 'package:hermes_android/core/theme/app_theme.dart';
import 'package:hermes_android/l10n/app_localizations.dart';

import 'support/fake_git_hub_gateway.dart';

void main() {
  const root = '/srv/repo';
  const worktree = '$root/.worktrees/topic';
  final strings = lookupStrings(const Locale('en'));

  for (final confirm in [true, false]) {
    testWidgets(
      confirm
          ? 'a clean worktree switch inherits confirmation and can be canceled'
          : 'a clean worktree switch still proceeds when confirmation is off',
      (tester) async {
        final cache = GitStatusCache.instance;
        cache.clear();
        addTearDown(cache.clear);
        final gateway = FakeGitHubGateway(
          status: const GitRepoStatus(branch: 'topic'),
          branches: const [ProjectGitBranch(name: 'feature')],
          worktrees: const [GitWorktree(path: worktree, branch: 'topic')],
        );
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.hermesRedDark,
            locale: const Locale('en'),
            localizationsDelegates: Strings.localizationsDelegates,
            supportedLocales: Strings.supportedLocales,
            home: GitHubScreen(
              gateway: gateway,
              connectionId: 'up150-worktree',
              repoPath: root,
              confirmCleanCheckout: confirm,
            ),
          ),
        );
        await tester.pumpAndSettle();

        Future<void> tap(String key) async {
          await tester.tap(find.byKey(ValueKey(key)));
          await tester.pumpAndSettle();
        }

        await tap('ght-menu');
        await tap('ght-menu-worktrees');
        await tap('ght-worktree-$worktree');
        expect(tester.widget<GitHubScreen>(find.byType(GitHubScreen)).repoPath,
            worktree);
        expect(find.byKey(const ValueKey('ght-clean')), findsOneWidget);
        await tap('ght-branch-button');
        await tap('ght-branch-feature');

        final dialog = find.byKey(const ValueKey('hermes-confirm-dialog'));
        if (confirm) {
          expect(dialog, findsOneWidget);
          expect(
            find.text(strings.ghtBranchSwitchConfirmTitle('feature')),
            findsOneWidget,
          );
          expect(
            find.text(strings.up150SwitchBranchBody(worktree)),
            findsOneWidget,
          );
          expect(gateway.calls, isNot(contains('switch:feature')));
          await tester.tap(
            find.descendant(of: dialog, matching: find.text(strings.commonCancel)),
          );
          await tester.pumpAndSettle();
          expect(dialog, findsNothing);
          expect(gateway.calls, isNot(contains('switch:feature')));
          expect(gateway.switched, isEmpty);
          expect(
            tester.widget<Text>(find.byKey(const ValueKey('git-branch'))).data,
            'topic',
          );
        } else {
          expect(dialog, findsNothing);
          expect(gateway.switched, ['feature']);
        }
      },
    );
  }
}
