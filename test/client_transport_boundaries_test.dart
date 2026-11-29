import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/screens/external_provider_screen.dart';
import 'package:hermes_android/core/services/litert_engine.dart';
import 'package:hermes_android/core/services/voice/stt_remote.dart';
import 'package:hermes_android/core/services/voice/tts_engine.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('gateway validates its constructed socket URI before dialing', () {
    final source = File(
      'lib/core/services/tui_gateway_client.dart',
    ).readAsStringSync();
    final method = source.substring(
      source.indexOf('Future<void> _connectOnceUnmetered'),
    );
    final build = method.indexOf('final uri = _webSocketUri(auth);');
    final guard = method.indexOf(
      'TransportPrivacy.requireAllowed(uri.toString());',
      build,
    );
    final dial = method.indexOf(
      '_channelFactory?.call(uri, auth.headers)',
      build,
    );
    expect(build, greaterThanOrEqualTo(0));
    expect(guard, greaterThan(build));
    expect(dial, greaterThan(guard));
  });


  group('fronteras de transporte de proveedores del cliente', () {
    test('proveedor OpenAI-compatible bloquea HTTP público', () {
      expect(
        () => normalizeExternalProviderUrl('http://provider.example.com:11434'),
        throwsArgumentError,
      );
    });

    test('OlliteRT bloquea HTTP público antes de crear el cliente', () {
      expect(
        () => OlliteRtClient(
          baseUrl: 'http://models.example.com:8000',
          token: 'must-stay-local',
        ),
        throwsArgumentError,
      );
    });

    test('STT remoto bloquea WS público antes de enviar audio o token', () {
      expect(
        () => ServerSttEngine(
          baseUrl: 'ws://stt.example.com:9123',
          token: 'must-stay-local',
        ),
        throwsArgumentError,
      );
    });

    test('TTS REST personalizado bloquea HTTP público antes del secreto', () {
      expect(
        () => CustomHttpTtsEngine(
          url: 'http://tts.example.com/speech',
          bodyTemplate: '{"text":"{{text}}"}',
          authSecret: 'must-stay-local',
        ),
        throwsArgumentError,
      );
    });

    test('TTS remoto bloquea HTTP público antes de enviar texto o token', () {
      expect(
        () => OpenAiStreamingTtsEngine(
          baseUrl: 'http://tts.example.com/v1',
          voice: 'voice',
          model: 'model',
          apiKey: 'must-stay-local',
        ),
        throwsArgumentError,
      );
      expect(
        () => OpenAiStreamingTtsEngine.buildRequest(
          baseUrl: 'http://tts.example.com/v1',
          voice: 'voice',
          model: 'model',
          text: 'private text',
          apiKey: 'must-stay-local',
        ),
        throwsArgumentError,
      );
    });

    test('independent provider clients reject private non-loopback cleartext', () {
      for (final build in <Object Function()>[
        () => normalizeExternalProviderUrl('http://192.168.1.8:11434/'),
        () => OlliteRtClient(baseUrl: 'http://192.168.1.8:8000'),
        () => ServerSttEngine(baseUrl: 'ws://100.100.20.30:9123'),
        () => CustomHttpTtsEngine(
          url: 'http://tts.local/speech',
          bodyTemplate: '{"text":"{{text}}"}',
        ),
        () => OpenAiStreamingTtsEngine.buildRequest(
          baseUrl: 'http://tts.local/v1',
          voice: 'voice',
          model: 'model',
          text: 'synthetic text',
        ),
      ]) {
        expect(build, throwsArgumentError);
      }
    });

    test('independent provider clients retain HTTPS and device loopback', () {
      expect(
        normalizeExternalProviderUrl('http://127.0.0.1:11434/'),
        'http://127.0.0.1:11434',
      );
      final stt = ServerSttEngine(baseUrl: 'ws://localhost:9123');
      final ttsRequest = OpenAiStreamingTtsEngine.buildRequest(
        baseUrl: 'https://tts.example.com/v1',
        voice: 'voice',
        model: 'model',
        text: 'private text',
      );
      addTearDown(stt.dispose);
      expect(ttsRequest.uri.scheme, 'https');
    });
  });
}
