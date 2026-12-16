import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/webapp_link_migration.dart';

class _RealHttp extends HttpOverrides {}

class MemoryDismissals implements WebappDismissalStore {
  final ids = <String>{};
  @override
  Future<bool> isDismissed(String id) async => ids.contains(id);
  @override
  Future<void> setDismissed(String id, bool dismissed) async {
    if (dismissed) { ids.add(id); } else { ids.remove(id); }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final dashboard = Uri.parse('https://example.ts.net/base?q=1');
  final candidate = Uri.parse('https://example.ts.net:8443/base?q=1');

  test('candidate rules preserve paths and reject unsupported endpoints', () {
    for (final entry in {
      'https://example.ts.net/base?q=1': 'https://example.ts.net:8443/base?q=1',
      'https://example.ts.net:443/path': 'https://example.ts.net:8443/path',
      'http://127.0.0.1:9120/path': 'http://127.0.0.1:9121/path',
      'https://localhost:9120/path': 'https://localhost:9121/path',
    }.entries) {
      expect(webappCandidateFor(Uri.parse(entry.key)), Uri.parse(entry.value));
    }
    for (final url in ['https://example.ts.net:8443', 'http://localhost:9121', 'https://example.ts.net:9999', 'http://example.ts.net']) {
      expect(webappCandidateFor(Uri.parse(url)), isNull);
    }
  });

  test('offers probe once, honor dismissal and reoffer', () async {
    final store = MemoryDismissals();
    var calls = 0;
    var healthy = false;
    final service = WebappLinkMigration(store: store, probe: (_) async { calls++; return healthy; }, updateUrl: (_, _) async {});
    expect(await service.offerFor('a', dashboard), isNull);
    healthy = true;
    expect(await service.offerFor('a', dashboard), isNull);
    expect(calls, 1);
    await service.dismiss('b');
    expect(await service.offerFor('b', dashboard), isNull);
    expect(calls, 1);
    await service.reoffer('b');
    expect(await service.offerFor('b', dashboard), candidate);
    expect(await service.offerFor('b', dashboard), candidate);
    expect(calls, 2);
  });

  test('accept rechecks and only updates after a successful probe', () async {
    var healthy = true;
    var probes = 0;
    final updates = <(String, Uri)>[];
    final service = WebappLinkMigration(store: MemoryDismissals(), probe: (_) async { probes++; return healthy; }, updateUrl: (id, url) async { updates.add((id, url)); });
    expect(await service.offerFor('a', dashboard), candidate);
    expect(await service.accept('a', dashboard), isTrue);
    expect(updates, [('a', candidate)]);
    healthy = false;
    expect(await service.accept('a', dashboard), isFalse);
    expect(updates, [('a', candidate)]);
    expect(probes, 3);
  });

  test('a failed health check leaves the URL unchanged', () async {
    var updates = 0;
    final service = WebappLinkMigration(
      store: MemoryDismissals(),
      probe: (_) async => throw StateError('unreachable'),
      updateUrl: (_, _) async => updates++,
    );
    expect(await service.accept('a', dashboard), isFalse);
    expect(updates, 0);
  });

  test('production store persists dismissal and migration preserves the connection', () async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final manager = await ConnectionManager.create(prefs);
    addTearDown(manager.dispose);
    final original = SavedConnection(id: 'a', label: 'A', host: 'example.ts.net', port: 443, apiKey: 'key', useHttps: true, dashboardUrl: dashboard.toString());
    await manager.upsertConnection(original);
    await manager.setActiveConnection('a');
    var reconnects = 0;
    final service = productionWebappLinkMigration(manager, probe: (_) async => true, verifyAuthenticated: (_, _) async => WebappLinkResult.switched, reconnect: (_) async { reconnects++; });
    await service.dismiss('a');
    expect(await productionWebappLinkMigration(manager, probe: (_) async => true).offerFor('a', dashboard), isNull);
    await service.reoffer('a');
    expect(await service.accept('a', dashboard), isTrue);
    expect(manager.getConnections().single.dashboardUrl, candidate.toString());
    expect(manager.getConnections().single.apiKey, 'key');
    expect(reconnects, 1);
  });

  for (final savedUrl in [dashboard.toString(), null]) {
    test('a failed reconnect restores the ${savedUrl == null ? 'implicit' : 'explicit'} URL', () async {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final manager = await ConnectionManager.create(prefs);
      addTearDown(manager.dispose);
      const id = 'a';
      final original = SavedConnection(
        id: id, label: 'A', host: dashboard.host, port: dashboard.port,
        apiKey: 'key', useHttps: true, dashboardUrl: savedUrl,
        dashboardAuthMode: AuthMode.basicAuth,
      );
      await manager.upsertConnection(original);
      await manager.setDashboardSecrets(id, username: 'user', password: 'pass');
      await manager.setActiveConnection(id);
      final oldUrl = Uri.parse(original.effectiveDashboardUrl);
      final newUrl = webappCandidateFor(oldUrl).toString();
      final reconnects = <(String, String?)>[];
      var failReconnect = true;
      final service = productionWebappLinkMigration(
        manager,
        verifyAuthenticated: (_, _) async => WebappLinkResult.switched,
        reconnect: (id) async {
          reconnects.add((id, manager.getConnections().single.dashboardUrl));
          if (failReconnect) throw const SocketException('reconnect failed');
        },
        hasRetainedChats: (_) => true,
      );

      Future<void> expectSavedConnection(String? url) async {
        final reloaded = await ConnectionManager.create(prefs);
        try {
          final saved = reloaded.getConnections().single;
          expect(saved.id, id);
          expect(saved.dashboardUrl, url);
          expect(saved.apiKey, 'key');
          expect(saved.dashboardAuthMode, AuthMode.basicAuth);
          final secrets = await reloaded.getDashboardSecrets(id);
          expect(secrets.username, 'user');
          expect(secrets.password, 'pass');
        } finally {
          reloaded.dispose();
        }
      }

      expect(await service.acceptWithResult(id, oldUrl), WebappLinkResult.network);
      expect(service.restartRequired, isFalse);
      await expectSavedConnection(savedUrl);
      failReconnect = false;
      expect(await service.acceptWithResult(id, oldUrl), WebappLinkResult.switched);
      expect(service.restartRequired, isTrue);
      await expectSavedConnection(newUrl);
      expect(reconnects, [(id, newUrl), (id, newUrl)]);
    });
  }

  const userUrl = 'https://other.example.net';
  for (final (name, edit, expected) in <(
    String,
    SavedConnection? Function(SavedConnection),
    List<(String, String, String?)>,
  )>[
    (
      'restores the previous URL without overwriting a concurrent label edit',
      (current) => current.copyWith(label: 'Renamed'),
      [('a', 'Renamed', dashboard.toString())],
    ),
    (
      'keeps a concurrent URL edit',
      (current) => current.copyWith(dashboardUrl: userUrl),
      [('a', 'A', userUrl)],
    ),
    ('does not resurrect a concurrently deleted connection', (_) => null, []),
  ]) {
    test('a failed reconnect $name', () async {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final manager = await ConnectionManager.create(prefs);
      addTearDown(manager.dispose);
      const id = 'a';
      await manager.upsertConnection(SavedConnection(
        id: id, label: 'A', host: dashboard.host, port: dashboard.port,
        apiKey: 'key', useHttps: true, dashboardUrl: dashboard.toString(),
      ));
      await manager.setActiveConnection(id);
      final reconnectStarted = Completer<String>();
      final finishReconnect = Completer<void>();
      final service = productionWebappLinkMigration(
        manager,
        verifyAuthenticated: (_, _) async => WebappLinkResult.switched,
        reconnect: (id) async {
          reconnectStarted.complete(id);
          await finishReconnect.future;
          throw const SocketException('reconnect failed');
        },
        hasRetainedChats: (_) => true,
      );

      final result = service.acceptWithResult(id, dashboard);
      try {
        expect(await reconnectStarted.future, id);
        final current = manager.getConnections().single;
        expect(current.dashboardUrl, candidate.toString());
        final edited = edit(current);
        if (edited == null) {
          await manager.deleteConnection(id);
        } else {
          await manager.upsertConnection(edited.copyWith(apiKey: ''));
        }
      } finally {
        finishReconnect.complete();
      }

      expect(await result, WebappLinkResult.network);
      expect(service.restartRequired, isFalse);
      expect(
        manager.getConnections().map((c) => (c.id, c.label, c.dashboardUrl)),
        expected,
      );
    });
  }

  test('production acceptance requires authenticated verification', () async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final manager = await ConnectionManager.create(await SharedPreferences.getInstance());
    addTearDown(manager.dispose);
    await manager.upsertConnection(SavedConnection(id: 'a', label: 'A', host: 'example.ts.net', port: 443, apiKey: 'key', dashboardUrl: dashboard.toString()));
    await manager.setActiveConnection('a');
    var authorized = false;
    var probes = 0;
    var verifications = 0;
    final service = productionWebappLinkMigration(manager,
      probe: (_) async { probes++; return true; },
      verifyAuthenticated: (uri, conn) async {
        expect(uri, candidate);
        expect(conn.id, 'a');
        verifications++;
        return authorized ? WebappLinkResult.switched : WebappLinkResult.wrongCredentials;
      });
    expect(await service.offerFor('a', dashboard), candidate);
    expect(await service.offerFor('a', dashboard), candidate);
    expect(await service.acceptWithResult('a', dashboard), WebappLinkResult.wrongCredentials);
    expect(manager.getConnections().single.dashboardUrl, dashboard.toString());
    authorized = true;
    expect(await service.acceptWithResult('a', dashboard), WebappLinkResult.switched);
    expect(manager.getConnections().single.dashboardUrl, candidate.toString());
    expect(probes, 1);
    expect(verifications, 2);
  });

  test('authenticated verifier ignores public status and checks identity with the saved token', () => HttpOverrides.runZoned(() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    var authorized = false;
    var requests = 0;
    server.listen((request) async {
      if (request.uri.path == '/api/status') {
        request.response.write('{}');
        await request.response.close();
        return;
      }
      expect(request.uri.path, '/api/auth/me');
      expect(request.headers.value('x-hermes-session-token') == 'saved-token', isTrue);
      requests++;
      request.response.statusCode = authorized ? 200 : 401;
      request.response.write(authorized ? '{"user_id":"fixture"}' : '{}');
      await request.response.close();
    });
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final manager = await ConnectionManager.create(await SharedPreferences.getInstance());
    addTearDown(manager.dispose);
    await manager.setDashboardSecrets('a', sessionToken: 'saved-token');
    final uri = Uri.parse('http://127.0.0.1:${server.port}');
    final conn = SavedConnection(id: 'a', label: 'A', host: '127.0.0.1', port: server.port, apiKey: 'key', dashboardAuthMode: AuthMode.sessionToken);
    await manager.upsertConnection(conn);
    expect(await verifyWebappAuthenticated(uri, conn), WebappLinkResult.unknown);
    authorized = true;
    expect(await verifyWebappAuthenticated(uri, conn), WebappLinkResult.switched);
    expect(requests, greaterThanOrEqualTo(2));
  }, createHttpClient: _RealHttp().createHttpClient));

  for (final mode in [AuthMode.cookieSession, AuthMode.basicAuth]) {
    test('$mode migration authenticates saved password against candidate', () => HttpOverrides.runZoned(() async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      var logins = 0;
      var statuses = 0;
      server.listen((request) async {
        if (request.uri.path == '/auth/password-login') {
          logins++;
          final body = jsonDecode(await utf8.decoder.bind(request).join()) as Map;
          if (body['username'] == 'user' && body['password'] == 'correct') {
            request.response.cookies.addAll([
              Cookie('hermes_session_at_0123456789abcdef', 'valid'),
              Cookie('hermes_webapp_signin_0123456789abcdef', 'bound'),
            ]);
            request.response.write('{"ok":true,"next":"/"}');
          } else {
            request.response.statusCode = 401;
          }
        } else if (request.uri.path == '/api/auth/me') {
          statuses++;
          final cookies = {for (final cookie in request.cookies) cookie.name: cookie.value};
          final authenticated = cookies['hermes_session_at_0123456789abcdef'] == 'valid' &&
              cookies['hermes_webapp_signin_0123456789abcdef'] == 'bound';
          request.response.statusCode = authenticated ? 200 : 401;
          request.response.write(authenticated ? '{"user_id":"fixture"}' : '{"detail":"Unauthorized"}');
        } else {
          request.response.statusCode = 404;
        }
        await request.response.close();
      });
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      final manager = await ConnectionManager.create(await SharedPreferences.getInstance());
      addTearDown(manager.dispose);
      final localCandidate = Uri.parse('http://127.0.0.1:${server.port}');
      for (final password in ['wrong', 'correct']) {
        final id = '${mode.name}-$password';
        await manager.upsertConnection(SavedConnection(id: id, label: id, host: 'example.ts.net', port: 443, apiKey: 'key', dashboardUrl: dashboard.toString(), dashboardAuthMode: mode));
        await manager.setDashboardSecrets(id, username: 'user', password: password);
        await manager.setActiveConnection(id);
        final service = productionWebappLinkMigration(manager,
          probe: (_) async => true,
          verifyAuthenticated: (_, conn) async => verifyWebappAuthenticated(localCandidate, conn));
        expect(await service.acceptWithResult(id, dashboard), password == 'correct'
            ? WebappLinkResult.switched : WebappLinkResult.wrongCredentials);
        expect(manager.getConnections().firstWhere((conn) => conn.id == id).dashboardUrl, password == 'correct' ? candidate.toString() : dashboard.toString());
      }
      expect(logins, 2);
      expect(statuses, 1);
    }, createHttpClient: _RealHttp().createHttpClient));
  }

  test('the verifier distinguishes private launch, credential rejection, network failure and unknown responses', () => HttpOverrides.runZoned(() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final uri = Uri.parse('http://127.0.0.1:${server.port}');
    var status = 403;
    var detail = 'This local loopback Webapp opens through a private launch link, not browser login cookies. '
        'Run `hermes webapp` on this computer to sign in.';
    var logins = 0;
    server.listen((request) async {
      expect(request.uri.path, '/auth/password-login');
      logins++;
      await request.drain<void>();
      request.response
        ..statusCode = status
        ..headers.contentType = ContentType.json;
      request.response.write(jsonEncode({'detail': detail}));
      await request.response.close();
    });
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final manager = await ConnectionManager.create(await SharedPreferences.getInstance());
    addTearDown(manager.dispose);
    const id = 'verify-reason';
    final conn = SavedConnection(id: id, label: id, host: uri.host, port: uri.port,
        dashboardUrl: dashboard.toString(), apiKey: 'fixture', dashboardAuthMode: AuthMode.basicAuth);
    await manager.upsertConnection(conn);
    await manager.setDashboardSecrets(id, username: 'fixture', password: 'fixture');
    await manager.setActiveConnection(id);
    Future<void> reason(WebappLinkResult expected) async {
      final service = productionWebappLinkMigration(manager,
        probe: (_) async => true,
        verifyAuthenticated: (_, conn) => verifyWebappAuthenticated(uri, conn));
      expect(await service.acceptWithResult(id, Uri.parse(conn.effectiveDashboardUrl)), expected);
      expect(manager.getConnections().single.effectiveDashboardUrl, conn.effectiveDashboardUrl);
    }
    await reason(WebappLinkResult.privateLaunch);
    await reason(WebappLinkResult.privateLaunch); // The shared login cooldown retains the cause.
    expect(logins, 1);
    DashboardClient.resetSharedPasswordSessionsForTesting();
    detail = 'Invalid credentials';
    status = 401;
    await reason(WebappLinkResult.wrongCredentials);
    DashboardClient.resetSharedPasswordSessionsForTesting();
    detail = 'Forbidden';
    status = 403;
    await reason(WebappLinkResult.unknown);
    expect(logins, 3);
    DashboardClient.resetSharedPasswordSessionsForTesting();
    await server.close(force: true);
    await reason(WebappLinkResult.network);
    await reason(WebappLinkResult.network);
  }, createHttpClient: _RealHttp().createHttpClient));

  test('existing persistence updates dashboard URL in place preserving credentials', () async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final manager = await ConnectionManager.create(await SharedPreferences.getInstance());
    addTearDown(manager.dispose);
    final original = SavedConnection(id: 'a', label: 'A', host: 'example.ts.net', port: 443, apiKey: 'key', useHttps: true, dashboardUrl: dashboard.toString(), dashboardAuthMode: AuthMode.basicAuth);
    await manager.upsertConnection(original);
    await manager.setDashboardSecrets('a', username: 'user', password: 'pass');
    await manager.upsertConnection(manager.getConnections().single.copyWith(dashboardUrl: candidate.toString()));
    final updated = manager.getConnections().single;
    final secrets = await manager.getDashboardSecrets('a');
    expect(updated.id, 'a');
    expect(updated.apiKey, 'key');
    expect(updated.dashboardAuthMode, AuthMode.basicAuth);
    expect(updated.dashboardUrl, candidate.toString());
    expect(secrets.username, 'user');
    expect(secrets.password, 'pass');
  });
}
