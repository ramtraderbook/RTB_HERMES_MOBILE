import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/bots/ui/profile/profile_hub_screen.dart';
import 'package:hermes_android/core/capabilities/capabilities_screen.dart';

import '../../support/nav_harness.dart';
import '../../support/profile_model_fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('the hub wizard rejects a model that model.options did not list', (
    tester,
  ) async {
    navView(tester);
    final connection = navConnection();
    final manager = await navManager();
    final gateway = FakeModelGateway();
    await tester.pumpWidget(
      navApp(
        ProfileHubScreen(
          connection: connection,
          connManager: manager,
          profile: navSecondary,
          rosterRegistry: navRoster(connection),
          modelGateway: gateway,
          profileGateway: gateway,
          capabilitiesCache: CapabilitiesSnapshotCache(),
          editorBuilder: (_, profile) => const SizedBox.shrink(),
        ),
        locale: const Locale('en'),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    final create = find.byKey(const ValueKey('f3-create-bot'));
    await tester.scrollUntilVisible(
      create,
      300,
      scrollable: find
          .descendant(
            of: find.byKey(const ValueKey('profile-hub-list')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.tap(create);
    await tester.pumpAndSettle();
    expect(gateway.catalogReads, isNotEmpty);

    await tester.tap(find.text('Advanced'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('f3-name')), 'nova');
    await tester.enterText(find.byKey(const ValueKey('f3-model')), 'missing-model');
    await tester.enterText(find.byKey(const ValueKey('f3-provider')), 'openai');
    await tester.tap(find.byKey(const ValueKey('f3-create-submit')));
    await tester.pumpAndSettle();

    expect(
      find.text('That model is not available for this profile.'),
      findsOneWidget,
    );
    expect(gateway.configures, isEmpty);
  });
}
