import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/tui_gateway_client.dart';

class _Dashboard extends DashboardClient {
  _Dashboard() : super(host: '127.0.0.1', port: 1, manualToken: 'unused');
  int calls = 0;
  @override
  Future<DashboardWebSocketAuth> webSocketAuth() async {
    calls++;
    return const DashboardWebSocketAuth(
      queryName: 'ticket',
      credential: 'fixture-ticket',
    );
  }
}

void main() {
  for (final address in [
    '//8.8.8.8:8642',
    'http://192.168.1.5:9119',
    'https://example.com:9119',
    'http://127.0.0.1:9119',
  ]) {
    test('gateway dial policy for $address', () async {
      final dashboard = _Dashboard();
      final calls = <Uri>[];
      final headers = <Map<String, dynamic>>[];
      final connection = SavedConnection(
        id: 'fixture',
        label: 'fixture',
        host: '127.0.0.1',
        port: 8642,
        apiKey: '',
        dashboardUrl: address,
      );
      final client = TuiGatewayClient(
        connection,
        dashboard: dashboard,
        channelFactory: (uri, h) {
          calls.add(uri);
          headers.add(h);
          throw StateError('recorded dial');
        },
      );
      addTearDown(client.close);
      addTearDown(dashboard.close);
      await expectLater(client.connect(), throwsA(anything));
      if (address.startsWith('//') || address.contains('192.168.1.5')) {
        expect(calls, isEmpty);
        expect(headers, isEmpty);
        expect(dashboard.calls, 0);
      } else {
        expect(calls, hasLength(1));
        expect(
          calls.single.scheme,
          address.startsWith('https:') ? 'wss' : 'ws',
        );
        expect(
          calls.single.host,
          address.startsWith('https:') ? 'example.com' : '127.0.0.1',
        );
        expect(calls.single.queryParameters['ticket'], 'fixture-ticket');
      }
    });
  }
}
