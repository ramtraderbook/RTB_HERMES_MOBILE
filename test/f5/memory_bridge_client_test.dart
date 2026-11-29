import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/memory_bridge_client.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  final requests = <http.Request>[];
  late DashboardClient dashboard;
  late MemoryBridgeClient client;
  setUp(() {
    requests.clear();
    final httpClient = MockClient((request) async {
      requests.add(request);
      if (!request.url.path.contains('/api/')) {
        return http.Response('window.__HERMES_SESSION_TOKEN__="synthetic";', 200);
      }
      final path = request.url.path;
      if (path.endsWith('/status')) {
        return http.Response(jsonEncode({'store': 'unavailable', 'message': 'offline', 'outbox': {'pending': 1, 'failed': 2, 'published': 3, 'review': 4}}), 200);
      }
      if (path.endsWith('/search')) {
        if (request.url.queryParameters['q'] == 'offline') {
          return http.Response(jsonEncode({'status': 'unavailable', 'message': 'offline', 'results': []}), 200);
        }
        return http.Response(jsonEncode({'status': 'ok', 'results': [{'id': '1', 'title': 'Example', 'content': 'Body', 'topic_key': 'rtb/ops/key', 'domain': 'ops', 'created_at': '2026-01-01'}]}), 200);
      }
      if (request.method == 'POST') {
        if (path.contains('/observations/plural/')) {
          return http.Response(jsonEncode({'status': 'denied', 'reasons': ['invalid id', 'other']}), 200);
        }
        if (path.contains('/observations/auth/')) {
          return http.Response(jsonEncode({'detail': 'Not authenticated'}), 401);
        }
        if (path.contains('/observations/bad4/')) {
          return http.Response('not json', 400);
        }
        if (path.contains('/observations/bad5/')) {
          return http.Response('not json', 500);
        }
        if (path.contains('/observations/queued/')) {
          return http.Response(jsonEncode({'status': 'queued'}), 200);
        }
        if (path.contains('/observations/denied/')) {
          return http.Response(jsonEncode({'status': 'denied', 'reason': 'not an authorized owner'}), 200);
        }
        if (path.contains('/observations/no-reason/')) {
          return http.Response(jsonEncode({'status': 'denied'}), 200);
        }
        if (path.contains('/observations/forbidden/')) {
          return http.Response(jsonEncode({'status': 'denied', 'reason': 'not an authorized owner'}), 403);
        }
        if (path.endsWith('/dispute')) {
          return http.Response(jsonEncode({'status': 'recorded'}), 200);
        }
        return http.Response(jsonEncode({'status': 'refused', 'reason': 'not authorized'}), 200);
      }
      return http.Response(jsonEncode({'status': 'ok', 'observation': {'id': '1', 'title': 'Example', 'content': 'Body', 'topic_key': 'rtb/ops/key', 'created_at': '2026-01-01'}, 'provenance': {'profile': 'bot', 'domain': 'ops', 'session': 's', 'conversation': 'c', 'claimed_source': 'source'}}), 200);
    });
    final connection = SavedConnection(id: 'test', label: 'Test', host: 'example.test', port: 443, apiKey: '', useHttps: true, dashboardUrl: 'https://example.test/prefix', dashboardAuthMode: AuthMode.none);
    dashboard = DashboardClient.lazy(connection, httpClientOverride: httpClient);
    client = MemoryBridgeClient(dashboard);
  });
  tearDown(() => dashboard.close());

  test('status decodes unavailable message and outbox', () async {
    final result = await client.status();
    expect(requests.last.url.path, '/prefix/api/plugins/rtb_memory_bridge/status');
    expect(result.store, 'unavailable');
    expect(result.message, 'offline');
    expect([result.pending, result.failed, result.published, result.review], [1, 2, 3, 4]);
  });
  test('search preserves prefix and query and decodes results', () async {
    final result = await client.search('hello world', 'ops', limit: 5);
    expect(requests.last.url.path, '/prefix/api/plugins/rtb_memory_bridge/search');
    expect(requests.last.url.queryParameters, {'q': 'hello world', 'domain': 'ops', 'limit': '5'});
    expect(result.results.single.title, 'Example');
    final unavailable = await client.search('offline', 'ops');
    expect(unavailable.status, 'unavailable');
    expect(unavailable.message, 'offline');
    expect(unavailable.results, isEmpty);
  });
  test('get decodes observation and provenance', () async {
    final result = await client.get('1');
    expect(requests.last.url.path, '/prefix/api/plugins/rtb_memory_bridge/observations/1');
    expect(result.status, 'ok');
    expect(result.observation?.title, 'Example');
    expect(result.provenance?.profile, 'bot');
    expect(result.provenance?.domain, 'ops');
    expect(result.provenance?.session, 's');
    expect(result.provenance?.conversation, 'c');
    expect(result.provenance?.claimedSource, 'source');
  });
  test('request decodes real backend action results', () async {
    final queued = await client.request('queued', 'archive');
    expect(queued.success, isTrue);
    final denied = await client.request('denied', 'archive');
    expect(denied.success, isFalse);
    expect(denied.reason, 'not an authorized owner');
    final noReason = await client.request('no-reason', 'archive');
    expect(noReason.success, isFalse);
    expect(noReason.reason, isNull);
    final forbidden = await client.request('forbidden', 'archive');
    expect(forbidden.success, isFalse);
    expect(forbidden.reason, 'not an authorized owner');
  });
  test('request decodes plural and defensive error bodies', () async {
    for (final entry in {'plural': 'invalid id', 'auth': 'Not authenticated', 'bad4': null, 'bad5': null}.entries) {
      final result = await client.request(entry.key, 'archive');
      expect(result.status, 'denied');
      expect(result.success, isFalse);
      expect(result.reason, entry.value);
    }
  });
  test('request sends confirmation and decodes refusal', () async {
    final result = await client.request('1', 'archive', confirm: true, note: 'note');
    expect(requests.last.url.path, '/prefix/api/plugins/rtb_memory_bridge/observations/1/archive');
    expect(requests.last.method, 'POST');
    expect(jsonDecode(requests.last.body), {'confirm': true, 'note': 'note'});
    expect(result.success, isFalse);
    expect(result.status, 'refused');
    expect(result.reason, 'not authorized');
    final recorded = await client.request('1', 'dispute');
    expect(recorded.success, isTrue);
    expect(recorded.status, 'recorded');
    expect(recorded.reason, isNull);
  });
}
