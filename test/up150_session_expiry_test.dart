// SPDX-License-Identifier: MIT
import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:hermes_android/core/services/active_chat_service.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/session_deletion.dart';
import 'package:hermes_android/core/services/turn_outbox_store.dart';

import 'support/legacy_tui_gateway_server.dart';
import 'support/in_memory_compression_restore_storage.dart';
import 'support/memory_sealed_files.dart';

class _RealHttp extends HttpOverrides {}
String _dump(ActiveChat chat) =>
    'state=${chat.state} streaming=${chat.isStreaming} '
    'rows=${[for (final m in chat.messages) '${m['role']}:${m['content'] ?? m['text']}']}';

Future<void> _until(
  bool Function() condition, {
  String what = 'condition',
  Duration timeout = const Duration(seconds: 6),
  ActiveChat? dump,
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      fail(
        'timed out waiting for $what${dump == null ? '' : ' | ${_dump(dump)}'}',
      );
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

int _countText(ActiveChat chat, String text) => chat.messages
    .where((m) => '${m['content'] ?? m['text']}'.trim() == text)
    .length;

Future<void> _settle() =>
    Future<void>.delayed(const Duration(milliseconds: 150));

class _Rig {
  _Rig(this.server, this.service, this.chat) {
    sub = chat.changes.listen(events.add);
  }
  final Object? server;
  final ActiveChatService service;
  final ActiveChat chat;
  final List<ActiveChatEvent> events = [];
  late final StreamSubscription<ActiveChatEvent> sub;


  Future<bool> send(String text) =>
      chat.send(fullText: text, model: 'm', history: const []);

  Future<void> dispose() async {
    await sub.cancel();
    service.dispose();
  }
}

/// A chat attached idle to the legacy tui_gateway fake.
Future<_Rig> _legacyRig(
  LegacyTuiGatewayServer server, {
  LocalConversationLifecycle? lifecycle,
}) async {
  server.running = false;
  server.inflightUser = '';
  final service = ActiveChatService(
    compressionRestoreStore: testCompressionRestoreStore(),
  );
  final chat = service.attach(
    localConversationLifecycle: lifecycle,
    connection: SavedConnection(
      kind: InstanceKind.localhost,
      id: 'c',
      label: 'fixture',
      host: '127.0.0.1',
      port: server.server.port,
      dashboardUrl: 'http://127.0.0.1:${server.server.port}',
      apiKey: 'fixture',
    ),
    sessionId: LegacyTuiGatewayServer.stored,
    sessionTitle: 'fixture',
    sessionProfile: lifecycle == null ? '' : 'default',
    disableForegroundKeepAlive: true,
  );
  final rig = _Rig(server, service, chat);
  addTearDown(rig.dispose);
  await chat.loadMessages(expectedMessageCount: 3);
  await _until(
    () => chat.desktopRuntimeSessionId != null,
    what: 'attached',
    dump: chat,
  );
  await _settle();
  return rig;
}
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final secure = <String, String>{};
  const secureStorage = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  setUp(() {
    LocalConversationCleanupFence.resetForTesting();
    TurnOutboxStore.resetSerializationForTesting();
    SharedPreferences.setMockInitialValues({});
    secure.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          secureStorage,
          (call) async {
            final args = (call.arguments as Map).cast<String, dynamic>();
            switch (call.method) {
              case 'read':
                return secure[args['key']];
              case 'readAll':
                return Map<String, String>.of(secure);
              case 'write':
                secure[args['key']] = args['value'];
              case 'delete':
                secure.remove(args['key']);
            }
            return null;
          },
        );
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(secureStorage, null);
    MemorySealedFileIo.install(clearFiles: true);
  });

  group('M3 re-bind the session Hermes let go (legacy)', () {
    Future<void> withLegacy(
      Future<void> Function(LegacyTuiGatewayServer server) body,
    ) => HttpOverrides.runZoned(() async {
      final server = await LegacyTuiGatewayServer.start();
      addTearDown(server.close);
      await body(server);
    }, createHttpClient: _RealHttp().createHttpClient);

    List<Object?> submitTargets(LegacyTuiGatewayServer server) => [
      for (final call in server.calls('prompt.submit'))
        (call.$2['params'] as Map)['session_id'],
    ];

    test(
      '4001 session not found: the send re-binds the stored session and '
      'goes once',
      () => withLegacy((server) async {
        final rig = await _legacyRig(server);
        // Hermes discarded the orphaned runtime; a resume mints another.
        server.liveRuntime = 'runtime-2';
        final sent = await rig.send('B');
        expect(sent, isTrue, reason: _dump(rig.chat));
        await _until(
          () => _countText(rig.chat, 'R:B') == 1 && !rig.chat.isStreaming,
          what: 'answer after the re-bind',
          timeout: const Duration(seconds: 10),
          dump: rig.chat,
        );
        expect(submitTargets(server), [
          LegacyTuiGatewayServer.runtime,
          'runtime-2',
        ]);
        expect(server.submitLog, hasLength(1), reason: 'admitted once');
        expect(rig.events, isNot(contains(ActiveChatEvent.error)));
        expect(_countText(rig.chat, 'B'), 1, reason: _dump(rig.chat));
      }),
    );

    test(
      '4007 session no longer live: refused before admission, re-bound and '
      'sent once',
      () => withLegacy((server) async {
        final rig = await _legacyRig(server);
        server.failNextSubmit = (
          code: 4007,
          message: 'session no longer live; retry resume',
        );
        final sent = await rig.send('B');
        expect(sent, isTrue, reason: _dump(rig.chat));
        await _until(
          () => _countText(rig.chat, 'R:B') == 1 && !rig.chat.isStreaming,
          what: 'answer after the retry',
          timeout: const Duration(seconds: 10),
          dump: rig.chat,
        );
        expect(server.calls('prompt.submit'), hasLength(2));
        expect(server.submitLog, hasLength(1), reason: 'admitted once');
        expect(rig.events, isNot(contains(ActiveChatEvent.error)));
      }),
    );

    for (final (code, message) in [
      (4001, 'permission denied'),
      (4007, 'session not found'),
    ]) {
      test(
        'unmarked prompt rejection $code does not rebind or resend',
        () => withLegacy((server) async {
          final rig = await _legacyRig(server);
          final resumes = server.calls('session.resume').length;
          server.failNextSubmit = (code: code, message: message);

          expect(await rig.send('B'), isFalse);

          expect(submitTargets(server), [LegacyTuiGatewayServer.runtime]);
          expect(server.calls('session.resume'), hasLength(resumes));
          expect(server.submitLog, isEmpty);
          expect(rig.chat.state, ChatPipelineState.failed);
          expect(rig.chat.desktopRuntimeSessionId, isNull);
        }),
      );
    }

    test(
      'Stop on a runtime id Hermes re-minted: re-attached through the '
      'roster and the live turn is interrupted (confirmed)',
      () => withLegacy((server) async {
        server.modelInterrupt = true;
        server.serveSubmits = false;
        final rig = await _legacyRig(server);
        expect(await rig.send('B'), isTrue);
        await _until(
          () => server.running,
          what: 'turn running',
          dump: rig.chat,
        );
        server.emit('message.delta', {'text': 'parcial'});
        await _until(
          () => rig.chat.assistantContent.contains('parcial'),
          what: 'streaming',
          dump: rig.chat,
        );
        // The running session lives on under another runtime id.
        server.liveRuntime = 'runtime-2';
        await rig.chat.stopSessionWork();
        await _until(
          () =>
              rig.chat.stopConfirmationState !=
                  StopConfirmationState.stopping &&
              rig.chat.stopConfirmationState !=
                  StopConfirmationState.retrying,
          what: 'stop settled',
          timeout: const Duration(seconds: 15),
          dump: rig.chat,
        );
        expect(server.interrupts, 1);
        expect(server.running, isFalse);
        expect(
          rig.chat.stopConfirmationState,
          isNot(StopConfirmationState.failed),
        );
      }),
    );
  });
}
