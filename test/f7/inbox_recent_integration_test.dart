import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/screens/cron_screen.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/cron_repository.dart';
import 'package:hermes_android/core/services/tui_gateway_client.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class TicketDashboard extends DashboardClient {
  TicketDashboard() : super(host: '127.0.0.1', port: 1, manualToken: 'unused');
  @override
  Future<DashboardWebSocketAuth> webSocketAuth() async =>
      const DashboardWebSocketAuth(queryName: 'ticket', credential: 'test');
}

Future<void> pumpUntil(WidgetTester tester, Finder finder) async {
  for (var i = 0; i < 50; i++) {
    await tester.pump(const Duration(milliseconds: 100));
    if (finder.evaluate().isNotEmpty) return;
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  debugPrint('Visible text: ${find.byType(Text).evaluate().map((e) => (e.widget as Text).data).toList()}');
  expect(finder, findsOneWidget);
}

void main() {
  for (final supported in [true, false]) {
    testWidgets('recent results ${supported ? 'opens and reads inbox without continuation' : 'falls back and caches missing method'}', (tester) async {
      await tester.runAsync(() async {
        final requests = <Map<String, dynamic>>[];
        var unread = true;
        var jobReads = 0;
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        server.listen((request) async {
          final socket = await WebSocketTransformer.upgrade(request);
          socket.add(jsonEncode({'jsonrpc': '2.0', 'method': 'event', 'params': {'type': 'gateway.ready', 'payload': <String, dynamic>{}}}));
          await for (final raw in socket) {
            final frame = jsonDecode(raw as String) as Map<String, dynamic>;
            if (frame['id'] == null) continue;
            requests.add(frame);
            final method = frame['method'];
            Object result = <String, dynamic>{};
            if (method == 'inbox.list') {
              result = {'items': [{'session_id': 'session-1', 'job_id': 'job-1', 'job_name': 'Inbox daily', 'delivered_at': 1735689600, 'preview': 'Result text', 'unread': unread, 'running': false}], 'unread_count': unread ? 1 : 0};
            } else if (method == 'inbox.read') {
              unread = false;
              result = {'session_id': 'session-1', 'unread': false};
            } else if (method == 'session.history') {
              result = {'count': 1, 'messages': [{'role': 'assistant', 'text': 'Full result'}]};
            }
            socket.add(jsonEncode({'jsonrpc': '2.0', 'id': frame['id'], if (!supported && method == 'inbox.list') 'error': {'code': -32601, 'message': 'Method not found'} else 'result': result}));
          }
        });
        final connection = SavedConnection(id: 'inbox-ui', label: 'test', host: '127.0.0.1', port: 8642, apiKey: 'unused', dashboardUrl: 'http://127.0.0.1:${server.port}');
        final gateway = TuiGatewayClient(connection, dashboard: TicketDashboard());
        final dashboard = DashboardClient(host: 'hermes.local', useHttps: true, manualToken: 'test', httpClientOverride: MockClient((request) async {
          if (request.url.path == '/api/cron/jobs') {
            jobReads++;
            return http.Response(jsonEncode([
              {'id': 'legacy', 'name': 'Legacy job', 'profile': 'owner', 'last_run_at': '2025-01-01T00:00:00Z', 'last_status': 'ok'},
              for (var i = 0; i < 20; i++) {'id': 'old-$i', 'name': 'Old $i', 'last_run_at': '2024-01-01T00:00:00Z', 'last_status': 'ok'},
            ]), 200);
          }
          return http.Response('{}', 200);
        }));
        expect((await CronRepository(dashboard).listJobsForScope(CronProfileScope.all)).jobs, hasLength(21));
        await gateway.connect();
        await tester.pumpWidget(MaterialApp(locale: const Locale('en'), localizationsDelegates: Strings.localizationsDelegates, supportedLocales: Strings.supportedLocales, home: CronScreen(connection: connection, clientOverride: dashboard, gatewayFactory: (_) => gateway)));
        await pumpUntil(tester, find.byKey(const ValueKey('cron-recent')));
        await tester.tap(find.byKey(const ValueKey('cron-recent')));
        await pumpUntil(tester, find.byKey(ValueKey(supported ? 'inbox-session-1' : 'recent-legacy')));
        if (supported) {
          expect(find.byKey(const ValueKey('inbox-unread-session-1')), findsOneWidget);
          await tester.tap(find.text('Inbox daily'));
          await pumpUntil(tester, find.text('Full result'));
          expect(find.text('Full result'), findsOneWidget);
          final detail = find.ancestor(of: find.text('Full result'), matching: find.byType(Scaffold)).first;
          expect(find.descendant(of: detail, matching: find.byType(TextField)), findsNothing);
          expect(find.descendant(of: detail, matching: find.byType(TextFormField)), findsNothing);
          expect(find.descendant(of: detail, matching: find.byIcon(Icons.send)), findsNothing);
          expect(find.descendant(of: detail, matching: find.text('Continue')), findsNothing);
          expect(requests.where((f) => f['method'] == 'inbox.read').map((f) => f['params']), [{'session_id': 'session-1', 'read': true}]);
          await tester.pump(const Duration(milliseconds: 400));
          await tester.tap(find.byType(BackButton).last);
          await pumpUntil(tester, find.byKey(const ValueKey('inbox-session-1')));
          expect(find.byKey(const ValueKey('inbox-unread-session-1')), findsNothing);
          expect(find.byKey(const ValueKey('inbox-session-1')), findsOneWidget);
          expect(requests.where((f) => f['method'] == 'prompt.submit'), isEmpty);
        } else {
          expect(find.byKey(const ValueKey('recent-legacy')), findsOneWidget);
          expect(find.descendant(of: find.byKey(const ValueKey('recent-legacy')), matching: find.text('Legacy job')), findsOneWidget);
          expect(find.text('Could not load recent results'), findsNothing);
          expect(find.byKey(const ValueKey('inbox-session-1')), findsNothing);
          final readsBeforeRefresh = jobReads;
          await tester.drag(find.byType(ListView).last, const Offset(0, 400));
          for (var i = 0; i < 10; i++) {
            await tester.pump(const Duration(milliseconds: 100));
            await Future<void>.delayed(const Duration(milliseconds: 20));
          }
          expect(find.byKey(const ValueKey('recent-legacy')), findsOneWidget);
          expect(jobReads, greaterThan(readsBeforeRefresh));
          expect(requests.where((f) => f['method'] == 'inbox.list'), hasLength(1));
          expect(requests.where((f) => f['method'] == 'inbox.read'), isEmpty);
        }
        await tester.pumpWidget(const SizedBox.shrink());
      });
    });
  }
}
