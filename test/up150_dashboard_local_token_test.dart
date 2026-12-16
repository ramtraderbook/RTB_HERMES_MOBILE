// SPDX-License-Identifier: GPL-3.0-only
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  group('standalone loopback Dashboard (auth_required: false)', () {
    // Hermes 0.23.x standalone, not migrated: the page carries the session
    // token, REST accepts it, and `POST /api/auth/ws-ticket` answers 401
    // because no OAuth session exists (`_require_session`). Desktop reads
    // the mode from the public `/api/status.auth_required` and sends
    // `?token=`; the ticket is only for gated (OAuth/cookie) Dashboards.
    DashboardClient loopback({
      required Object? statusBody,
      int statusCode = 200,
      Object? meBody = const {'provider': 'loopback', 'user_id': 'local'},
      int meCode = 200,
      required List<http.BaseRequest> seen,
    }) {
      final client = DashboardClient(
        host: '127.0.0.1',
        manualToken: 'loopback-page-token',
        httpClientOverride: MockClient((request) async {
          seen.add(request);
          switch (request.url.path) {
            case '/api/auth/ws-ticket':
              return http.Response('Unauthorized', 401);
            case '/api/status':
              return http.Response(jsonEncode(statusBody), statusCode);
            case '/api/auth/me':
              return http.Response(jsonEncode(meBody), meCode);
          }
          return http.Response('{}', 404);
        }),
      );
      addTearDown(client.close);
      return client;
    }

    test('401 on the ticket + public auth_required:false + loopback '
        'identity uses the verified page token, without leaking it', () async {
      final seen = <http.BaseRequest>[];
      final client = loopback(statusBody: {'auth_required': false}, seen: seen);

      final auth = await client.webSocketAuth();

      expect(auth.queryName, 'token');
      expect(auth.credential, 'loopback-page-token');
      final status = seen.where((r) => r.url.path == '/api/status').single;
      expect(
        status.headers.values.any((v) => v.contains('loopback-page-token')),
        isFalse,
        reason: 'the public probe carries no credential',
      );
      expect(status.url.host, '127.0.0.1');
      expect(seen.every((r) => r.url.host == '127.0.0.1'), isTrue);
    });

    test('a gated Dashboard (auth_required:true) never falls back', () async {
      final client = loopback(
        statusBody: {'auth_required': true},
        seen: <http.BaseRequest>[],
      );
      await expectLater(
        client.webSocketAuth(),
        throwsA(
          isA<DashboardWebSocketAuthException>().having(
            (e) => e.statusCode,
            'statusCode',
            401,
          ),
        ),
      );
    });

    test('no verifiable mode never falls back', () async {
      for (final body in <Object?>[
        <String, Object?>{},
        {'auth_required': 'false'},
        {'auth_required': null},
        'not a map',
      ]) {
        final client = loopback(statusBody: body, seen: <http.BaseRequest>[]);
        await expectLater(
          client.webSocketAuth(),
          throwsA(isA<DashboardWebSocketAuthException>()),
          reason: '$body',
        );
      }
      final unreachable = loopback(
        statusBody: {'auth_required': false},
        statusCode: 503,
        seen: <http.BaseRequest>[],
      );
      await expectLater(
        unreachable.webSocketAuth(),
        throwsA(isA<DashboardWebSocketAuthException>()),
      );
    });

    test('a status of false is not enough without the loopback identity', () async {
      for (final (body, code) in <(Object?, int)>[
        ({'provider': 'google', 'user_id': 'u1'}, 200),
        ({'provider': 'loopback'}, 401),
        ({'user_id': 'local'}, 200),
      ]) {
        final client = loopback(
          statusBody: {'auth_required': false},
          meBody: body,
          meCode: code,
          seen: <http.BaseRequest>[],
        );
        await expectLater(
          client.webSocketAuth(),
          throwsA(isA<DashboardWebSocketAuthException>()),
          reason: '$body $code',
        );
      }
    });

    test('403 on the ticket never falls back, even with auth_required:false',
        () async {
      final client = DashboardClient(
        host: '127.0.0.1',
        manualToken: 'loopback-page-token',
        httpClientOverride: MockClient((request) async {
          if (request.url.path == '/api/status') {
            return http.Response('{"auth_required":false}', 200);
          }
          if (request.url.path == '/api/auth/me') {
            return http.Response('{"provider":"loopback"}', 200);
          }
          return http.Response('forbidden', 403);
        }),
      );
      addTearDown(client.close);
      await expectLater(
        client.webSocketAuth(),
        throwsA(isA<DashboardWebSocketAuthException>()),
      );
    });
  });

}
