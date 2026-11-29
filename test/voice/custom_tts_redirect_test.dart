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
  // Wall-clock steps cannot affect these deadlines: the engine uses only
  // injected elapsed time or a Stopwatch, not DateTime, for the deadline.
  test('expired preparation sends no POST', () async {
    var reads = 0;
    var sends = 0;
    final engine = CustomHttpTtsEngine(
      url: 'https://voice.example/speech',
      bodyTemplate: '{}',
      elapsed: () => reads++ == 0 ? Duration.zero : const Duration(seconds: 45),
      client: MockClient((r) async {
        sends++;
        return http.Response('', 200);
      }),
      playback: _Playback(),
      playbackFactory: _Playback.new,
    );
    addTearDown(engine.dispose);
    await expectLater(engine.speak('hello'), throwsA(isA<TimeoutException>()));
    expect(sends, 0);
  });

  test('loopback POST redirect is not followed', () async {
    var sends = 0;
    final engine = CustomHttpTtsEngine(
      url: 'http://127.0.0.1/speech',
      bodyTemplate: '{}',
      client: MockClient((r) async {
        sends++;
        return http.Response('', 303, headers: {'location': '/audio'});
      }),
      playback: _Playback(),
      playbackFactory: _Playback.new,
    );
    addTearDown(engine.dispose);
    await expectLater(engine.speak('hello'), throwsA(isA<TtsUserException>()));
    expect(sends, 1);
  });
  test('malformed second location returns HTTP failure', () async {
    final requests = <http.Request>[];
    final engine = CustomHttpTtsEngine(
      url: 'https://voice.example/speech',
      bodyTemplate: '{}',
      client: MockClient((r) async {
        requests.add(r);
        return http.Response(
          '',
          303,
          headers: {
            'location': requests.length == 1 ? '/audio' : 'http://[invalid',
          },
        );
      }),
      playback: _Playback(),
      playbackFactory: _Playback.new,
    );
    addTearDown(engine.dispose);
    await expectLater(
      engine.speak('hello'),
      throwsA(
        isA<TtsUserException>().having(
          (e) => e.code,
          'error',
          TtsUserError.customHttpFailure,
        ),
      ),
    );
    expect(requests.length, 2);
  });

  test('stop before POST response prevents redirect', () async {
    final response = Completer<http.Response>();
    final sent = Completer<void>();
    final requests = <http.Request>[];
    final engine = CustomHttpTtsEngine(
      url: 'https://voice.example/speech',
      bodyTemplate: '{}',
      client: MockClient((r) {
        requests.add(r);
        sent.complete();
        return response.future;
      }),
      playback: _Playback(),
      playbackFactory: _Playback.new,
    );
    addTearDown(engine.dispose);
    final speaking = engine.speak('hello');
    await sent.future;
    await engine.stop();
    response.complete(http.Response('', 303, headers: {'location': '/audio'}));
    await speaking;
    expect(requests.length, 1);
  });
  test('new utterance prevents old POST from following a 303', () async {
    final oldResponse = Completer<http.Response>();
    final oldSent = Completer<void>();
    final requests = <http.Request>[];
    final players = <_Playback>[];
    _Playback makePlayer() {
      final player = _Playback();
      players.add(player);
      return player;
    }

    final engine = CustomHttpTtsEngine(
      url: 'https://voice.example/speech',
      bodyTemplate: '{"text":"{{text}}"}',
      client: MockClient((request) {
        requests.add(request);
        if (requests.length == 1) {
          oldSent.complete();
          return oldResponse.future;
        }
        return Future.value(
          http.Response.bytes(
            [4, 5],
            200,
            headers: {'content-type': 'audio/mpeg'},
          ),
        );
      }),
      playback: makePlayer(),
      playbackFactory: makePlayer,
    );
    addTearDown(engine.dispose);
    final oldSpeaking = engine.speak('old');
    await oldSent.future;
    await engine.speak('new');
    oldResponse.complete(
      http.Response('', 303, headers: {'location': '/old-audio'}),
    );
    await oldSpeaking;
    expect(requests.map((r) => r.method), ['POST', 'POST']);
    expect(requests.map((r) => r.body), ['{"text":"old"}', '{"text":"new"}']);
    expect(players.last.played.single, [4, 5]);
  });

  test('late POST 303 cannot start an authenticated GET', () async {
    var elapsed = Duration.zero;
    final requests = <http.Request>[];
    final playback = _Playback();
    final client = MockClient((request) async {
      requests.add(request);
      elapsed += const Duration(seconds: 45);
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
      elapsed: () => elapsed,
    );
    addTearDown(engine.dispose);
    await expectLater(engine.speak('Hello'), throwsA(isA<TimeoutException>()));
    expect(requests.map((request) => request.method), ['POST']);
    expect(playback.played, isEmpty);
  });

  for (final scenario in ['stop', 'supersede', 'deadline']) {
    test('$scenario after first GET prevents a second GET', () async {
      var elapsed = Duration.zero;
      final heldResponse = Completer<http.Response>();
      final getSent = Completer<void>();
      final requests = <http.Request>[];
      final playback = _Playback();
      final engine = CustomHttpTtsEngine(
        url: 'https://voice.example/speech',
        bodyTemplate: '{"text":"{{text}}"}',
        elapsed: () => elapsed,
        client: MockClient((request) {
          requests.add(request);
          if (request.method == 'GET' && request.url.path == '/old-audio') {
            getSent.complete();
            return heldResponse.future;
          }
          if (request.body.contains('old')) {
            return Future.value(
              http.Response('', 303, headers: {'location': '/old-audio'}),
            );
          }
          return Future.value(
            http.Response.bytes(
              [4, 5],
              200,
              headers: {'content-type': 'audio/mpeg'},
            ),
          );
        }),
        playback: playback,
        playbackFactory: _Playback.new,
      );
      addTearDown(engine.dispose);
      final oldSpeaking = engine.speak('old');
      await getSent.future;
      if (scenario == 'stop') {
        await engine.stop();
      } else if (scenario == 'supersede') {
        await engine.speak('new');
      } else {
        elapsed = const Duration(seconds: 46);
      }
      final result = scenario == 'deadline'
          ? expectLater(oldSpeaking, throwsA(isA<TimeoutException>()))
          : expectLater(oldSpeaking, completes);
      heldResponse.complete(
        http.Response('', 302, headers: {'location': '/second-audio'}),
      );
      await result;
      expect(requests.where((r) => r.method == 'GET').map((r) => r.url.path), [
        '/old-audio',
      ]);
      expect(requests.where((r) => r.url.path == '/second-audio'), isEmpty);
      expect(playback.played, isEmpty);
    });
  }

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
    (301, '/audio', false),
    (302, '/audio', false),
    (303, 'https://voice.example:444/audio', false),
    (303, 'https://user@voice.example/audio', false),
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
      if (requests.length == 2) {
        expect(requests.last.method, 'GET');
        expect(requests.last.url.path, '/audio');
        expect(
          requests.last.headers.keys.map((k) => k.toLowerCase()),
          isNot(contains('content-type')),
        );
      }
    });
  }
}
