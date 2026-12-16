import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/voice/stt_remote.dart';
import 'package:record/record.dart';

const _token = 'test-speech-token';
const _ready = '{"type":"ready"}';
const _legacyRejection = '{"type":"error","code":"auth_message_unsupported"}';

class _SpeechServer {
  _SpeechServer._(this.server);

  final HttpServer server;
  final requests = <Uri>[];
  final frames = <Object>[];
  final _sockets = <WebSocket>[];

  static Future<_SpeechServer> start({
    Uri? redirectTo,
    bool legacy = false,
  }) async {
    final fake = _SpeechServer._(
      await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
    );
    addTearDown(() async {
      await fake.server.close(force: true);
      for (final socket in fake._sockets) {
        await socket.close();
      }
    });
    fake.server.listen((request) async {
      fake.requests.add(request.uri);
      final tokenInQuery = request.uri.queryParameters.containsKey('token');
      if (redirectTo != null && (!legacy || tokenInQuery)) {
        request.response.statusCode = HttpStatus.found;
        request.response.headers.set(HttpHeaders.locationHeader, '$redirectTo');
        await request.response.close();
        return;
      }
      final socket = await WebSocketTransformer.upgrade(request);
      fake._sockets.add(socket);
      socket.listen((frame) {
        fake.frames.add(frame as Object);
        if (frame is List<int>) {
          socket.add('{"type":"final","text":"test result"}');
        } else if (frame is String && jsonDecode(frame)['type'] == 'auth') {
          socket.add(legacy ? _legacyRejection : _ready);
        }
      });
      if (tokenInQuery) socket.add(_ready);
    });
    return fake;
  }

  Uri get httpUri => Uri.parse('http://127.0.0.1:${server.port}/speech');
  String get url => '${httpUri.replace(scheme: 'ws')}';
}

class _Recorder implements ServerSttRecorder {
  int starts = 0;

  @override
  Future<bool> hasPermission() async => true;

  @override
  Future<Stream<Uint8List>> startStream(RecordConfig config) async {
    starts++;
    return Stream.value(Uint8List.fromList([0xff, 0x7f]));
  }

  @override
  Future<void> stop() async {}

  @override
  Future<void> dispose() async {}
}

Future<({List<String> errors, List<String> results, int captures})> _listen(
  ServerSttEngine engine, {
  bool continuous = false,
  Duration deadline = const Duration(seconds: 4),
}) async {
  final errors = <String>[];
  final results = <String>[];
  var captures = 0;
  final done = Completer<void>();
  final subscription = engine
      .listen(continuous: continuous, onCaptureReady: () => captures++)
      .listen(
        (result) => results.add(result.text),
        onError: (Object error) => errors.add('$error'),
        onDone: done.complete,
      );
  try {
    await done.future.timeout(deadline);
  } finally {
    await subscription.cancel();
  }
  return (errors: errors, results: results, captures: captures);
}

ServerSttEngine _engine(String url, _Recorder recorder) {
  final engine = ServerSttEngine(
    baseUrl: url,
    token: _token,
    recorderFactory: () => recorder,
  );
  addTearDown(() => engine.dispose().timeout(const Duration(seconds: 2)));
  return engine;
}

void main() {
  test('302 upgrade fails without contacting the other speech origin', () async {
    final other = await _SpeechServer.start();
    final server = await _SpeechServer.start(redirectTo: other.httpUri);
    final recorder = _Recorder();

    final turn = await _listen(_engine(server.url, recorder));

    expect(other.requests, isEmpty);
    expect(other.frames, isEmpty);
    expect(turn.errors, ['Exception: Could not start server STT.']);
    expect(turn.results, isEmpty);
    expect(turn.captures, 0);
    expect(recorder.starts, 0);
    expect(server.requests, hasLength(2)); // Existing startup retry.
    expect(server.requests.every((uri) => uri.queryParameters.isEmpty), isTrue);
  });

  test('legacy fallback upgrade also refuses a 302 to another origin', () async {
    final other = await _SpeechServer.start();
    final server = await _SpeechServer.start(
      redirectTo: other.httpUri,
      legacy: true,
    );
    final recorder = _Recorder();
    final engine = _engine(server.url, recorder);

    final ready = await engine
        .ping(timeout: const Duration(seconds: 1))
        .timeout(const Duration(seconds: 4));

    expect(other.requests, isEmpty);
    expect(other.frames, isEmpty);
    expect(ready, isFalse);
    expect(server.requests, hasLength(2));
    expect(server.requests.first.queryParameters, isEmpty);
    expect(server.requests.last.queryParameters, {'token': _token});
    expect(server.frames, [jsonEncode({'type': 'auth', 'token': _token})]);
    expect(recorder.starts, 0);
  });

  test('refused connection ends capture promptly with the existing error', () async {
    final endpoint = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = endpoint.port;
    await endpoint.close();
    final recorder = _Recorder();

    final turn = await _listen(
      _engine('ws://127.0.0.1:$port', recorder),
      // Windows can take just over two seconds to refuse a loopback connect;
      // capture allows one retry before surfacing the error.
      deadline: const Duration(seconds: 8),
    );

    expect(turn.errors, ['Exception: Could not start server STT.']);
    expect(turn.results, isEmpty);
    expect(turn.captures, 0);
    expect(recorder.starts, 0);
  });

  test('ping times out and releases a socket that never upgrades', () async {
    final endpoint = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final disconnected = Completer<void>();
    final sockets = <Socket>[];
    endpoint.listen((socket) {
      sockets.add(socket);
      socket.listen(
        (_) {},
        onError: (Object _) {},
        onDone: () {
          if (!disconnected.isCompleted) disconnected.complete();
        },
      );
    });
    addTearDown(() async {
      for (final socket in sockets) {
        socket.destroy();
      }
      await endpoint.close();
    });
    final recorder = _Recorder();
    final engine = _engine('ws://127.0.0.1:${endpoint.port}', recorder);

    expect(
      await engine
          .ping(timeout: const Duration(milliseconds: 300))
          .timeout(const Duration(seconds: 3)),
      isFalse,
    );
    await disconnected.future.timeout(const Duration(seconds: 3));
    expect(sockets, hasLength(1));
    expect(recorder.starts, 0);
  });

  for (final legacy in [false, true]) {
    test('direct ${legacy ? 'legacy' : 'modern'} capture preserves auth, hold and audio', () async {
      final server = await _SpeechServer.start(legacy: legacy);
      final recorder = _Recorder();
      final turn = await _listen(_engine(server.url, recorder), continuous: true);

      expect(turn.errors, isEmpty);
      expect(turn.results, ['test result']);
      expect(turn.captures, 1);
      expect(recorder.starts, 1);
      expect(server.requests.map((uri) => uri.queryParameters), [
        {'hold': '1'},
        if (legacy) {'hold': '1', 'token': _token},
      ]);
      expect(server.frames, [
        jsonEncode({'type': 'auth', 'token': _token}),
        '{"type":"reset"}',
        [0xff, 0x7f],
      ]);
    });
  }
}
