import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/widgets/chat/chat_motion.dart';
import 'package:hermes_android/core/widgets/chat/console_composer.dart';
import 'package:hermes_android/core/widgets/frosted_backdrop.dart';

import 'support/a11y_main_screen_harness.dart';

Finder _key(String name) => find.byKey(ValueKey(name));
Finder _text(String text) => find.textContaining(text, findRichText: true);

Iterable<double> _entrancesFor(WidgetTester tester, Finder child) => tester
    .widgetList<FadeTransition>(
      find.ancestor(of: child, matching: find.byType(FadeTransition)),
    )
    .where((fade) => fade.child is AnimatedBuilder)
    .map((fade) => fade.opacity.value);

void main() {
  setUp(installA11yPlatformMocks);
  tearDown(clearA11yPlatformMocks);

  testWidgets('only a newly arriving turn enters, not history or rebuilds', (
    tester,
  ) async {
    final gateway = A11yDesktopGateway();
    addTearDown(gateway.close);
    await pumpA11yChat(tester, textScale: 1, desktopGateway: gateway);
    try {
      final history = _text('The release is ready.');
      expect(history, findsOneWidget);
      expect(_entrancesFor(tester, history), everyElement(1.0));
      await tester.enterText(find.byType(TextField).last, 'A fresh question');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(_key('send'));
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 32));
      final prompt = _text('A fresh question');
      expect(prompt, findsOneWidget);
      expect(_entrancesFor(tester, prompt), contains(inExclusiveRange(0, 1)));
      final thinking = _key('chat-thinking-shimmer');
      expect(thinking, findsOneWidget);
      await tester.pump(const Duration(milliseconds: 200));
      expect(_entrancesFor(tester, prompt), everyElement(1.0));
      gateway.emit('message.delta', {'text': 'A distinct live reply'});
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump();
      final reply = _text('A distinct live reply');
      await tester.pump(const Duration(milliseconds: 32));
      expect(_key('chat-streaming-tail-shimmer'), findsOneWidget);
      expect(reply, findsOneWidget);
      expect(_entrancesFor(tester, reply), contains(inExclusiveRange(0, 1)));
      await tester.pump(const Duration(milliseconds: 200));
      expect(_entrancesFor(tester, reply), everyElement(1.0));
      gateway.emit('message.complete', {'text': 'A distinct live reply'});
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(_key('chat-streaming-tail-shimmer'), findsNothing);
      expect(_entrancesFor(tester, _text('A distinct live reply')), everyElement(1.0));
      await tester.drag(find.byType(Scrollable).first, const Offset(0, 130));
      await tester.pump();
      expect(_entrancesFor(tester, _text('A distinct live reply')), everyElement(1.0));
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    }
  });

  testWidgets('composer morphs only on a state change and keeps one action', (
    tester,
  ) async {
    final controller = TextEditingController();
    final focus = FocusNode();
    addTearDown(controller.dispose);
    addTearDown(focus.dispose);
    var sends = 0;
    var stops = 0;
    Widget host({bool stop = false, bool reduced = false}) => a11yHost(
      MediaQuery(
        data: MediaQueryData(disableAnimations: reduced),
        child: Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: ConsoleComposer(
              controller: controller,
              focusNode: focus,
              showStop: stop,
              onSend: (_, _) => sends++,
              onStop: () => stops++,
            ),
          ),
        ),
      ),
      textScale: 1,
    );
    ShapeBorder shape(String state) => tester.widget<InkWell>(find.descendant(
      of: _key(state), matching: find.byType(InkWell),
    )).customBorder!;

    try {
      await tester.pumpWidget(host());
      await tester.pumpAndSettle();
      expect(tester.binding.transientCallbackCount, 0);
      final sendShape = shape('send');
      await tester.tap(_key('send'));
      expect(sends, 1);
      await tester.pumpAndSettle();
      await tester.pumpWidget(host(stop: true));
      await tester.pump(const Duration(milliseconds: 45));
      expect(_key('stop').hitTestable(), findsOneWidget);
      expect(_key('send').hitTestable(), findsNothing);
      final intermediate = shape('stop');
      expect(intermediate, isNot(sendShape));
      await tester.pumpAndSettle();
      expect(shape('stop'), isNot(intermediate));
      expect(tester.binding.transientCallbackCount, 0);
      await tester.tap(_key('stop'));
      expect(stops, 1);
      await tester.pumpAndSettle();

      await tester.pumpWidget(host(reduced: true));
      expect(_key('stop'), findsNothing);
      expect(shape('send'), sendShape);
      final morph = find.descendant(
        of: _key('composer-primary-action-switcher'),
        matching: find.byType(TweenAnimationBuilder<double>),
      );
      expect(morph, findsNothing);
      // Existing composer chrome may finish a layout animation; the action
      // itself must already have its final shape and no morph controller.
      await tester.pumpAndSettle();
      expect(tester.binding.transientCallbackCount, 0);
      FrostedBackdropPolicy.reducedPerformance.value = true;
      await tester.pumpWidget(host(stop: true));
      expect(_key('send'), findsNothing);
      expect(morph, findsNothing);
      await tester.pumpAndSettle();
      expect(tester.binding.transientCallbackCount, 0);
    } finally {
      FrostedBackdropPolicy.reducedPerformance.value = false;
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('the shimmer rests offscreen, in background and on battery saver', (
    tester,
  ) async {
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    const label = 'Visible shimmer sample';
    final effect = _key('visibility-sweep');
    try {
      await tester.pumpWidget(a11yHost(Scaffold(
        body: SizedBox(
          height: 100,
          child: SingleChildScrollView(
            controller: scroll,
            child: const Column(children: [
              ChatShimmer(effectKey: ValueKey('visibility-sweep'), child: Text(label)),
              SizedBox(height: 400),
            ]),
          ),
        ),
      ), textScale: 1));
      await tester.pump();
      expect(effect, findsOneWidget);
      expect(tester.binding.transientCallbackCount, 1);

      scroll.jumpTo(200);
      await tester.pump();
      await tester.pump();
      expect(effect, findsNothing);
      expect(tester.binding.transientCallbackCount, 0);
      scroll.jumpTo(0);
      await tester.pump();
      await tester.pump();
      expect(effect, findsOneWidget);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      expect(effect, findsNothing);
      expect(find.text(label), findsOneWidget);
      expect(tester.binding.transientCallbackCount, 0);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await tester.pump();
      expect(effect, findsOneWidget);

      FrostedBackdropPolicy.reducedPerformance.value = true;
      await tester.pump();
      expect(effect, findsNothing);
      expect(find.text(label), findsOneWidget);
      expect(tester.binding.transientCallbackCount, 0);
    } finally {
      FrostedBackdropPolicy.reducedPerformance.value = false;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    }
  });

  testWidgets('OS animations-off keeps thinking and streaming static', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final gateway = A11yDesktopGateway();
    addTearDown(gateway.close);
    await pumpA11yChat(tester, textScale: 1, desktopGateway: gateway);
    try {
      await tester.enterText(find.byType(TextField).last, 'Static request');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(_key('send'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(_entrancesFor(tester, _text('Static request')), everyElement(1.0));
      expect(_key('chat-inline-activity'), findsOneWidget);
      expect(_key('chat-thinking-shimmer'), findsNothing);
      expect(tester.binding.transientCallbackCount, 0);
      gateway.emit('message.delta', {'text': 'Static live text'});
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump();
      expect(_text('Static live text'), findsOneWidget);
      expect(_key('chat-streaming-tail-shimmer'), findsNothing);
      await tester.pump(const Duration(milliseconds: 250));
      expect(tester.binding.transientCallbackCount, 0);
      gateway.emit('message.complete', {'text': 'Static live text'});
      await tester.pump(const Duration(milliseconds: 300));
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    }
  });
}
