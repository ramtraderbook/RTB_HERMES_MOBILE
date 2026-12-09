import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/tui_gateway_client.dart';

class TicketDashboard extends DashboardClient {
  TicketDashboard() : super(host: '127.0.0.1', port: 1, manualToken: 'unused');
  @override
  Future<DashboardWebSocketAuth> webSocketAuth() async =>
      const DashboardWebSocketAuth(queryName: 'ticket', credential: 'test');
}

void main() {
  for (final supported in [true, false]) {
    test('inbox RPC ${supported ? 'round trip' : 'unsupported cache'}', () async {
      final requests = <Map<String, dynamic>>[];
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) async {
        final socket = await WebSocketTransformer.upgrade(request);
        socket.add(jsonEncode({'jsonrpc': '2.0', 'method': 'event', 'params': {'type': 'gateway.ready', 'payload': <String, dynamic>{}}}));
        await for (final raw in socket) {
          final frame = jsonDecode(raw as String) as Map<String, dynamic>;
          if (frame['id'] == null) continue;
          final method = frame['method'];
          if (method == 'inbox.list' || method == 'inbox.read') requests.add(frame);
          Object response = <String, Object>{};
          if (method == 'inbox.list') {
            response = {'items': [{'session_id': 's', 'job_id': 'j', 'job_name': 'Daily', 'delivered_at': 1735689600, 'preview': 'Done', 'unread': true, 'running': false}], 'unread_count': 1};
          } else if (method == 'inbox.read') {
            response = {'session_id': 's', 'unread': false};
          }
          socket.add(jsonEncode({'jsonrpc': '2.0', 'id': frame['id'], if (!supported && method == 'inbox.list') 'error': {'code': -32601, 'message': 'Method not found'} else 'result': response}));
        }
      });
      final client = TuiGatewayClient(SavedConnection(id: 'test', label: 'test', host: '127.0.0.1', port: 8642, apiKey: 'unused', dashboardUrl: 'http://127.0.0.1:${server.port}'), dashboard: TicketDashboard());
      addTearDown(client.close);
      final items = await client.listInbox(profile: 'work', limit: 200);
      if (supported) {
        expect(items!.single.sessionId, 's');
        expect(items.single.unread, isTrue);
        expect(items.single.deliveredAt, DateTime.utc(2025));
        await client.readInbox('s', profile: 'work');
        expect(requests.map((frame) => frame['method']), ['inbox.list', 'inbox.read']);
        expect(requests.first['params'], {'profile': 'work', 'limit': 200});
        expect(requests.last['params'], {'profile': 'work', 'session_id': 's', 'read': true});
        expect((await client.listInbox(profile: 'work'))!.single.sessionId, 's');
        expect(requests.last['params'], {'profile': 'work'});
      } else {
        expect(items, isNull);
        expect(await client.listInbox(profile: 'work'), isNull);
        expect(requests, hasLength(1));
      }
    });
  }
}
