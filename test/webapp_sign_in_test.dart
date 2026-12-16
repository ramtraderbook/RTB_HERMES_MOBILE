import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';

const _suffix = '_0123456789abcdef';
const _binding = 'hermes_webapp_signin$_suffix';

class _Hermes {
  _Hermes(this.server, {this.webapp = true, this.bindSession = true});

  final HttpServer server;
  final bool webapp;
  final bool bindSession;
  final requests = <(String, String, bool)>[];
  var _issuedTicket = false;

  Uri get uri => Uri.parse('http://127.0.0.1:${server.port}');
  String get suffix => webapp ? _suffix : '';

  DashboardClient client() {
    final client = DashboardClient(
      host: uri.host,
      port: uri.port,
      useHttps: false,
      basicUser: 'fixture-user',
      basicPass: 'fixture-password',
    );
    addTearDown(client.close);
    return client;
  }

  Future<void> handle(HttpRequest request) async {
    final path = request.uri.path;
    final response = request.response;
    response.headers.contentType = ContentType.json;
    final cookie = request.headers.value(HttpHeaders.cookieHeader);
    final contentType = request.headers.value(HttpHeaders.contentTypeHeader);
    final origin = request.headers.value('origin');
    final authorization = request.headers.value(HttpHeaders.authorizationHeader);
    final session = 'hermes_session_at$suffix=access; '
        'hermes_session_rt$suffix=refresh; hermes_session_provider$suffix=basic';
    var status = HttpStatus.notFound;
    var body = <String, Object>{};
    switch ((request.method, path)) {
      case ('POST', '/auth/password-login'):
        final login = jsonDecode(await utf8.decoder.bind(request).join()) as Map;
        expect(login['provider'] == 'basic' &&
            login['username'] == 'fixture-user' &&
            login['password'] == 'fixture-password', isTrue);
        requests.add((request.method, path, cookie == null && origin == null &&
            authorization == null && contentType == 'application/json'));
        for (final (name, value) in [
          ('hermes_session_at$suffix', 'access'),
          ('hermes_session_rt$suffix', 'refresh'),
          ('hermes_session_provider$suffix', 'basic'),
          if (webapp && bindSession) (_binding, 'binding'),
        ]) {
          response.cookies.add(Cookie(name, value)
            ..path = '/'
            ..httpOnly = true
            ..sameSite = SameSite.lax);
        }
        status = HttpStatus.ok;
        body = {'ok': true, 'next': '/'};
      case ('GET', '/api/auth/me'):
      case ('POST', '/api/auth/ws-ticket'):
        final ticket = path.endsWith('ws-ticket');
        final expectedCookie = '$session${webapp && bindSession ? '; $_binding=binding' : ''}';
        requests.add((request.method, path, cookie == expectedCookie &&
            authorization == null && contentType == 'application/json' &&
            (webapp ? (!ticket || origin == uri.origin) : origin == null)));
        final cookies = {for (final entry in request.cookies) entry.name: entry.value};
        if (webapp && ticket && cookies['hermes_session_at$suffix'] != null && origin != uri.origin) {
          status = HttpStatus.forbidden;
        } else if (cookies['hermes_session_at$suffix'] != 'access' ||
            (webapp && cookies[_binding] != 'binding')) {
          status = HttpStatus.unauthorized;
          body = {'error': 'unauthenticated', 'detail': 'Unauthorized',
            'reason': cookies['hermes_session_at$suffix'] == null ? 'no_cookie' : 'signed_out',
            'login_url': '/login'};
        } else {
          status = HttpStatus.ok;
          _issuedTicket = ticket;
          body = ticket ? {'ticket': 'one-use', 'ttl_seconds': 30} :
              {'user_id': 'fixture', 'email': '', 'display_name': 'Fixture',
                'org_id': '', 'provider': 'basic', 'expires_at': 0};
        }
      case ('GET', '/api/ws'):
        final accepted = _issuedTicket && request.uri.queryParameters['ticket'] == 'one-use';
        requests.add((request.method, path, cookie == null && (webapp
          ? authorization == null
          : authorization == 'Basic ${base64Encode(utf8.encode('fixture-user:fixture-password'))}')));
        if (accepted) {
          _issuedTicket = false;
          final socket = await WebSocketTransformer.upgrade(request);
          await socket.close();
          return;
        }
        status = HttpStatus.forbidden;
    }
    response
      ..statusCode = status
      ..write(jsonEncode(body));
    await response.close();
  }
}

Future<_Hermes> _serve({bool webapp = true, bool binding = true}) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  addTearDown(() => server.close(force: true));
  final fixture = _Hermes(server, webapp: webapp, bindSession: binding);
  server.listen(fixture.handle);
  return fixture;
}

Future<void> _openSocket(_Hermes server, DashboardClient client) async {
  final auth = await client.webSocketAuth();
  final uri = server.uri.replace(scheme: 'ws', path: '/api/ws',
      queryParameters: {auth.queryName: auth.credential});
  final socket = await WebSocket.connect(uri.toString(), headers: auth.headers);
  await socket.drain<void>();
}

void main() {
  setUp(DashboardClient.resetSharedPasswordSessionsForTesting);

  for (final webapp in [true, false]) {
    test(webapp ? 'Webapp password cookie proves access and mints a WS ticket' :
        'Dashboard password path retains its existing auth headers', () async {
      final fixture = await _serve(webapp: webapp);
      final client = fixture.client();
      expect((await client.apiGet('auth/me'))['user_id'], 'fixture');
      await _openSocket(fixture, client);
      expect(fixture.requests, [
        ('POST', '/auth/password-login', true),
        ('GET', '/api/auth/me', true),
        ('POST', '/api/auth/ws-ticket', true),
        ('GET', '/api/ws', true),
      ]);
    });
  }

  test('missing Webapp binding yields signed_out 401 and never borrows from another port', () async {
    final bound = await _serve();
    expect((await bound.client().apiGet('auth/me'))['user_id'], 'fixture');
    final unbound = await _serve(binding: false);
    await expectLater(unbound.client().apiGet('auth/me'), throwsA(
      isA<DashboardHttpException>()
          .having((error) => error.statusCode, 'status', 401)
          .having((error) => jsonDecode(error.body)['reason'], 'reason', 'signed_out'),
    ));
    expect(unbound.requests, [
      ('POST', '/auth/password-login', true),
      ('GET', '/api/auth/me', true),
      ('POST', '/auth/password-login', true),
      ('GET', '/api/auth/me', true),
    ]);
  });
}
