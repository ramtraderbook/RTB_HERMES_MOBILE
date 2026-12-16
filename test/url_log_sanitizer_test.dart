import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_diagnostics.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/release_log.dart';
import 'package:hermes_android/core/services/tui_gateway_client.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'support/test_api_client.dart';

void main() {
  late List<String?> lines;
  setUp(() {
    lines = [];
    final original = debugPrint;
    addTearDown(() => debugPrint = original);
    debugPrint = (message, {wrapWidth}) => lines.add(message);
    installReleaseLogRedaction(release: false);
  });

  for (final name in [
    'ticket',
    'token',
    'access_token',
    'refresh_token',
    'session_token',
    'api_key',
    'key',
    'password',
    'code',
    'client_secret',
    'secret',
    'auth_token',
    'id_token',
    'oauth_token',
    'apikey',
    'sig',
    'signature',
    'x-amz-signature',
  ]) {
    test('redacts $name without changing the address', () {
      debugPrint('request https://example.test/a?$name=sample');
      expect(lines, ['request https://example.test/a?$name=***']);
    });

    test('redacts $name in a fragment without changing state', () {
      debugPrint('redirect https://example.test/a#$name=sample&state=keep');
      expect(lines, ['redirect https://example.test/a#$name=***&state=keep']);
    });
  }

  for (final name in ['ticket', 'token', 'access_token']) {
    test('redacts $name in a hash-router query without changing the route', () {
      debugPrint('redirect https://host/#/chat?$name=sample&x=1');
      expect(lines, ['redirect https://host/#/chat?$name=***&x=1']);
    });
  }

  test('redacts credentials after a second fragment delimiter', () {
    debugPrint('redirect https://host/#/chat?view=1#token=sample');
    expect(lines, ['redirect https://host/#/chat?view=1#token=***']);
  });

  test('decodes fragment keys for matching without rewriting them', () {
    debugPrint('https://host/#/chat?%74OkEn=sample#%61ccess_token=next');
    expect(lines, ['https://host/#/chat?%74OkEn=***#%61ccess_token=***']);
  });

  test('keeps routes and non-credential pairs between fragment queries', () {
    debugPrint('/chat?view=all#ticket=first?/details?view=1&token=last#tail');
    expect(lines, ['/chat?view=all#ticket=***?/details?view=1&token=***#tail']);
  });

  test('treats semicolons as delimiters only in the fragment', () {
    debugPrint('/chat?view=a;token=label#/view;state=keep;TOKEN=sample;tab=1');
    expect(lines, ['/chat?view=a;token=label#/view;state=keep;TOKEN=***;tab=1']);
  });

  test('preserves fragments, ordering and non-secret query parameters', () {
    debugPrint(
      '/v1/ws?TiCkEt=a%26b%3Dc%23d&limit=5&%61ccess_token=a+b&'
      'ticket=again&format=raw#view?ticket=fragment',
    );
    expect(lines, [
      '/v1/ws?TiCkEt=***&limit=5&%61ccess_token=***&'
          'ticket=***&format=raw#view?ticket=***',
    ]);
  });

  test('redacts query and fragment credentials in the same URL', () {
    debugPrint(
      '/callback?code=query&limit=5#state=keep&ACCESS_TOKEN=a%26b%23c&'
      '%69d_token=another&access_token=last',
    );
    expect(lines, [
      '/callback?code=***&limit=5#state=keep&ACCESS_TOKEN=***&'
          '%69d_token=***&access_token=***',
    ]);
  });

  test('plain fragments and paths without credentials are unchanged', () {
    debugPrint('see https://example.test/a#section or /a#state=keep');
    debugPrint('https://example.test/path&token=filename#view?tab=section');
    expect(lines, [
      'see https://example.test/a#section or /a#state=keep',
      'https://example.test/path&token=filename#view?tab=section',
    ]);
  });

  test('release still hides full URLs and masks relative URL queries', () {
    installReleaseLogRedaction(release: true);
    debugPrint(
      'see https://example.test/x?token=sample or /x?ticket=sample#code=sample',
    );
    expect(lines, ['see <url> or /x?ticket=***#code=***']);
  });

  test('REST failure logs keep the URL but omit its credentials', () async {
    final api = testApiClient(
      baseUrl: 'http://127.0.0.1:9119',
      httpClient: MockClient((request) async {
        expect(request.url.path, '/api/status');
        throw http.ClientException(
          'unavailable',
          request.url.replace(query: 'access_token=rest-secret&check=ready'),
        );
      }),
    );
    addTearDown(api.close);

    expect(await api.healthReachable(), isFalse);
    expect(
      lines,
      contains(
        '[connection] excepción silenciada (se asume false): ClientException: '
        'unavailable, uri=http://127.0.0.1:9119/api/status?access_token=***&check=ready',
      ),
    );
    expect(lines.join('\n'), isNot(contains('rest-secret')));
  });

  test('a refused WebSocket upgrade never logs the dial ticket', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final received = <Uri>[];
    server.listen((request) async {
      received.add(request.uri);
      request.response.statusCode = HttpStatus.badRequest;
      await request.response.close();
    });
    final client = TuiGatewayClient(
      SavedConnection(
        id: 'test',
        label: 'Test',
        host: '127.0.0.1',
        port: 8642,
        apiKey: 'unused',
        dashboardUrl: 'http://127.0.0.1:${server.port}',
      ),
      dashboard: _TicketDashboard(),
      heartbeatInterval: Duration.zero,
    );
    addTearDown(client.close);

    await expectLater(client.connect(), throwsException);
    expect(received.single.toString(), '/api/ws?ticket=ws-secret');
    expect(
      lines,
      contains(startsWith('[tui-gateway] WebSocket connection failed ')),
    );
    expect(lines.join('\n'), isNot(contains('ws-secret')));
  });

  test(
    'connection diagnostics do not retain credentials in error details',
    () async {
      final diagnostics = ConnectionDiagnostics(
        httpClient: MockClient((request) async {
          throw http.ClientException(
            'unavailable',
            request.url.replace(query: 'token=probe-secret&check=ready'),
          );
        }),
      );
      addTearDown(diagnostics.close);
      final results = await diagnostics.probeDashboard(
        SavedConnection(
          id: 'test',
          label: 'Test',
          host: '127.0.0.1',
          port: 8642,
          apiKey: 'unused',
          dashboardUrl: 'http://127.0.0.1:9119',
        ),
        const DashboardSecrets(),
      );
      expect(results.single.status, ProbeStatus.error);
      expect(
        results.single.detail,
        'ClientException: unavailable, '
        'uri=http://127.0.0.1:9119/api/health?token=***&check=ready',
      );
    },
  );
}

final class _TicketDashboard extends DashboardClient {
  _TicketDashboard() : super(host: '127.0.0.1', port: 1, manualToken: 'unused');

  @override
  Future<DashboardWebSocketAuth> webSocketAuth() async =>
      const DashboardWebSocketAuth(queryName: 'ticket', credential: 'ws-secret');
}
