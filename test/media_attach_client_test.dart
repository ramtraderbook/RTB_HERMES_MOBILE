import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/tui_gateway_client.dart';

import 'support/canonical_authority_server.dart';

class _Dashboard extends DashboardClient {
  _Dashboard() : super(host: '127.0.0.1', port: 1, manualToken: 'unused');
  @override
  Future<DashboardWebSocketAuth> webSocketAuth() async =>
      const DashboardWebSocketAuth(queryName: 'ticket', credential: 'fixture');
}

class _RealHttp extends HttpOverrides {}

void main() {
  Future<void> withClient(Future<void> Function(CanonicalAuthorityServer, TuiGatewayClient) body, {bool legacy = false}) =>
      HttpOverrides.runZoned(() async {
        final server = await CanonicalAuthorityServer.start(advertise: legacy ? false : true);
        server.legacyBackend = legacy;
        addTearDown(server.close);
        final client = TuiGatewayClient(
          SavedConnection(id: 'test', label: 'test', host: '127.0.0.1', port: 8642, apiKey: 'fixture', dashboardUrl: 'http://127.0.0.1:${server.server.port}'),
          dashboard: _Dashboard(),
          heartbeatInterval: const Duration(hours: 1),
          heartbeatDeadline: const Duration(hours: 2),
        );
        addTearDown(client.close);
        await client.connectForeground();
        await body(server, client);
      }, createHttpClient: _RealHttp().createHttpClient);

  test('legacy media attaches', () => withClient((server, client) async {
    final result = await client.attachMediaBytes(sessionId: 's', filename: 'clip.mp3', bytes: [1, 2, 3]);
    expect(result.attached, isTrue);
    expect(result.path, '/media/clip.mp3');
    expect(server.framesOf('media.attach_bytes').single['params'], {'session_id': 's', 'filename': 'clip.mp3', 'content_base64': 'AQID'});
  }, legacy: true));

  test('legacy media method not found', () => withClient((server, client) async {
    server.mediaErrorCode = -32601;
    await expectLater(client.attachMediaBytes(sessionId: 's', filename: 'clip.mp3', bytes: [1]), throwsA(isA<MediaAttachException>().having((e) => e.failure, 'failure', MediaAttachFailure.notSupportedByServer)));
    expect(server.framesOf('media.attach_bytes'), hasLength(1));
  }, legacy: true));

  test('media restaging at capacity succeeds', () => withClient((server, client) async {
    for (var i = 0; i < 32; i++) {
      await client.attachMediaBytes(sessionId: 's', filename: 'clip$i.mp3', bytes: [1]);
    }
    await client.attachMediaBytes(sessionId: 's', filename: 'clip0.mp3', bytes: [2]);
    expect(server.framesOf('media.attach_bytes'), hasLength(33));
  }));

  test('resumes before attaching media', () => withClient((server, client) async {
    final result = await client.attachMediaBytes(sessionId: 's', filename: 'clip.mp3', bytes: [1, 2, 3]);
    expect(result.attached, isTrue);
    expect(result.kind, 'audio');
    expect(result.path, '/media/clip.mp3');
    expect(result.name, 'clip.mp3');
    expect(result.mime, 'audio/mpeg');
    expect(server.framesOf('session.resume'), hasLength(1));
    expect(server.framesOf('media.attach_bytes'), hasLength(1));
    expect(server.frames.indexWhere((f) => f['method'] == 'session.resume'), lessThan(server.frames.indexWhere((f) => f['method'] == 'media.attach_bytes')));
    expect(server.framesOf('media.attach_bytes').single['params'], {'session_id': 's', 'filename': 'clip.mp3', 'content_base64': 'AQID'});
  }));

  test('resume required retries only once', () => withClient((server, client) async {
    server.attachResumeRequiredRefusals = 1;
    await client.attachMediaBytes(sessionId: 's', filename: 'clip.mp3', bytes: [1]);
    expect(server.framesOf('session.resume'), hasLength(2));
    expect(server.framesOf('media.attach_bytes'), hasLength(2));
  }));

  for (final entry in {4015: MediaAttachFailure.empty, 4016: MediaAttachFailure.unsupported, 5027: MediaAttachFailure.writeFailed, -32601: MediaAttachFailure.notSupportedByServer}.entries) {
    test('maps ${entry.key} to ${entry.value}', () => withClient((server, client) async {
      server.mediaErrorCode = entry.key;
      await expectLater(client.attachMediaBytes(sessionId: 's', filename: 'clip.mp3', bytes: [1]), throwsA(isA<MediaAttachException>().having((e) => e.failure, 'failure', entry.value)));
      expect(server.framesOf('media.attach_bytes'), hasLength(1));
    }));
  }
}
