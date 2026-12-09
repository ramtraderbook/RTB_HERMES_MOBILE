import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test('unconditional sessions read retains its prior page on 304', () async {
    final requests = <http.Request>[];
    final transport = MockClient((request) async {
      requests.add(request);
      if (requests.length == 1) {
        return http.Response(jsonEncode({'sessions': [{'id': 'one', 'title': 'First'}], 'total': 1}), 200);
      }
      return http.Response('', 304);
    });
    final dashboard = DashboardClient(host: 'hermes.local', useHttps: true, manualToken: 'token', httpClientOverride: transport);
    final client = ApiClient(baseUrl: 'http://hermes.local', apiKey: '', profileDashboard: dashboard);
    addTearDown(dashboard.close);
    final first = await client.getSessions();
    final second = await client.getSessions();
    expect(first.single.id, 'one');
    expect(second.single.id, 'one');
    expect(requests, hasLength(2));
    for (final request in requests) {
      expect(request.headers.keys.map((key) => key.toLowerCase()), isNot(contains('if-none-match')));
      expect(request.headers.keys.map((key) => key.toLowerCase()), isNot(contains('if-modified-since')));
    }
  });

  test('304 for another profile never reuses a previous profile page', () async {
    final transport = MockClient((request) async {
      if (request.url.queryParameters['profile'] == 'work') {
        return http.Response(jsonEncode({'sessions': [{'id': 'work-chat', 'profile': 'work'}], 'total': 1}), 200);
      }
      return http.Response('', 304);
    });
    final dashboard = DashboardClient(host: 'hermes.local', useHttps: true, manualToken: 'token', httpClientOverride: transport);
    final client = ApiClient(baseUrl: 'http://hermes.local', apiKey: '', profileDashboard: dashboard);
    addTearDown(dashboard.close);
    expect((await client.getSessions(profile: 'work')).single.id, 'work-chat');
    await expectLater(client.getSessions(profile: 'other'), throwsA(isA<Exception>()));
  });
}
