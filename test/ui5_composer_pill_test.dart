import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/design/gel_surface.dart';
import 'package:hermes_android/core/design/tokens.dart';
import 'package:hermes_android/core/theme/app_theme.dart';
import 'package:hermes_android/core/models/attachment_draft.dart';
import 'package:hermes_android/core/widgets/hermes_premium_ui.dart';
import 'package:hermes_android/core/widgets/chat/console_composer.dart';
import 'package:hermes_android/l10n/app_localizations.dart';

void main() {
  testWidgets('composer rounds at rest and becomes a rounded rectangle when multiline', (tester) async {
    final controller = TextEditingController();
    final focus = FocusNode();
    addTearDown(controller.dispose);
    addTearDown(focus.dispose);
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.hermesRedDark,
      localizationsDelegates: Strings.localizationsDelegates,
      supportedLocales: Strings.supportedLocales,
      home: Scaffold(body: ConsoleComposer(controller: controller, focusNode: focus, onSend: (_, _) {})),
    ));
    OutlinedBorder shape() => tester.widget<HermesGelSurface>(find.byKey(const ValueKey('hermes-composer-gel'))).shape;
    final initial = shape();
    expect(initial, isA<RoundedRectangleBorder>());
    expect((initial as RoundedRectangleBorder).borderRadius.resolve(TextDirection.ltr).topLeft.x,
        greaterThanOrEqualTo(tester.getSize(find.byKey(const ValueKey('hermes-composer-visible-surface'))).height / 2));
    await tester.enterText(find.byType(TextField), 'one\ntwo\nthree');
    await tester.pumpAndSettle();
    final expanded = shape();
    expect(expanded, isA<RoundedRectangleBorder>());
    expect((expanded as RoundedRectangleBorder).borderRadius, BorderRadius.circular(HermesRadius.sheet));
  });

  testWidgets('wrapping and attachments use the expanded radius', (tester) async {
    final controller = TextEditingController();
    final focus = FocusNode();
    addTearDown(controller.dispose);
    addTearDown(focus.dispose);
    Widget host(List<AttachmentDraft> attachments) => MaterialApp(
      theme: AppTheme.hermesRedDark,
      localizationsDelegates: Strings.localizationsDelegates,
      supportedLocales: Strings.supportedLocales,
      home: Scaffold(body: SizedBox(width: 300, child: ConsoleComposer(
        controller: controller, focusNode: focus, onSend: (_, _) {}, attachments: attachments,
      ))),
    );
    double radius() => (tester.widget<HermesGelSurface>(find.byKey(const ValueKey('hermes-composer-gel'))).shape as RoundedRectangleBorder).borderRadius.resolve(TextDirection.ltr).topLeft.x;
    await tester.pumpWidget(host([]));
    await tester.enterText(find.byType(TextField), List.filled(100, 'word').join(' '));
    await tester.pumpAndSettle();
    expect(radius(), HermesRadius.sheet);
    controller.clear();
    await tester.pumpWidget(host([const AttachmentDraft(type: AttachmentType.document, name: 'file.txt', mimeType: 'text/plain', sizeBytes: 1, localPath: '')]));
    await tester.pumpAndSettle();
    expect(radius(), HermesRadius.sheet);
  });

  testWidgets('surface layers share radius during transitions and reduced motion', (tester) async {
    Widget host(double radius, {bool reduced = false}) => MaterialApp(
      theme: AppTheme.hermesRedDark,
      home: MediaQuery(
        data: MediaQueryData(disableAnimations: reduced),
        child: Scaffold(body: HermesComposerSurface(radius: radius, child: const SizedBox(height: 48))),
      ),
    );
    double gelRadius() => (tester.widget<HermesGelSurface>(find.byKey(const ValueKey('hermes-composer-gel'))).shape as RoundedRectangleBorder).borderRadius.resolve(TextDirection.ltr).topLeft.x;
    double fillRadius() {
      final surface = find.byKey(const ValueKey('hermes-composer-visible-surface'));
      final box = tester.widget<DecoratedBox>(find.descendant(of: surface, matching: find.byType(DecoratedBox)).first);
      return (box.decoration as BoxDecoration).borderRadius!.resolve(TextDirection.ltr).topLeft.x;
    }
    await tester.pumpWidget(host(40));
    await tester.pumpWidget(host(12));
    await tester.pump(const Duration(milliseconds: 40));
    expect(gelRadius(), closeTo(fillRadius(), 0.001));
    await tester.pumpAndSettle();
    expect(gelRadius(), 12);
    expect(fillRadius(), 12);
    await tester.pumpWidget(host(40, reduced: true));
    await tester.pump();
    expect(gelRadius(), 40);
    expect(fillRadius(), 40);
  });

  testWidgets('standalone surface retains its original radius', (tester) async {
    await tester.pumpWidget(MaterialApp(theme: AppTheme.hermesRedDark, home: const Scaffold(body: HermesComposerSurface(child: SizedBox(height: 48)))));
    final shape = tester.widget<HermesGelSurface>(find.byKey(const ValueKey('hermes-composer-gel'))).shape as RoundedRectangleBorder;
    expect(shape.borderRadius, BorderRadius.circular(HermesRadius.pane));
  });

  for (final mode in ConsoleSendMode.values) {
    testWidgets('$mode has a circular 48 dp target', (tester) async {
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.hermesRedDark,
        localizationsDelegates: Strings.localizationsDelegates,
        supportedLocales: Strings.supportedLocales,
        home: Scaffold(body: ConsoleSendButton(mode: mode, onSend: () {}, onStop: () {})),
      ));
      final button = find.byType(ConsoleSendButton);
      final ink = find.descendant(of: button, matching: find.byType(InkWell));
      expect(tester.widget<InkWell>(ink).customBorder, isA<CircleBorder>());
      expect(tester.getSize(ink).shortestSide, greaterThanOrEqualTo(48));
    });
  }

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

  testWidgets('footer stays below the input surface at 320dp and 2x text', (tester) async {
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
    for (final key in ['composer-add', 'mic', 'send']) {
      expect(find.descendant(of: surface, matching: find.byKey(ValueKey(key))), findsOneWidget);
    }
    final footer = find.byKey(const ValueKey('model-chip'));
    expect(find.descendant(of: surface, matching: footer), findsNothing);
    expect(find.descendant(of: surface, matching: find.byKey(const ValueKey('context-meter'))), findsNothing);
    expect(tester.getTopLeft(footer).dy, greaterThanOrEqualTo(tester.getBottomLeft(surface).dy));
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
