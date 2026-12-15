import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Synthetic host: Dashboard side (`/`, ws-ticket, `/api/ws`) plus a count of
/// every HTTP path and JSON-RPC method. Any other path is a REST call the
/// chat must not make: recorded in [restHits], answered 503.
final class FakeHermes {
  FakeHermes._(
    this.server,
    this.rootStatus,
    this.dropOnResume,
    this.sessionTokenInHtml,
    this.cookieLogin,
  );

  final HttpServer server;
  final int? rootStatus;
  final bool dropOnResume;
  final bool sessionTokenInHtml;
  final bool cookieLogin;
  final paths = <String>[];
  final wsTicketCookies = <String?>[];
  int passwordLogins = 0;
  final frames = <Map<String, dynamic>>[];
  final sockets = <WebSocket>[];
  final results = <String, Map<String, dynamic>>{};
  final events = <String, Map<String, dynamic>>{}; // pushed after a reply
  final errors = <String, int>{};
  final lostOnce = <String>{}; // reply swallowed once

  int get port => server.port;
  Iterable<String> get restHits => paths.where(
    (p) => !{
      '/',
      '/auth/password-login',
      '/api/auth/ws-ticket',
      '/api/ws',
    }.contains(p),
  );
  Iterable<Map<String, dynamic>> rpc(String method) =>
      frames.where((f) => f['method'] == method);

  static Future<FakeHermes> start({
    int? rootStatus,
    bool dropOnResume = false,
    bool sessionTokenInHtml = true,
    bool cookieLogin = false,
  }) async {
    final hermes = FakeHermes._(
      await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
      rootStatus,
      dropOnResume,
      sessionTokenInHtml,
      cookieLogin,
    );
    hermes.server.listen(hermes._serve);
    return hermes;
  }

  Future<void> _serve(HttpRequest request) async {
    final path = request.uri.path;
    paths.add(path);
    final res = request.response;
    if (path == '/api/ws') {
      return _socket(await WebSocketTransformer.upgrade(request));
    }
    if (path == '/') {
      if (rootStatus != null) {
        res.statusCode = rootStatus!;
      } else if (sessionTokenInHtml) {
        res.write('window.__HERMES_SESSION_TOKEN__="fixture-token";');
      } else {
        // Hermes 1.0.4 Dashboard/Webapp index: no session token in HTML.
        res.write(
          '<html><head><script>'
          'window.__HERMES_BASE_PATH__="";'
          'window.__HERMES_AUTH_REQUIRED__=false;'
          '</script></head><body></body></html>',
        );
      }
    } else if (path == '/auth/password-login') {
      if (!cookieLogin) {
        res.statusCode = 503;
      } else {
        passwordLogins++;
        res.headers.add(
          'set-cookie',
          'hermes_session_at=fixture-cookie; Path=/; HttpOnly',
        );
        res.write(jsonEncode({'ok': true}));
      }
    } else if (path == '/api/auth/ws-ticket') {
      final cookie = request.headers.value('cookie');
      wsTicketCookies.add(cookie);
      if (cookieLogin &&
          !(cookie?.contains('hermes_session_at=fixture-cookie') ?? false)) {
        res.statusCode = 401;
        res.write(jsonEncode({'detail': 'Unauthorized'}));
      } else {
        res.write(jsonEncode({'ticket': 'fixture-ticket'}));
      }
    } else {
      res.statusCode = 503;
    }
    await res.close();
  }

  static const _defaults = <String, Map<String, dynamic>>{
    'session.resume': {
      'session_id': 'runtime-fixture',
      'stored_session_id': 'stored-fixture',
      'status': 'idle',
      'running': false,
    },
    'session.active_list': {'sessions': <Object>[]},
    'gateway.capabilities': {'per_session_exclusive_submit': true},
    'client.capabilities': {'server_requests': <Object>[]},
    'prompt.submit': {'status': 'accepted'},
    'approval.respond': {'resolved': 1},
  };

  Future<void> _socket(WebSocket socket) async {
    sockets.add(socket);
    void send(Object message) => socket.add(
      jsonEncode({'jsonrpc': '2.0', ...(message as Map<String, dynamic>)}),
    );
    void event(Map<String, dynamic> params) =>
        send({'method': 'event', 'params': params});
    event({
      'type': 'gateway.ready',
      'payload': {'heartbeat': false},
    });
    await for (final raw in socket) {
      final frame = jsonDecode(raw as String) as Map<String, dynamic>;
      frames.add(frame);
      final method = frame['method'] as String;
      if (dropOnResume && method == 'session.resume') return socket.close();
      if (lostOnce.remove(method)) continue;
      final code = errors[method];
      send({
        'id': frame['id'],
        if (code != null)
          'error': {'code': code, 'message': 'fixture'}
        else
          'result': results[method] ?? _defaults[method] ?? <String, dynamic>{},
      });
      final pushed = events[method];
      if (pushed != null) event({'session_id': 'runtime-fixture', ...pushed});
    }
  }

  Future<void> close() async {
    for (final socket in sockets) {
      await socket.close();
    }
    await server.close(force: true);
  }
}
