import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/screens/unified_memory_screen.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/memory_bridge_client.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  testWidgets('unavailable server message is shown verbatim', (tester) async {
    final mock = MockClient((request) async {
      if (!request.url.path.contains('/api/')) return http.Response('window.__HERMES_SESSION_TOKEN__="synthetic";', 200);
      return http.Response(jsonEncode({'store': 'unavailable', 'message': 'server exact message', 'outbox': {'pending': 0, 'failed': 0, 'published': 0, 'review': 0}}), 200);
    });
    final conn = SavedConnection(id: 'test', label: 'Test', host: 'example.test', port: 443, apiKey: '', useHttps: true, dashboardUrl: 'https://example.test', dashboardAuthMode: AuthMode.none);
    final dash = DashboardClient.lazy(conn, httpClientOverride: mock);
    addTearDown(dash.close);
    await tester.pumpWidget(MaterialApp(localizationsDelegates: Strings.localizationsDelegates, supportedLocales: Strings.supportedLocales, home: UnifiedMemoryScreen(client: MemoryBridgeClient(dash))));
    await tester.pumpAndSettle();
    expect(find.text('server exact message'), findsOneWidget);
  });
  testWidgets('search displays results', (tester) async {
    final posts = <http.Request>[];
    final responses = <Map<String, String>>[
      {'status': 'denied', 'reason': 'not authorized'},
      {'status': 'denied'},
      {'status': 'queued'},
      {'status': 'queued'},
    ];
    final mock = MockClient((request) async {
      if (request.method == 'POST') { posts.add(request); return http.Response(jsonEncode(responses.removeAt(0)), 200); }
      if (!request.url.path.contains('/api/')) return http.Response('window.__HERMES_SESSION_TOKEN__="synthetic";', 200);
      if (request.url.path.endsWith('/status')) return http.Response(jsonEncode({'store': 'available', 'outbox': {'pending': 1, 'failed': 0, 'published': 0, 'review': 0}}), 200);
      if (request.url.path.endsWith('/observations/1')) return http.Response(jsonEncode({'status': 'ok', 'observation': {'id': '1', 'title': 'Example', 'content': 'Body', 'topic_key': 'rtb/ops/key', 'created_at': '2026-01-01'}, 'provenance': {'profile': 'bot', 'domain': 'ops', 'session': 'session', 'conversation': 'conversation', 'claimed_source': 'source'}}), 200);
      return http.Response(jsonEncode({'status': 'ok', 'results': [{'id': '1', 'title': 'Example', 'content': 'Body', 'topic_key': 'rtb/ops/key', 'domain': 'ops', 'created_at': '2026-01-01'}]}), 200);
    });
    final conn = SavedConnection(id: 'test', label: 'Test', host: 'example.test', port: 443, apiKey: '', useHttps: true, dashboardUrl: 'https://example.test', dashboardAuthMode: AuthMode.none);
    final dash = DashboardClient.lazy(conn, httpClientOverride: mock);
    addTearDown(dash.close);
    await tester.pumpWidget(MaterialApp(localizationsDelegates: Strings.localizationsDelegates, supportedLocales: Strings.supportedLocales, home: UnifiedMemoryScreen(client: MemoryBridgeClient(dash))));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'example');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(find.text('Example'), findsOneWidget);
    await tester.tap(find.text('Example'));
    await tester.pumpAndSettle();
    expect(find.text('Body'), findsOneWidget);
    expect(find.textContaining('source'), findsOneWidget);
    for (final text in ['bot', 'ops', 'session', 'conversation']) { expect(find.textContaining(text), findsWidgets); }
    await tester.ensureVisible(find.text('Archive'));
    await tester.tap(find.text('Archive'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(posts, isEmpty);
    await tester.tap(find.text('Archive'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Confirm'));
    await tester.pumpAndSettle();
    expect(jsonDecode(posts.single.body)['confirm'], true);
    expect(find.text('not authorized'), findsOneWidget);
    await tester.ensureVisible(find.text('Dispute'));
    await tester.tap(find.text('Dispute'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(posts.length, 1);
    await tester.tap(find.text('Dispute'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'typed note');
    await tester.tap(find.text('Confirm'));
    await tester.pumpAndSettle();
    expect(jsonDecode(posts.last.body)['note'], 'typed note');
    expect(find.text('Memory action denied'), findsOneWidget);
    await tester.ensureVisible(find.text('Correct'));
    await tester.tap(find.text('Correct'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'correction');
    await tester.tap(find.text('Confirm'));
    await tester.pumpAndSettle();
    expect(jsonDecode(posts.last.body)['note'], 'correction');
    expect(find.text('Memory action denied'), findsNothing);
    expect(posts.map((p) => p.url.path.split('/').last), ['archive', 'dispute', 'correct']);
    await tester.ensureVisible(find.text('Request deletion'));
    await tester.tap(find.text('Request deletion'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(posts.length, 3);
    await tester.tap(find.text('Request deletion'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Confirm'));
    await tester.pumpAndSettle();
    expect(posts.last.url.path, endsWith('/request_deletion'));
    expect(jsonDecode(posts.last.body)['confirm'], true);
  });
}
