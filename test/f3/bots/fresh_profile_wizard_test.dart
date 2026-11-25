import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/bots/data/fresh_profile.dart';
import 'package:hermes_android/core/bots/ui/profile/fresh_profile_wizard.dart';
import 'package:hermes_android/core/theme/app_theme.dart';
import 'package:hermes_android/l10n/app_localizations.dart';

Future<void> _pump(WidgetTester tester, Widget child) {
  tester.view.physicalSize = const Size(800, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  return tester.pumpWidget(
    MaterialApp(
      locale: const Locale('en'),
      localizationsDelegates: Strings.localizationsDelegates,
      supportedLocales: Strings.supportedLocales,
      theme: AppTheme.hermesRedDark,
      home: child,
    ),
  );
}

void main() {
  testWidgets('simple mode creates without the credential share control', (
    tester,
  ) async {
    final submitted = <FreshProfileRequest>[];
    await _pump(
      tester,
      FreshProfileWizard(
        onSubmit: (request) async {
          submitted.add(request);
          return const FreshProfileCreated(
            name: 'nova',
            modelSet: false,
            modelError: null,
            warnings: ['check the model'],
            canonicalSessionId: 'chat-nova',
          );
        },
      ),
    );
    expect(find.byKey(const ValueKey('f3-share')), findsNothing);
    await tester.enterText(find.byKey(const ValueKey('f3-name')), 'nova');
    await tester.enterText(find.byKey(const ValueKey('f3-title')), 'Nova');
    await tester.enterText(
      find.byKey(const ValueKey('f3-description')),
      'Notes',
    );
    await tester.enterText(
      find.byKey(const ValueKey('f3-personality')),
      'Calm',
    );
    await tester.tap(find.byKey(const ValueKey('f3-create-submit')));
    await tester.pumpAndSettle();
    expect(submitted.single.shareCredentials, isFalse);
    expect(submitted.single.body().containsKey('clone_from'), isFalse);
    expect(find.text('Created nova'), findsOneWidget);
    expect(find.textContaining('chat-nova'), findsOneWidget);
    expect(find.textContaining('check the model'), findsOneWidget);
  });

  testWidgets('advanced mode shows the credential warning before opt-in', (
    tester,
  ) async {
    FreshProfileRequest? submitted;
    await _pump(
      tester,
      FreshProfileWizard(
        knownModels: const {'gpt'},
        onSubmit: (request) async {
          submitted = request;
          return const FreshProfileCreated(
            name: 'nova',
            modelSet: true,
            modelError: null,
            warnings: [],
            canonicalSessionId: null,
          );
        },
      ),
    );
    await tester.tap(find.text('Advanced'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('f3-share')));
    expect(
      find.textContaining('Secrets are never sent in chat'),
      findsOneWidget,
    );
    await tester.enterText(find.byKey(const ValueKey('f3-name')), 'nova');
    await tester.enterText(find.byKey(const ValueKey('f3-model')), 'gpt');
    await tester.enterText(
      find.byKey(const ValueKey('f3-provider')),
      'openai',
    );
    await tester.tap(find.byKey(const ValueKey('f3-share')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('f3-create-submit')));
    await tester.pumpAndSettle();
    expect(submitted!.shareCredentials, isTrue);
    expect(submitted!.shareAcknowledged, isTrue);
    expect(submitted!.body()['mirror_credentials'], isTrue);
    expect(find.textContaining('has not published a canonical chat'), findsOneWidget);
  });

  testWidgets('rejects secrets and a second Hermes General before submit', (
    tester,
  ) async {
    var submits = 0;
    await _pump(
      tester,
      FreshProfileWizard(
        onSubmit: (request) async {
          submits += 1;
          throw StateError('should not submit');
        },
      ),
    );
    await tester.enterText(find.byKey(const ValueKey('f3-name')), 'default');
    await tester.tap(find.byKey(const ValueKey('f3-create-submit')));
    await tester.pumpAndSettle();
    expect(find.textContaining('second'), findsOneWidget);
    expect(submits, 0);

    await tester.enterText(find.byKey(const ValueKey('f3-name')), 'nova');
    await tester.enterText(
      find.byKey(const ValueKey('f3-description')),
      'sk-abcdefghijklmnop',
    );
    await tester.tap(find.byKey(const ValueKey('f3-create-submit')));
    await tester.pumpAndSettle();
    expect(find.text('Credentials do not belong in this form.'), findsOneWidget);
    expect(submits, 0);
  });
}
