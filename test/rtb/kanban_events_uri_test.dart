import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/kanban_client.dart';

void main() {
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
