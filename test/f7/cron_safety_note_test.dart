import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/screens/cron_screen.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/cron_repository.dart';
import 'package:hermes_android/core/theme/app_theme.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  testWidgets('routine editor shows the safety note and prefixes the safety rule once on save', (tester) async {
    final posts = <Map<String, dynamic>>[];
    final client = DashboardClient(host: 'hermes.local', useHttps: true, manualToken: 'token', httpClientOverride: MockClient((request) async {
      if (request.url.path == '/api/cron/jobs') {
        if (request.method == 'POST') {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          posts.add(body);
          return http.Response(jsonEncode({'id': 'new', ...body}), 200);
        }
        return http.Response('[]', 200);
      }
      if (request.url.path == '/api/cron/delivery-targets') return http.Response('{"targets":[]}', 200);
      return http.Response('{}', 200);
    }));
    tester.view.physicalSize = const Size(900, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(
      locale: const Locale('en'),
      localizationsDelegates: Strings.localizationsDelegates,
      supportedLocales: Strings.supportedLocales,
      theme: AppTheme.fromId('dark'),
      home: CronScreen(connection: SavedConnection(id: 'safe', label: 'QA', host: 'hermes.local', port: 8642, apiKey: 'k', useHttps: true), clientOverride: client),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('cron-create')));
    await tester.pumpAndSettle();

    final s = Strings.of(tester.element(find.byKey(const ValueKey('cron-prompt-field'))));
    expect(find.text(s.rtbCronSafetyNote), findsOneWidget);

    final field = find.descendant(of: find.byKey(const ValueKey('cron-prompt-field')), matching: find.byType(EditableText));
    // A prompt that is only the safety rule has no task: refused, nothing posted.
    await tester.enterText(field, CronRepository.safetyRule);
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('cron-editor-submit')));
    await tester.pumpAndSettle();
    expect(posts, isEmpty);

    await tester.enterText(field, 'Summarize the price of X');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('cron-editor-submit')));
    await tester.pumpAndSettle();
    final prompt = posts.single['prompt'] as String;
    expect(prompt.startsWith(CronRepository.safetyRule), isTrue);
    expect(prompt.endsWith('Summarize the price of X'), isTrue);
    expect(prompt.split(CronRepository.safetyRule).length - 1, 1);
  });
}
