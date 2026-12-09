import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/capabilities/capabilities_adapters.dart';
import 'package:hermes_android/core/capabilities/capabilities_repository.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test('MCP OAuth encodes the complete slash-containing server name', () async {
    final requests = <http.Request>[];
    final dashboard = DashboardClient(host: 'hermes.local', useHttps: true, manualToken: 'token', httpClientOverride: MockClient((request) async {
      requests.add(request);
      return http.Response(jsonEncode({'ok': true, 'flow_id': 'flow', 'status': 'pending'}), 200);
    }));
    addTearDown(dashboard.close);
    final repo = CapabilitiesRepository(rest: DashboardCapabilitiesRest(dashboard), profile: 'work');
    await repo.startMcpOAuth('team/server');
    expect(requests, hasLength(1));
    expect(requests.single.method, 'POST');
    expect(requests.single.url.toString(), contains('/api/mcp/servers/team%2Fserver/auth?profile=work'));
  });
}
