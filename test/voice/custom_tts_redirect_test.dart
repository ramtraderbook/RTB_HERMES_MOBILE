import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/voice/tts_engine.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _Playback implements TtsAudioPlayback {
  final completions = StreamController<void>.broadcast();
  final played = <Uint8List>[];
  @override
  Stream<void> get onComplete => completions.stream;
  @override
  Future<void> playBytes(Uint8List bytes, {required String mimeType}) async {
    played.add(bytes);
    scheduleMicrotask(() => completions.add(null));
  }

  @override
  Future<void> playFile(String path) async => throw StateError('unexpected');
  @override
  Future<void> stop() async {}
  @override
  Future<void> dispose() async {
    await completions.close();
  }
}

void main() {
  test('late POST 303 cannot start an authenticated GET', () async {
    var now = DateTime.utc(2025);
    final requests = <http.Request>[];
    final playback = _Playback();
    final client = MockClient((request) async {
      requests.add(request);
      now = now.add(const Duration(seconds: 45));
      return http.Response('', 303, headers: {'location': '/audio'});
    });
    final engine = CustomHttpTtsEngine(
      url: 'https://voice.example/speech',
      bodyTemplate: '{}',
      authHeaderName: 'Authorization',
      authSecret: 'synthetic',
      client: client,
      playback: playback,
      playbackFactory: _Playback.new,
      now: () => now,
    );
    addTearDown(engine.dispose);
    await expectLater(engine.speak('Hello'), throwsA(isA<TimeoutException>()));
    expect(requests.map((request) => request.method), ['POST']);
    expect(playback.played, isEmpty);
  });

  test('POST redirect chain stops after five hops', () async {
    final requests = <http.Request>[];
    final playback = _Playback();
    final client = MockClient((request) async {
      requests.add(request);
      return http.Response(
        '',
        303,
        headers: {'location': '/hop${requests.length}'},
      );
    });
    final engine = CustomHttpTtsEngine(
      url: 'https://voice.example/speech',
      bodyTemplate: '{}',
      client: client,
      playback: playback,
      playbackFactory: _Playback.new,
    );
    addTearDown(engine.dispose);
    await expectLater(engine.speak('Hello'), throwsA(isA<TtsUserException>()));
    expect(requests, hasLength(6));
    expect(requests.skip(1).every((r) => r.method == 'GET'), isTrue);
    expect(playback.played, isEmpty);
  });

  for (final scenario in [
    (303, '/audio', true),
    (303, 'http://voice.example/audio', false),
    (303, 'https://other.example/audio', false),
    (307, '/audio', false),
    (308, '/audio', false),
    (303, '', false),
    (200, '', true),
  ]) {
    test('POST ${scenario.$1} ${scenario.$2}', () async {
      final requests = <http.Request>[];
      final playback = _Playback();
      final client = MockClient((request) async {
        requests.add(request);
        if (request.method == 'GET' || scenario.$1 == 200) {
          return http.Response.bytes(
            [1, 2, 3],
            200,
            headers: {'content-type': 'audio/mpeg'},
          );
        }
        return http.Response(
          '',
          scenario.$1,
          headers: scenario.$2.isEmpty ? {} : {'location': scenario.$2},
        );
      });
      final engine = CustomHttpTtsEngine(
        url: 'https://voice.example/speech',
        bodyTemplate: '{"text":"{{text}}"}',
        authHeaderName: 'Authorization',
        authHeaderPrefix: 'Bearer',
        authSecret: 'synthetic',
        client: client,
        playback: playback,
        playbackFactory: _Playback.new,
      );
      addTearDown(engine.dispose);
      if (scenario.$3) {
        await engine.speak('Hello');
        expect(playback.played.single, [1, 2, 3]);
      } else {
        await expectLater(
          engine.speak('Hello'),
          throwsA(isA<TtsUserException>()),
        );
        expect(playback.played, isEmpty);
      }
      expect(requests.length, scenario.$1 == 303 && scenario.$3 ? 2 : 1);
      expect(requests.first.method, 'POST');
      expect(
        requests.every((r) => r.url.origin == 'https://voice.example'),
        isTrue,
      );
      expect(
        requests.every((r) => r.headers['Authorization'] == 'Bearer synthetic'),
        isTrue,
      );
      if (requests.length == 2) expect(requests.last.method, 'GET');
    });
  }
}
