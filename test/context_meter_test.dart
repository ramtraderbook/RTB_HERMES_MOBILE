import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/widgets/session_context_usage.dart';
import 'package:hermes_android/core/widgets/chat/console_composer.dart';
import 'package:hermes_android/core/theme/app_theme.dart';
import 'package:hermes_android/l10n/app_localizations.dart';

void main() {
  testWidgets('meter gauge does not add a rectangular clipping wrapper', (tester) async {
    final metrics = ValueNotifier(const SessionContextMetrics(percent: 45));
    addTearDown(metrics.dispose);
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: Strings.localizationsDelegates,
      supportedLocales: Strings.supportedLocales,
      home: Scaffold(body: SessionContextMeter(metrics: metrics, onPressed: () {})),
    ));
    expect(find.descendant(of: find.byType(SessionContextMeter), matching: find.byType(ClipRect)), findsNothing);
    expect(find.text('45%'), findsOneWidget);
  });

  testWidgets('meter thresholds, unknown, semantics and tap', (tester) async {
    final metrics = ValueNotifier<SessionContextMetrics>(SessionContextMetrics.unknown);
    var taps = 0;
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: Strings.localizationsDelegates,
      supportedLocales: Strings.supportedLocales,
      home: Scaffold(body: SessionContextMeter(metrics: metrics, onPressed: () => taps++)),
    ));
    expect(find.text('0%'), findsNothing);
    for (final entry in [(75, 0), (76, 1), (90, 1), (91, 2)]) {
      metrics.value = SessionContextMetrics(percent: entry.$1);
      await tester.pump();
      expect(find.byType(LinearProgressIndicator), findsNothing);
      final fill = find.byKey(const ValueKey('composer-context-meter-fill'));
      final fraction = tester.widget<FractionallySizedBox>(fill);
      final box = tester.widget<ColoredBox>(find.descendant(of: fill, matching: find.byType(ColoredBox)));
      final colors = Theme.of(tester.element(fill)).hermes;
      expect(fraction.widthFactor, entry.$1 / 100);
      expect(box.color, [colors.accentText, colors.warning, colors.error][entry.$2]);
      expect(find.text('${entry.$1}%'), findsOneWidget);
    }
    final semantics = tester.getSemantics(find.byType(SessionContextMeter));
    expect(semantics.value, contains('91%'));
    await tester.tap(find.byType(SessionContextMeter));
    expect(taps, 1);
    metrics.dispose();
  });

  testWidgets('meter has a 48dp target and readable labels on all levels', (tester) async {
    final metrics = ValueNotifier(const SessionContextMetrics(percent: 75));
    addTearDown(metrics.dispose);
    for (final theme in ['light', 'dark']) {
      for (final percent in [75, 76, 91]) {
        metrics.value = SessionContextMetrics(percent: percent);
        await tester.pumpWidget(MaterialApp(
          theme: AppTheme.fromId(theme),
          localizationsDelegates: Strings.localizationsDelegates,
          supportedLocales: Strings.supportedLocales,
          home: Scaffold(body: SessionContextMeter(metrics: metrics, onPressed: () {})),
        ));
        await tester.pump();
        expect(tester.getSize(find.byKey(const ValueKey('composer-context-meter'))).height, greaterThanOrEqualTo(48));
        for (final text in [find.text('Context usage'), find.text('$percent%')]) {
          final widget = tester.widget<Text>(text);
          final foreground = widget.style!.color!;
          final background = widget.style!.backgroundColor!;
          final a = foreground.computeLuminance();
          final b = background.computeLuminance();
          expect(((a > b ? a : b) + .05) / ((a < b ? a : b) + .05), greaterThanOrEqualTo(4.5));
        }
      }
    }
  });

  testWidgets('resting meter adds no height and stays non-interactive', (tester) async {
    final metrics = ValueNotifier(const SessionContextMetrics(percent: 90));
    final controller = TextEditingController();
    final focus = FocusNode();
    var taps = 0;
    addTearDown(metrics.dispose);
    addTearDown(controller.dispose);
    addTearDown(focus.dispose);
    Widget host(bool meter) => MaterialApp(
      localizationsDelegates: Strings.localizationsDelegates,
      supportedLocales: Strings.supportedLocales,
      home: Scaffold(body: Align(alignment: Alignment.bottomCenter, child: ConsoleComposer(
        controller: controller, focusNode: focus, onSend: (_, _) {},
        footerInside: true, footer: const SizedBox(height: 48),
        contextMeter: meter ? SessionContextMeter(metrics: metrics, onPressed: () => taps++) : null,
      ))),
    );
    await tester.pumpWidget(host(false));
    final height = tester.getSize(find.byKey(const ValueKey('chat-composer-host'))).height;
    await tester.pumpWidget(host(true));
    await tester.pumpAndSettle();
    expect(tester.getSize(find.byKey(const ValueKey('chat-composer-host'))).height, height);
    expect(find.byKey(const ValueKey('composer-context-meter-line')), findsOneWidget);
    expect(find.byKey(const ValueKey('composer-context-meter')).hitTestable(), findsNothing);
    focus.requestFocus();
    await tester.pumpAndSettle();
    final chip = find.byKey(const ValueKey('composer-context-meter'));
    expect(chip.hitTestable(), findsOneWidget);
    expect(tester.getSize(chip).height, greaterThanOrEqualTo(48));
    expect(find.text('90%'), findsOneWidget);
    expect(find.byKey(const ValueKey('composer-context-meter-line')), findsNothing);
    await tester.tap(chip);
    expect(taps, 1);
  });

  testWidgets('focused footer meter fits at 3.3x text', (tester) async {
    final metrics = ValueNotifier(const SessionContextMetrics(percent: 90));
    final controller = TextEditingController();
    final focus = FocusNode();
    addTearDown(metrics.dispose);
    addTearDown(controller.dispose);
    addTearDown(focus.dispose);
    await tester.binding.setSurfaceSize(const Size(320, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: Strings.localizationsDelegates,
      supportedLocales: Strings.supportedLocales,
      home: MediaQuery(
        data: const MediaQueryData(size: Size(320, 800), textScaler: TextScaler.linear(3.3)),
        child: Scaffold(body: ConsoleComposer(
          controller: controller, focusNode: focus, onSend: (_, _) {},
          footerInside: true, footer: const SizedBox(height: 48),
          contextMeter: SessionContextMeter(metrics: metrics, onPressed: () {}),
        )),
      ),
    ));
    focus.requestFocus();
    await tester.pumpAndSettle();
    expect(find.text('90%'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('320dp composer at 1.3 scale keeps the footer meter away from text', (tester) async {
    final metrics = ValueNotifier(const SessionContextMetrics(percent: 90));
    final controller = TextEditingController(text: 'A message');
    final focus = FocusNode();
    await tester.binding.setSurfaceSize(const Size(320, 700));
    addTearDown(() async {
      await tester.binding.setSurfaceSize(null);
      metrics.dispose();
      controller.dispose();
      focus.dispose();
    });
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: Strings.localizationsDelegates,
      supportedLocales: Strings.supportedLocales,
      home: MediaQuery(
        data: const MediaQueryData(size: Size(320, 700), textScaler: TextScaler.linear(1.3)),
        child: Scaffold(body: ConsoleComposer(
          controller: controller,
          focusNode: focus,
          onSend: (_, _) {},
          contextMeter: SessionContextMeter(metrics: metrics, onPressed: () {}),
          footer: const SizedBox(height: 48),
        )),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.getRect(find.byKey(const ValueKey('composer-context-meter'))).top,
        greaterThanOrEqualTo(tester.getRect(find.byType(EditableText)).bottom));
    expect(find.text('90%'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
