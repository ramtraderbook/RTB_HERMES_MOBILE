import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/desktop_control_gateway.dart';
import 'package:hermes_android/core/theme/app_theme.dart';
import 'package:hermes_android/core/widgets/hermes_premium_ui.dart';
import 'package:hermes_android/core/widgets/projects/project_text_editor_screen.dart';
import 'package:hermes_android/l10n/app_localizations.dart';

class _Files implements HermesProjectFilesGateway {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Writes implements HermesProjectFileWritesGateway {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('Android activity opts in to predictive back', () {
    final manifest = File('android/app/src/main/AndroidManifest.xml')
        .readAsStringSync();
    final activity = RegExp(
      r'<activity\b[^>]*android:name="\.MainActivity"[^>]*>',
      dotAll: true,
    ).firstMatch(manifest);
    expect(activity, isNotNull);
    expect(
      activity!.group(0),
      contains('android:enableOnBackInvokedCallback="true"'),
    );
  });

  testWidgets('system back closes the surface before its underlying route', (
    tester,
  ) async {
    late BuildContext host;
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.hermesRedDark,
      localizationsDelegates: Strings.localizationsDelegates,
      supportedLocales: Strings.supportedLocales,
      home: Scaffold(body: Builder(builder: (context) {
        host = context;
        return const Text('Underlying page');
      })),
    ));
    showHermesFloatingSurface<void>(
      context: host,
      builder: (_) => const Text('Open surface'),
    );
    await tester.pumpAndSettle();
    expect(find.text('Open surface'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Open surface'), findsNothing);
    expect(find.text('Underlying page'), findsOneWidget);
  });

  testWidgets('system back asks before discarding edited project text', (
    tester,
  ) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.hermesRedDark,
      locale: const Locale('en'),
      localizationsDelegates: Strings.localizationsDelegates,
      supportedLocales: Strings.supportedLocales,
      home: Builder(builder: (context) => Scaffold(
        body: TextButton(
          onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
            builder: (_) => ProjectTextEditorScreen(
              name: 'file.txt', path: '/file.txt', initialText: 'original',
              files: _Files(), writes: _Writes(), failureText: (_) => 'error',
            ),
          )),
          child: const Text('Open editor'),
        ),
      )),
    ));
    await tester.tap(find.text('Open editor'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('pw1215-editor-field')), 'draft');
    await tester.pump();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('pw1215-editor-confirm')), findsOneWidget);
    expect(find.text('draft'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('pw1215-editor-confirm')), findsNothing);
    expect(find.text('draft'), findsOneWidget);
  });
}
