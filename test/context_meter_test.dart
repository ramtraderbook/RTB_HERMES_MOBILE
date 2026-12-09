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
      final progress = tester.widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator));
      final colors = Theme.of(tester.element(find.byType(LinearProgressIndicator))).hermes;
      expect(progress.color, [colors.accentText, colors.warning, colors.error][entry.$2]);
      expect(find.text('${entry.$1}%'), findsOneWidget);
    }
    final semantics = tester.getSemantics(find.byType(SessionContextMeter));
    expect(semantics.value, contains('91%'));
    await tester.tap(find.byType(SessionContextMeter));
    expect(taps, 1);
    metrics.dispose();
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
