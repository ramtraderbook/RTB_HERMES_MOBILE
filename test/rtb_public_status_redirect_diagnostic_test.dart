import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/hermes_update_monitor.dart';
import 'package:hermes_android/core/services/hermes_update_probes.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/remove_test_dir.dart';

class _Real extends HttpOverrides {}

Future<void> _runFixtureCommand(
  String executable,
  List<String> arguments,
) async {
  final Process process;
  try {
    process = await Process.start(executable, arguments);
  } on ProcessException {
    // The fixture needs both tools on PATH (Git for Windows ships both).
    throw StateError(
      'Missing required TLS fixture tool: $executable. Add it to PATH '
      '(Git for Windows ships chmod and openssl).',
    );
  }
  final stdoutDone = process.stdout.drain<void>();
  final stderrDone = process.stderr.drain<void>();
  try {
    final exitCode = await process.exitCode.timeout(
      const Duration(seconds: 15),
    );
    if (exitCode != 0) {
      throw StateError('TLS fixture command failed: $executable');
    }
  } on TimeoutException {
    process.kill(ProcessSignal.sigkill);
    await process.exitCode.timeout(const Duration(seconds: 5));
    rethrow;
  } finally {
    await Future.wait([stdoutDone, stderrDone]);
  }
}

Future<SecurityContext> _ephemeralTlsContext() async {
  final temporary = await Directory.systemTemp.createTemp('redirect-tls-');
  try {
    await _runFixtureCommand('chmod', ['700', temporary.path]);
    final key = File('${temporary.path}/key.pem');
    final handle = await key.open(mode: FileMode.write);
    await handle.close();
    await _runFixtureCommand('chmod', ['600', key.path]);
    final certificate = File('${temporary.path}/certificate.pem');
    await _runFixtureCommand('openssl', [
      'req',
      '-x509',
      '-newkey',
      'rsa:2048',
      '-nodes',
      '-keyout',
      key.path,
      '-out',
      certificate.path,
      '-days',
      '1',
      '-subj',
      '/CN=localhost',
    ]);
    // Native TLS owns the loaded key; no PEM strings or key buffers are logged
    // or retained in Dart, and both temporary files are removed before tests.
    return SecurityContext()
      ..useCertificateChain(certificate.path)
      ..usePrivateKey(key.path);
  } finally {
    await removeTestDir(temporary);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('public status follows same-origin HTTPS canonical 302', () async {
    final tls = await _ephemeralTlsContext();
    final server = await HttpServer.bindSecure(
      InternetAddress.loopbackIPv4,
      0,
      tls,
    );
    addTearDown(() => server.close(force: true));
    final paths = <String>[];
    final credentialsSeen = <String>[];
    server.listen((request) async {
      paths.add('${request.method} ${request.uri.path}');
      for (final name in [
        'authorization',
        'cookie',
        'x-hermes-session-token',
      ]) {
        if (request.headers.value(name) != null) credentialsSeen.add(name);
      }
      if (request.uri.path == '/api/status') {
        request.response.statusCode = HttpStatus.found;
        request.response.headers.set(
          HttpHeaders.locationHeader,
          '/canonical/status',
        );
      } else if (request.uri.path == '/canonical/status') {
        request.response.headers.contentType = ContentType.json;
        request.response.write('{"version":"synthetic-2"}');
      } else {
        request.response.statusCode = HttpStatus.notFound;
      }
      await request.response.close();
    });
    SharedPreferences.setMockInitialValues({});
    final session = HermesUpdateSession.reserve(
      'redirect-fixture',
      previousVersion: 'synthetic-1',
    )!;
    addTearDown(
      () => session.abandon(
        const HermesUpdateResult(HermesUpdateOutcome.unverified),
      ),
    );
    final connection = SavedConnection(
      id: 'redirect-fixture',
      label: 'Synthetic fixture',
      host: '127.0.0.1',
      port: server.port,
      useHttps: true,
      dashboardUrl: 'https://127.0.0.1:${server.port}',
      apiKey: '',
    );
    final value = await HttpOverrides.runZoned(
      () => hermesUpdateProbesFor(connection, session).serverStatus(),
      createHttpClient: (context) =>
          _Real().createHttpClient(context)
            ..badCertificateCallback = (certificate, host, port) =>
                host == '127.0.0.1' && port == server.port,
    );
    expect(credentialsSeen, isEmpty);
    expect(paths, ['GET /api/status', 'GET /canonical/status']);
    expect(value, {'version': 'synthetic-2'});
  });

  for (final foreignHttps in [false, true]) {
    test(
      'public status never follows a redirect to ${foreignHttps ? 'another HTTPS origin' : 'HTTP'}',
      () async {
        final tls = await _ephemeralTlsContext();
        final origin = await HttpServer.bindSecure(
          InternetAddress.loopbackIPv4,
          0,
          tls,
        );
        final receiver = foreignHttps
            ? await HttpServer.bindSecure(InternetAddress.loopbackIPv4, 0, tls)
            : await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => origin.close(force: true));
        addTearDown(() => receiver.close(force: true));
        var originHits = 0;
        var receiverHits = 0;
        origin.listen((request) async {
          originHits++;
          request.response.statusCode = HttpStatus.found;
          request.response.headers.set(
            HttpHeaders.locationHeader,
            '${foreignHttps ? 'https' : 'http'}://127.0.0.1:${receiver.port}/other',
          );
          await request.response.close();
        });
        receiver.listen((request) async {
          receiverHits++;
          request.response.write('{"version":"must-not-be-used"}');
          await request.response.close();
        });
        expect(await _probe(origin, trustedExtraPort: receiver.port), isNull);
        expect(originHits, 1);
        expect(receiverHits, 0);
      },
    );
  }

  test('a chain of canonical HTTPS redirects has a fixed limit', () async {
    final tls = await _ephemeralTlsContext();
    final server = await HttpServer.bindSecure(
      InternetAddress.loopbackIPv4,
      0,
      tls,
    );
    addTearDown(() => server.close(force: true));
    var hits = 0;
    server.listen((request) async {
      hits++;
      request.response.statusCode = HttpStatus.found;
      request.response.headers.set(
        HttpHeaders.locationHeader,
        '/canonical/$hits',
      );
      await request.response.close();
    });
    expect(await _probe(server), isNull);
    expect(hits, 6); // Initial request plus at most five redirects.
  });

  test(
    'an approved HTTP loopback endpoint can answer without a redirect',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) async {
        request.response.write('{"version":"local-fixture"}');
        await request.response.close();
      });
      expect(await _probe(server, https: false), {'version': 'local-fixture'});
    },
  );
}

Future<Map<String, dynamic>?> _probe(
  HttpServer server, {
  bool https = true,
  int? trustedExtraPort,
}) async {
  SharedPreferences.setMockInitialValues({});
  final session = HermesUpdateSession.reserve(
    'isolated-status-probe',
    previousVersion: '',
  )!;
  addTearDown(
    () => session.abandon(
      const HermesUpdateResult(HermesUpdateOutcome.unverified),
    ),
  );
  final connection = SavedConnection(
    id: 'isolated-status-probe',
    label: 'Synthetic fixture',
    host: '127.0.0.1',
    port: server.port,
    useHttps: https,
    dashboardUrl: '${https ? 'https' : 'http'}://127.0.0.1:${server.port}',
    apiKey: '',
  );
  return HttpOverrides.runZoned(
    () => hermesUpdateProbesFor(connection, session).serverStatus(),
    createHttpClient: (context) => _Real().createHttpClient(context)
      ..badCertificateCallback = (certificate, host, port) =>
          host == '127.0.0.1' &&
          (port == server.port || port == trustedExtraPort),
  );
}
