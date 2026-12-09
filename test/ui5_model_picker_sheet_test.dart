import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/design/hicons.dart';
import 'package:hermes_android/core/models/model_provider.dart';
import 'package:hermes_android/core/widgets/session_model_sheet.dart';
import 'package:hermes_android/l10n/app_localizations.dart';

void main() {
  testWidgets('cross-provider search labels each provider group', (tester) async {
    const providers = [
      ModelProvider(slug: 'one', name: 'Provider One', isCurrent: true, authenticated: true, authType: '', oauthProviderId: '', keyEnv: '', warning: '', models: ['shared-one']),
      ModelProvider(slug: 'two', name: 'Provider Two', isCurrent: false, authenticated: true, authType: '', oauthProviderId: '', keyEnv: '', warning: '', models: ['shared-two']),
    ];
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: Strings.localizationsDelegates,
      supportedLocales: Strings.supportedLocales,
      home: Scaffold(body: SingleChildScrollView(child: SessionModelSheetBody(
        providers: providers, isSelected: (_, id) => id == 'shared-one',
        isSelectedProvider: (slug) => slug == 'one', cardInfo: (_, _) => const SessionModelCardInfo(),
        modelLabel: (id) => id, onPick: (_, _) {}, reasoning: null,
        reasoningSupported: true, onReasoning: (_) {}, fastMode: null,
        fastSupported: true, onFastMode: (_) {},
      ))),
    ));
    await tester.tap(find.byKey(const ValueKey('model-all-link')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('model-search-toggle')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('chat-model-search')), 'shared');
    await tester.pump();
    expect(find.byKey(const ValueKey('model-group-one')), findsOneWidget);
    expect(find.byKey(const ValueKey('model-group-two')), findsOneWidget);
  });

  testWidgets('large catalog shows search without opening the keyboard', (tester) async {
    const provider = ModelProvider(
      slug: 'provider', name: 'Provider', isCurrent: true,
      authenticated: true, authType: '', oauthProviderId: '', keyEnv: '', warning: '',
      models: ['a', 'b', 'c', 'd', 'e', 'f', 'g'],
    );
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: Strings.localizationsDelegates,
      supportedLocales: Strings.supportedLocales,
      home: Scaffold(body: SingleChildScrollView(child: SessionModelSheetBody(
        providers: const [provider], isSelected: (_, id) => id == 'a',
        isSelectedProvider: (_) => true, cardInfo: (_, _) => const SessionModelCardInfo(),
        modelLabel: (id) => id, onPick: (_, _) {}, reasoning: null,
        reasoningSupported: true, onReasoning: (_) {}, fastMode: null,
        fastSupported: true, onFastMode: (_) {},
      ))),
    ));
    await tester.tap(find.byKey(const ValueKey('model-all-link')));
    await tester.pumpAndSettle();
    final field = find.byKey(const ValueKey('chat-model-search'));
    expect(field, findsOneWidget);
    expect(tester.widget<TextField>(field).autofocus, isFalse);
    final toggle = find.byKey(const ValueKey('model-search-toggle'));
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(tester.testTextInput.isVisible, isTrue);
    expect(tester.widget<EditableText>(find.byType(EditableText)).focusNode.hasFocus, isTrue);
    expect(find.descendant(of: toggle, matching: find.byIcon(HIcons.close_rounded)), findsOneWidget);
    await tester.enterText(field, 'g');
    await tester.pump();
    expect(find.byKey(const ValueKey('model-card-provider-g')), findsOneWidget);
    expect(find.byKey(const ValueKey('model-card-provider-a')), findsNothing);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(field).controller!.text, isEmpty);
    expect(tester.testTextInput.isVisible, isFalse);
    expect(tester.widget<EditableText>(find.byType(EditableText)).focusNode.hasFocus, isFalse);
    await tester.tap(field);
    await tester.enterText(field, 'g');
    await tester.pump();
    expect(find.descendant(of: toggle, matching: find.byIcon(HIcons.close_rounded)), findsOneWidget);
  });
}
