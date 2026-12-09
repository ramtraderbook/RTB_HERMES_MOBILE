import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/widgets/session_context_usage.dart';
import 'package:hermes_android/core/widgets/chat/console_composer.dart';
import 'package:hermes_android/core/theme/app_theme.dart';
import 'package:hermes_android/l10n/app_localizations.dart';

void main() {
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

  testWidgets('320dp composer at 1.3 scale keeps meter away from text', (tester) async {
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
        )),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.getRect(find.byKey(const ValueKey('composer-context-meter'))).bottom,
        lessThanOrEqualTo(tester.getRect(find.byType(EditableText)).top));
    expect(find.text('90%'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
