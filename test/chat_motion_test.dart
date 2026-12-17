import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/theme/motion.dart';
import 'package:hermes_android/core/widgets/chat/chat_motion.dart';
import 'package:hermes_android/core/widgets/chat/console_composer.dart';
import 'package:hermes_android/core/widgets/chat/live_motion.dart';
import 'package:hermes_android/core/widgets/chat/turn_step_cards.dart';
import 'package:hermes_android/core/widgets/frosted_backdrop.dart';
import 'package:hermes_android/core/widgets/motion_entrance.dart';
import 'package:hermes_android/l10n/app_localizations.dart';

import 'support/a11y_main_screen_harness.dart';

Finder _key(String name) => find.byKey(ValueKey(name));
Finder _text(String text) => find.textContaining(text, findRichText: true);

bool _paintsShimmer(WidgetTester tester, Finder effect) =>
    tester.renderObject(effect).debugLayer is ShaderMaskLayer;

Iterable<double> _entrancesFor(WidgetTester tester, Finder child) => tester
    .widgetList<FadeTransition>(
      find.ancestor(of: child, matching: find.byType(FadeTransition)),
    )
    .where((fade) => fade.child is AnimatedBuilder)
    .map((fade) => fade.opacity.value);

void main() {
  setUp(installA11yPlatformMocks);
  tearDown(clearA11yPlatformMocks);

  testWidgets('live replies keep their viewport without a row entrance', (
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
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(_key('send').hitTestable());
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 32));
      final prompt = _text('A fresh question');
      expect(prompt, findsOneWidget);
      expect(_entrancesFor(tester, prompt), everyElement(1.0));
      final thinking = _key('chat-thinking-shimmer');
      expect(thinking, findsOneWidget);
      await tester.pump(const Duration(milliseconds: 200));
      expect(_entrancesFor(tester, prompt), everyElement(1.0));
      gateway.emit('message.delta', {'text': 'A distinct live reply'});
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump();
      final reply = _text('A distinct live reply');
      final effect = _key('chat-streaming-tail-shimmer');
      // Advance the frame-driven reveal until there is painted ink to tint.
      for (var frame = 0; frame < 20; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
        if (_paintsShimmer(tester, effect)) break;
      }
      expect(
        _paintsShimmer(tester, effect),
        isTrue,
        reason: 'Visible reply bounds: ${tester.getRect(effect)}',
      );
      expect(reply, findsOneWidget);
      final viewport = _key('chat-live-assistant-viewport');
      expect(viewport, findsOneWidget);
      expect(
        find.ancestor(of: viewport, matching: find.byType(MotionEntrance)),
        findsNothing,
      );
      expect(_entrancesFor(tester, reply), everyElement(1.0));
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

  testWidgets('composer morph keeps both visuals but only the current action', (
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

    final semantics = tester.ensureSemantics();
    void expectAction(String label, String send, String stop) {
      final labels = <String>[];
      bool visit(SemanticsNode node) {
        final data = node.getSemanticsData();
        if (data.label == send || data.label == stop) {
          expect(data.hasAction(SemanticsAction.tap), isTrue);
          labels.add(data.label);
        }
        node.visitChildren(visit);
        return true;
      }

      final root = tester.binding.renderViews.first.owner!.semanticsOwner!
          .rootSemanticsNode!;
      visit(root);
      expect(labels, [label]);
    }

    void expectOpaqueAction(String mode) {
      final action = _key(mode);
      final icon = find.descendant(of: action, matching: find.byType(Icon));
      expect(icon, findsOneWidget);
      for (RenderObject? layer = tester.renderObject(icon);
          layer != null;
          layer = layer.parent) {
        if (layer is RenderAnimatedOpacity) {
          expect(layer.opacity.value, 1.0, reason: '$mode must not fade in.');
        } else if (layer is RenderOpacity) {
          expect(layer.opacity, 1.0, reason: '$mode must be fully opaque.');
        }
      }
      expect(action.hitTestable(), findsOneWidget);
      expect(_key(mode == 'stop' ? 'send' : 'stop').hitTestable(), findsNothing);
    }

    try {
      await tester.pumpWidget(host());
      await tester.pumpAndSettle();
      expect(tester.binding.transientCallbackCount, 0);
      final strings = Strings.of(tester.element(_key('send')));
      final send = strings.chaSendTooltip;
      final stop = strings.chaStopTooltip;
      expectAction(send, send, stop);
      final sendShape = shape('send');
      final actionSize = tester.getSize(_key('send'));
      final actionCenter = tester.getCenter(_key('send'));
      await tester.tapAt(actionCenter);
      expect(sends, 1);
      const frame = Duration(milliseconds: 16);
      Future<void> checkTransition(String mode, String label) async {
        for (var elapsed = Duration.zero; ; elapsed += frame) {
          expectOpaqueAction(mode);
          expectAction(label, send, stop);
          expect(tester.getSize(_key(mode)), actionSize);
          expect(tester.getCenter(_key(mode)), actionCenter);
          if (elapsed >= HermesMotion.base) break;
          expect(_key(mode == 'stop' ? 'send' : 'stop'), findsOneWidget);
          await tester.pump(frame);
        }
      }

      await tester.pumpWidget(host(stop: true));
      expectOpaqueAction('stop');
      await tester.tapAt(actionCenter);
      expect((sends, stops), (1, 1), reason: 'Stop is usable from its first frame.');
      final firstStopShape = shape('stop');
      await checkTransition('stop', stop);
      expect(shape('stop'), isNot(firstStopShape));
      await tester.pumpAndSettle();
      expect(tester.binding.transientCallbackCount, 0);
      await tester.pumpWidget(host());
      expectOpaqueAction('send');
      await tester.tapAt(actionCenter);
      expect((sends, stops), (2, 1), reason: 'The visible Send is usable immediately.');
      await checkTransition('send', send);
      expect(shape('send'), sendShape);
      await tester.pumpAndSettle();

      await tester.pumpWidget(host(reduced: true));
      expect(_key('stop'), findsNothing);
      expect(shape('send'), sendShape);
      final switcher = _key('composer-primary-action-switcher');
      expect(tester.widget<AnimatedSwitcher>(switcher).duration, Duration.zero);
      final morph = find.ancestor(
        of: switcher,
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
      semantics.dispose();
      await tester.pumpWidget(const SizedBox.shrink());
      FrostedBackdropPolicy.reducedPerformance.value = false;
      await tester.pump();
    }
  });

  testWidgets('live tool and thought clocks run only while active and allowed', (
    tester,
  ) async {
    Widget host({bool active = true}) => a11yHost(
      Scaffold(
        body: TurnStepCards(
          live: active,
          entries: [
            TurnStepCardEntry(
              id: 'clock-tool',
              kind: TurnStepCardKind.tool,
              title: 'Read file',
              semanticsLabel: 'Read file',
              running: active,
            ),
            TurnStepCardEntry(
              id: 'clock-thought',
              kind: TurnStepCardKind.thought,
              title: 'Thought',
              semanticsLabel: 'Thought',
              running: active,
            ),
          ],
        ),
      ),
      textScale: 1,
    );
    List<Animation<double>?> clocks() => [
      tester.widget<LiveStepMark>(find.byType(LiveStepMark, skipOffstage: false)).seconds,
      tester.widget<LiveBrain>(find.byType(LiveBrain, skipOffstage: false)).seconds,
    ];
    late List<Animation<double>> running;
    List<double> phases() => running.map((clock) => clock.value).toList();
    Future<void> expectTicks() async {
      final current = clocks();
      expect(current, everyElement(isNotNull));
      running = current.cast<Animation<double>>();
      final before = phases();
      await tester.pump(const Duration(milliseconds: 32));
      for (var i = 0; i < running.length; i++) {
        expect(running[i].value, isNot(before[i]));
      }
    }

    Future<void> expectStopped() async {
      await tester.pump();
      expect(clocks(), everyElement(isNull));
      final atRest = phases();
      await tester.pump(const Duration(milliseconds: 32));
      expect(phases(), atRest);
    }

    try {
      await tester.pumpWidget(host());
      await expectTicks();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await expectStopped();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await expectTicks();

      final navigator = Navigator.of(tester.element(find.byType(TurnStepCards)));
      unawaited(navigator.push<void>(PageRouteBuilder<void>(
        pageBuilder: (_, _, _) => const Scaffold(),
        transitionDuration: Duration.zero,
        reverseTransitionDuration: Duration.zero,
      )));
      await expectStopped();
      navigator.pop();
      await tester.pump();
      await expectTicks();

      FrostedBackdropPolicy.reducedPerformance.value = true;
      await expectStopped();
      FrostedBackdropPolicy.reducedPerformance.value = false;
      await tester.pump();
      await expectTicks();

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pumpWidget(host(active: false));
      await tester.pumpAndSettle();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(tester.binding.transientCallbackCount, 0);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      FrostedBackdropPolicy.reducedPerformance.value = false;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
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
      expect(_paintsShimmer(tester, effect), isTrue);
      expect(tester.binding.transientCallbackCount, 1);
      final text = find.text(label);
      final original = tester.element(text);
      final size = tester.getSize(text);

      scroll.jumpTo(200);
      await tester.pump();
      await tester.pump();
      expect(_paintsShimmer(tester, effect), isFalse);
      expect(tester.binding.transientCallbackCount, 0);
      scroll.jumpTo(0);
      await tester.pump();
      await tester.pump();
      expect(_paintsShimmer(tester, effect), isTrue);
      expect(tester.element(text), same(original));
      expect(tester.getSize(text), size);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      expect(_paintsShimmer(tester, effect), isFalse);
      expect(tester.element(text), same(original));
      expect(tester.binding.transientCallbackCount, 0);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await tester.pump();
      expect(_paintsShimmer(tester, effect), isTrue);

      FrostedBackdropPolicy.reducedPerformance.value = true;
      await tester.pump();
      expect(_paintsShimmer(tester, effect), isFalse);
      expect(tester.element(text), same(original));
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
      expect(_paintsShimmer(tester, _key('chat-thinking-shimmer')), isFalse);
      expect(tester.binding.transientCallbackCount, 0);
      gateway.emit('message.delta', {'text': 'Static live text'});
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump();
      expect(_text('Static live text'), findsOneWidget);
      expect(_paintsShimmer(tester, _key('chat-streaming-tail-shimmer')), isFalse);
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
