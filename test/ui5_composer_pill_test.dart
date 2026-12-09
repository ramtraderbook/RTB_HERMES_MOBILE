import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/widgets/chat/console_composer.dart';
import 'package:hermes_android/core/widgets/hermes_premium_ui.dart';
import 'package:hermes_android/l10n/app_localizations.dart';

void main() {
  testWidgets('reduced motion prevents tactile scale and slide while pressed', (tester) async {
    await tester.pumpWidget(MaterialApp(home: MediaQuery(
      data: const MediaQueryData(disableAnimations: true),
      child: Scaffold(body: Center(child: HermesTactileAction(
        icon: Icons.send, semanticLabel: 'Send', onPressed: () {},
      ))),
    )));
    final gesture = await tester.startGesture(tester.getCenter(find.byType(HermesTactileAction)));
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.widget<AnimatedScale>(find.byType(AnimatedScale)).scale, 1);
    expect(tester.widget<AnimatedSlide>(find.byType(AnimatedSlide)).offset, Offset.zero);
    await gesture.up();
  });

  testWidgets('one surface contains field and actions at 320dp and 2x text', (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final controller = TextEditingController();
    final focus = FocusNode();
    addTearDown(controller.dispose);
    addTearDown(focus.dispose);
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: Strings.localizationsDelegates,
      supportedLocales: Strings.supportedLocales,
      home: MediaQuery(
        data: const MediaQueryData(size: Size(320, 800), textScaler: TextScaler.linear(2)),
        child: Scaffold(body: Align(alignment: Alignment.bottomCenter, child: ConsoleComposer(
          controller: controller, focusNode: focus, onSend: (_, _) {},
          onAttach: (_) {},
          dictation: ConsoleComposerDictation(onStart: () {}, onStop: () {}, onCancel: () {}, onSend: () {}),
          footer: const SizedBox(key: ValueKey('model-chip'), width: 70, height: 48),
          contextMeter: const SizedBox(key: ValueKey('context-meter'), height: 48),
        ))),
      ),
    ));
    final surface = find.byKey(const ValueKey('hermes-composer-visible-surface'));
    for (final key in ['composer-add', 'mic', 'send', 'model-chip', 'context-meter']) {
      expect(find.descendant(of: surface, matching: find.byKey(ValueKey(key))), findsOneWidget);
    }
    expect(find.descendant(of: surface, matching: find.byType(TextField)), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('system reduced motion makes primary action swap instantaneous', (tester) async {
    final controller = TextEditingController();
    final focus = FocusNode();
    addTearDown(controller.dispose);
    addTearDown(focus.dispose);
    Widget host(bool stop) => MaterialApp(
      localizationsDelegates: Strings.localizationsDelegates,
      supportedLocales: Strings.supportedLocales,
      home: MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: Scaffold(body: ConsoleComposer(
          controller: controller,
          focusNode: focus,
          onSend: (_, _) {},
          showStop: stop,
          onStop: () {},
        )),
      ),
    );
    await tester.pumpWidget(host(false));
    await tester.pumpWidget(host(true));
    final switcher = tester.widget<AnimatedSwitcher>(
      find.byKey(const ValueKey('composer-primary-action-switcher')),
    );
    expect(switcher.duration, Duration.zero);
    await tester.pump();
    expect(find.byKey(const ValueKey('stop')), findsOneWidget);
    expect(find.byKey(const ValueKey('send')), findsNothing);
  });
}
