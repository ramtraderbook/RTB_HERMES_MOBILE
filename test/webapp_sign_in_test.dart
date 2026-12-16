import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';

class _Hermes {
  _Hermes(this.server, {
    required this.webapp,
    required this.bindSession,
    required this.secureCookies,
  });

  final HttpServer server;
  final bool webapp;
  final bool bindSession;
  final bool secureCookies;
  final requests = <(String, String, bool)>[];
  final rawCookies = <String?>[];
  var _issuedTicket = false;
  var _generation = 0;
  var expireAccess = false;
  var refreshes = 0;
  Uri? redirectTo;

  Uri get uri => Uri.parse('http://127.0.0.1:${server.port}');
  late final _suffix = webapp ? '_${_gatewayDigest()}' : '';

  static String _gatewayDigest() {
    final random = Random.secure();
    final home = '/fake/gateway/${List.generate(4, (_) => random.nextInt(1 << 30)).join('-')}';
    return sha256.convert(utf8.encode(home)).toString().substring(0, 16);
  }

  String _name(String bare) => '${secureCookies ? '__Host-' : ''}$bare$_suffix';
  String get _access => _name('hermes_session_at');
  String get _binding => _name('hermes_webapp_signin');

  Map<String, String> get _session => {
    _access: _generation == 0 ? 'access' : 'rotated-access',
    _name('hermes_session_rt'): _generation == 0 ? 'refresh' : 'rotated-refresh',
    _name('hermes_session_provider'): _generation == 0 ? 'basic' : 'fixture-provider',
    if (webapp && bindSession)
      _binding: Hmac(sha256, utf8.encode('fixture-browser-$_generation'))
          .convert(utf8.encode('webapp-sign-in')).toString(),
  };

  void _setSession(HttpResponse response) {
    for (final entry in _session.entries) {
      // The app parses Set-Cookie itself. Exercise the HTTPS wire format over
      // loopback HTTP so the test does not need certificates or a fixed port.
      response.cookies.add(Cookie(entry.key, entry.value)
        ..path = '/'
        ..httpOnly = true
        ..secure = secureCookies
        ..maxAge = entry.key == _access ? 60 : 30 * 24 * 60 * 60
        ..sameSite = SameSite.lax);
    }
  }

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
    rawCookies.add(cookie);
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
        _setSession(response);
        status = HttpStatus.ok;
        body = {'ok': true, 'next': '/'};
      case ('GET', '/api/redirect'):
        requests.add((request.method, path, cookie == _cookieHeader));
        final target = redirectTo;
        if (target != null && cookie == _cookieHeader) {
          response.headers.set(HttpHeaders.locationHeader, target.toString());
          status = HttpStatus.found;
        }
      case ('GET', '/api/auth/me'):
      case ('POST', '/api/auth/ws-ticket'):
        final ticket = path.endsWith('ws-ticket');
        requests.add((request.method, path, cookie == _cookieHeader &&
            authorization == null && contentType == 'application/json' &&
            (webapp ? (!ticket || origin == uri.origin) : origin == null)));
        final cookies = {for (final entry in request.cookies) entry.name: entry.value};
        if (webapp && ticket && cookies[_access] != null && origin != uri.origin) {
          status = HttpStatus.forbidden;
        } else if (cookie != _cookieHeader || (webapp && cookies[_binding] == null)) {
          status = HttpStatus.unauthorized;
          body = {'error': 'unauthenticated', 'detail': 'Unauthorized',
            'reason': cookies[_access] == null ? 'no_cookie' : 'signed_out',
            'login_url': '/login'};
        } else {
          if (expireAccess && _generation == 0) {
            // Middleware refreshes an expired AT during the protected request
            // and returns the new cookies with the normal successful response.
            _generation++;
            refreshes++;
            _setSession(response);
          }
          status = HttpStatus.ok;
          _issuedTicket = ticket;
          body = ticket ? {'ticket': 'one-use', 'ttl_seconds': 30} :
              {'user_id': 'fixture', 'email': '', 'display_name': 'Fixture',
                'org_id': '', 'provider': _session[_name('hermes_session_provider')]!,
                'expires_at': 0};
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

  String get _cookieHeader =>
      _session.entries.map((entry) => '${entry.key}=${entry.value}').join('; ');
}

Future<_Hermes> _serve({
  bool webapp = true,
  bool binding = true,
  bool secureCookies = false,
}) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  addTearDown(() => server.close(force: true));
  final fixture = _Hermes(server,
    webapp: webapp, bindSession: binding, secureCookies: secureCookies);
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

  test('Webapp accepts __Host- cookies with an undisclosed gateway digest', () async {
    final fixture = await _serve(secureCookies: true);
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

  test('Webapp refresh replaces cookies for later GET and WS ticket POST', () async {
    final fixture = await _serve(secureCookies: true);
    final client = fixture.client();
    expect((await client.apiGet('auth/me'))['provider'], 'basic');
    final initial = fixture._cookieHeader;
    fixture.expireAccess = true;
    expect((await client.apiGet('auth/me'))['provider'], 'fixture-provider');
    // The real binding is normally renewed with the same value. The fake
    // changes it as well so this test detects a failure to ingest its header.
    final rotated = fixture._cookieHeader;
    expect(rotated, isNot(initial));
    expect((await client.apiGet('auth/me'))['provider'], 'fixture-provider');
    await _openSocket(fixture, client);
    expect(fixture.refreshes, 1);
    expect(fixture.requests, [
      ('POST', '/auth/password-login', true),
      ('GET', '/api/auth/me', true),
      ('GET', '/api/auth/me', true),
      ('GET', '/api/auth/me', true),
      ('POST', '/api/auth/ws-ticket', true),
      ('GET', '/api/ws', true),
    ]);
    expect(fixture.rawCookies, [null, initial, initial, rotated, rotated, null]);
  });

  test('Webapp cookies never reach a Dashboard origin on another port', () async {
    final webapp = await _serve(secureCookies: true);
    final dashboard = await _serve(webapp: false);
    webapp.redirectTo = dashboard.uri.resolve('/api/auth/me');
    final client = webapp.client();
    expect((await client.apiGet('auth/me'))['user_id'], 'fixture');
    await expectLater(client.apiGet('redirect'), throwsA(
      isA<DashboardHttpException>().having((error) => error.statusCode, 'status', 302),
    ));
    expect(dashboard.requests, isEmpty);
    expect((await dashboard.client().apiGet('auth/me'))['user_id'], 'fixture');
    expect(dashboard.requests, [
      ('POST', '/auth/password-login', true),
      ('GET', '/api/auth/me', true),
    ]);
    expect(dashboard.rawCookies, [null, dashboard._cookieHeader]);
    expect(webapp.requests, [
      ('POST', '/auth/password-login', true),
      ('GET', '/api/auth/me', true),
      ('GET', '/api/redirect', true),
    ]);
  });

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
