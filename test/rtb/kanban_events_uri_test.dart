import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/kanban_client.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

SavedConnection _saved(String dashboardUrl) {
  final uri = Uri.parse(dashboardUrl);
  final https = uri.scheme == 'https';
  return SavedConnection(
    id: 'prefix-${dashboardUrl.hashCode}',
    label: 'Prefixed',
    host: uri.host,
    port: uri.hasPort ? uri.port : (https ? 443 : 80),
    apiKey: '',
    useHttps: https,
    dashboardUrl: dashboardUrl,
    dashboardAuthMode: AuthMode.none,
  );
}

void main() {
  group('DashboardClient.lazy path prefix', () {
    test('REST and the kanban socket keep a saved prefix', () async {
      final requests = <Uri>[];
      final httpClient = MockClient((request) async {
        requests.add(request.url);
        if (request.url.path.endsWith('/api/plugins/kanban/board')) {
          return http.Response('{"columns":[]}', 200);
        }
        return http.Response(
          'window.__HERMES_SESSION_TOKEN__="synthetic";',
          200,
        );
      });
      final conn = _saved('https://h.example/prefix/');
      final dash = DashboardClient.lazy(conn, httpClientOverride: httpClient);
      addTearDown(dash.close);
      expect(dash.baseUrl, 'https://h.example:443/prefix');
      expect(dash.baseUrl, isNot(contains('?')));

      await dash.apiGet('plugins/kanban/board');
      expect(
        requests.map((uri) => uri.path),
        containsAll([
          '/prefix/',
          '/prefix/api/plugins/kanban/board',
        ]),
      );

      final socket = KanbanClient(conn, dashboardClient: dash).eventsUriForTest(
        since: 3,
        board: 'ops',
      );
      expect(socket.scheme, 'wss');
      expect(socket.host, 'h.example');
      expect(socket.path, '/prefix/api/plugins/kanban/events');
      expect(socket.queryParameters, {'since': '3', 'board': 'ops'});
    });

    test('every trailing slash of a saved prefix is trimmed (JDW R6)', () {
      final dash = DashboardClient.lazy(_saved('https://h.example/prefix///'));
      addTearDown(dash.close);
      expect(dash.baseUrl, 'https://h.example:443/prefix');
    });

    test('a root dashboard and a loopback prefix stay on that base', () {
      final root = DashboardClient.lazy(_saved('https://h.example/'));
      addTearDown(root.close);
      expect(root.baseUrl, 'https://h.example:443');
      expect(
        KanbanClient(_saved('https://h.example/'), dashboardClient: root)
            .eventsUriForTest()
            .path,
        '/api/plugins/kanban/events',
      );

      final loop = DashboardClient.lazy(
        _saved('http://127.0.0.1:9120/hermes'),
      );
      addTearDown(loop.close);
      expect(loop.baseUrl, 'http://127.0.0.1:9120/hermes');
      final socket = KanbanClient(
        _saved('http://127.0.0.1:9120/hermes'),
        dashboardClient: loop,
      ).eventsUriForTest();
      expect(socket.scheme, 'ws');
      expect(socket.port, 9120);
      expect(socket.path, '/hermes/api/plugins/kanban/events');
    });

    test('every trailing slash is trimmed from the saved prefix', () {
      final many = DashboardClient.lazy(_saved('https://h.example/prefix///'));
      addTearDown(many.close);
      expect(many.baseUrl, 'https://h.example:443/prefix');
      expect(
        KanbanClient(
          _saved('https://h.example/prefix///'),
          dashboardClient: many,
        ).eventsUriForTest().path,
        '/prefix/api/plugins/kanban/events',
      );

      final slashes = DashboardClient.lazy(_saved('https://h.example///'));
      addTearDown(slashes.close);
      expect(slashes.baseUrl, 'https://h.example:443');
      expect(
        KanbanClient(
          _saved('https://h.example///'),
          dashboardClient: slashes,
        ).eventsUriForTest().path,
        '/api/plugins/kanban/events',
      );
    });

    test('a query on the saved dashboard URL is not part of the base', () async {
      final requests = <Uri>[];
      final httpClient = MockClient((request) async {
        requests.add(request.url);
        return http.Response(
          'window.__HERMES_SESSION_TOKEN__="synthetic";',
          200,
        );
      });
      final conn = _saved('https://h.example/p?secret=x');
      final dash = DashboardClient.lazy(conn, httpClientOverride: httpClient);
      addTearDown(dash.close);
      expect(dash.baseUrl, 'https://h.example:443/p');
      try {
        await dash.apiGet('status');
      } catch (_) {}
      expect(requests, isNotEmpty);
      for (final uri in requests) {
        expect(uri.query, isEmpty);
        expect(uri.path, startsWith('/p'));
      }
      expect(
        KanbanClient(conn, dashboardClient: dash)
            .eventsUriForTest(board: 'b')
            .queryParameters,
        {'board': 'b'},
      );
    });
  });

  group('kanbanEventsUri (RTB path-prefix fix)', () {
    test('keeps the dashboard path prefix behind a reverse proxy', () {
      final uri = kanbanEventsUri(
          'https://h.example/prefix/', 'plugins/kanban', const {'since': '3'});
      expect(uri.toString(),
          'wss://h.example/prefix/api/plugins/kanban/events?since=3');
    });

    test('root dashboard URL is unchanged', () {
      final uri =
          kanbanEventsUri('https://h.example/', 'plugins/kanban', const {});
      expect(uri.scheme, 'wss');
      expect(uri.path, '/api/plugins/kanban/events');
    });

    test('http maps to ws and keeps the port', () {
      final uri = kanbanEventsUri(
          'http://127.0.0.1:9120', 'plugins/kanban', const {});
      expect(uri.scheme, 'ws');
      expect(uri.port, 9120);
      expect(uri.path, '/api/plugins/kanban/events');
    });

    test('query parameters of the dashboard URL are not leaked', () {
      final uri = kanbanEventsUri(
          'https://h.example/p?secret=x', 'plugins/kanban', const {'board': 'b'});
      expect(uri.queryParameters, {'board': 'b'});
      expect(uri.path, '/p/api/plugins/kanban/events');
    });
  });
}
