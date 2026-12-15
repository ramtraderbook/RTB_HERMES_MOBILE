import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/utils/api_error.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

// What a gateway-hosted Dashboard (Hermes 0.22.3+) serves at `GET /`: the SPA
// bootstrap script without `__HERMES_SESSION_TOKEN__`.
const _withheldIndex =
    '<html><head><script>'
    'window.__HERMES_DASHBOARD_EMBEDDED_CHAT__=true;'
    'window.__HERMES_BASE_PATH__="";'
    'window.__HERMES_AUTH_REQUIRED__=false;'
    '</script></head><body></body></html>';

DashboardClient _client(List<String> requests, String indexBody) {
  DashboardClient.resetSharedPasswordSessionsForTesting();
  final client = DashboardClient(
    host: 'withheld.local',
    useHttps: true,
    port: 9119,
    httpClientOverride: MockClient((request) async {
      requests.add('${request.method} ${request.url.path}');
      if (request.url.path == '/') {
        return http.Response(indexBody, 200);
      }
      return http.Response('{}', 200);
    }),
  );
  addTearDown(client.close);
  return client;
}

void main() {
  setUp(DashboardClient.resetSharedPasswordSessionsForTesting);

  test(
    'a Hermes 1.0.4 Dashboard page without the page token is not an error: '
    'the request is sent without a token instead of failing the scrape',
    () async {
      final requests = <String>[];
      final headers = <Map<String, String>>[];
      final client = DashboardClient(
        host: 'withheld.local',
        useHttps: true,
        port: 9119,
        httpClientOverride: MockClient((request) async {
          requests.add('${request.method} ${request.url.path}');
          headers.add(request.headers);
          if (request.url.path == '/') {
            return http.Response(_withheldIndex, 200);
          }
          return http.Response('{}', 200);
        }),
      );
      addTearDown(client.close);

      final result = await client.apiGet('sessions');

      expect(result, isEmpty);
      expect(requests, ['GET /', 'GET /api/sessions']);
      expect(headers.last['X-Hermes-Session-Token'], isNull);
    },
  );

  test(
    'without a page token the ws-ticket is still requested once, with no '
    'retry or failed scrape',
    () async {
      final requests = <String>[];
      final client = DashboardClient(
        host: 'withheld.local',
        useHttps: true,
        port: 9119,
        httpClientOverride: MockClient((request) async {
          requests.add('${request.method} ${request.url.path}');
          if (request.url.path == '/') {
            return http.Response(_withheldIndex, 200);
          }
          if (request.url.path == '/api/auth/ws-ticket') {
            return http.Response(
              '{"ticket":"fixture-ticket"}',
              200,
              headers: const {'content-type': 'application/json'},
            );
          }
          return http.Response('{}', 200);
        }),
      );
      addTearDown(client.close);

      final auth = await client.webSocketAuth();

      expect(auth.queryName, 'ticket');
      expect(auth.credential, 'fixture-ticket');
      expect(requests, ['GET /', 'POST /api/auth/ws-ticket']);
    },
  );

  test(
    'password login uses cookie auth and ws-ticket without scraping the page',
    () async {
      final requests = <String>[];
      final client = DashboardClient(
        host: 'withheld.local',
        useHttps: true,
        port: 9119,
        basicUser: 'admin',
        basicPass: 'secret',
        httpClientOverride: MockClient((request) async {
          requests.add('${request.method} ${request.url.path}');
          if (request.url.path == '/auth/password-login') {
            return http.Response(
              '{"ok":true}',
              200,
              headers: const {
                'set-cookie': 'hermes_session_at=fixture-cookie; Path=/',
              },
            );
          }
          if (request.url.path == '/api/auth/ws-ticket') {
            expect(request.headers['cookie'], contains('fixture-cookie'));
            return http.Response(
              '{"ticket":"fixture-ticket"}',
              200,
              headers: const {'content-type': 'application/json'},
            );
          }
          fail('unexpected request ${request.url.path}');
        }),
      );
      addTearDown(client.close);

      final auth = await client.webSocketAuth();

      expect(auth.queryName, 'ticket');
      expect(auth.credential, 'fixture-ticket');
      expect(requests, [
        'POST /auth/password-login',
        'POST /api/auth/ws-ticket',
      ]);
    },
  );

  test('the withheld case is localized in every shipped language', () {
    const error = DashboardAuthException(
      DashboardAuthFailureCode.sessionTokenWithheld,
    );
    for (final locale in Strings.supportedLocales) {
      final strings = lookupStrings(locale);
      final message = localizedApiError(strings, error);
      expect(message, isNotEmpty, reason: '$locale');
      expect(
        message,
        isNot(strings.dashboardAuthLoginRequired),
        reason: '$locale must not reuse the sign-in message',
      );
    }
  });

  test('an unrelated page keeps the generic not-a-Dashboard error', () async {
    final client = _client(<String>[], '<html><body>hello</body></html>');
    await expectLater(
      client.apiGet('sessions'),
      throwsA(
        isA<Exception>().having(
          (error) => error.toString(),
          'message',
          contains('Dashboard session token not found'),
        ),
      ),
    );
  });

  test('a page that publishes the token is read exactly as before', () async {
    final requests = <String>[];
    final client = _client(
      requests,
      '<script>window.__HERMES_SESSION_TOKEN__="t0k";'
      'window.__HERMES_AUTH_REQUIRED__=false;</script>',
    );
    final result = await client.apiGet('sessions');
    expect(result, isEmpty);
    expect(requests, ['GET /', 'GET /api/sessions']);
  });
}
