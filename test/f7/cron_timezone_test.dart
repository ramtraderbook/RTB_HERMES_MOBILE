import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/screens/cron_screen.dart';
import 'package:hermes_android/core/services/cron_repository.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/theme/app_theme.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:hermes_android/core/models/cron_job.dart';

void main() {
  testWidgets('timezone is optional, sent when selected, and invalid input is rejected', (tester) async {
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
    tester.view.physicalSize = const Size(900, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(locale: const Locale('en'), localizationsDelegates: Strings.localizationsDelegates, supportedLocales: Strings.supportedLocales, theme: AppTheme.fromId('dark'), home: CronScreen(connection: SavedConnection(id: 'tz', label: 'QA', host: 'hermes.local', port: 8642, apiKey: 'k', useHttps: true), clientOverride: client)));
    await tester.pumpAndSettle();
    Future<void> open() async {
      await tester.tap(find.byKey(const ValueKey('cron-create')));
      await tester.pumpAndSettle();
      await tester.enterText(find.descendant(of: find.byKey(const ValueKey('cron-prompt-field')), matching: find.byType(EditableText)), 'Prompt');
      await tester.pump();
    }
    Future<void> submit() async {
      await tester.tap(find.byKey(const ValueKey('cron-editor-submit')));
      await tester.pumpAndSettle();
    }
    await open();
    await submit();
    expect(posts.single.containsKey('timezone'), isFalse);
    await open();
    await tester.ensureVisible(find.byKey(const ValueKey('cron-timezone-quick')));
    await tester.tap(find.byKey(const ValueKey('cron-timezone-quick')));
    await tester.pump();
    await submit();
    expect(posts.last['timezone'], 'America/Guayaquil');
    await open();
    await tester.ensureVisible(find.byKey(const ValueKey('cron-timezone-field')));
    await tester.enterText(find.byKey(const ValueKey('cron-timezone-field')), 'bad zone');
    await tester.pump();
    await submit();
    expect(posts, hasLength(2));
    expect(find.text('Invalid timezone'), findsOneWidget);
  });
  test('update distinguishes unchanged timezone from clearing it', () async {
    final updates = <Map<String, dynamic>>[];
    final client = DashboardClient(host: 'hermes.local', useHttps: true, manualToken: 'token', httpClientOverride: MockClient((request) async {
      updates.add((jsonDecode(request.body) as Map<String, dynamic>)['updates'] as Map<String, dynamic>);
      return http.Response('{"id":"job1", "profile":"default"}', 200);
    }));
    final repo = CronRepository(client, profile: 'default');
    final job = CronJob.fromJson({'id': 'job1', 'profile': 'default', 'timezone': 'America/Guayaquil'});
    await repo.update(job, name: 'n', prompt: 'p', schedule: '0 9 * * *', deliver: 'local', model: '', provider: '');
    expect(updates.single.containsKey('timezone'), isFalse);
    await repo.update(job, name: 'n', prompt: 'p', schedule: '0 9 * * *', deliver: 'local', model: '', provider: '', timezoneChanged: true);
    expect(updates.last.containsKey('timezone'), isTrue);
    expect(updates.last['timezone'], isNull);
  });
  test('reads optional job timezone', () {
    expect(CronJob.fromJson({'timezone': 'America/Guayaquil'}).timezone,
        'America/Guayaquil');
    expect(CronJob.fromJson({}).timezone, isNull);
  });
}
