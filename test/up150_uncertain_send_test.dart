// SPDX-License-Identifier: MIT
import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:hermes_android/core/models/prepared_turn.dart';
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

/// A chat with a durable outbox, sending as ChatScreen sends a composer turn.
class _DurableRig {
  _DurableRig(this.rig, this.outbox, {this.sessionId = 's'});
  final _Rig rig;
  final TurnOutboxStore outbox;
  final String sessionId;
  ActiveChat get chat => rig.chat;

  PreparedTurn prepared(String text, String turnId) {
    final now = DateTime.now().millisecondsSinceEpoch;
    return PreparedTurn(
      connectionId: 'c',
      sessionId: sessionId,
      clientTurnId: turnId,
      createdAtMs: now,
      updatedAtMs: now,
      text: text,
      fullText: text,
      desktopText: text,
      attachments: const [],
      model: 'm',
      profile: 'default',
      state: PreparedTurnState.prepared,
    );
  }

  Future<bool> send(PreparedTurn turn) async {
    await outbox.save(turn);
    return chat.send(
      fullText: turn.fullText,
      model: 'm',
      history: const [],
      profile: 'default',
      delivery: ActiveTurnDelivery(prepared: turn, store: outbox),
    );
  }

  Future<PreparedTurn?> stored(String turnId) async {
    for (final t in await outbox.loadAllForChat(
      'c',
      sessionId,
      profile: 'default',
    )) {
      if (t.clientTurnId == turnId) return t;
    }
    return null;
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

/// The legacy rig with a durable outbox, sending as ChatScreen does.
Future<_DurableRig> _legacyDurableRig(LegacyTuiGatewayServer server) async {
  final lifecycle = LocalConversationCleanupFence.beginLifecycle(
    connectionId: 'c',
    profile: 'default',
    sessionId: LegacyTuiGatewayServer.stored,
  );
  expect(LocalConversationCleanupFence.rehydrate(lifecycle), isTrue);
  final rig = await _legacyRig(server, lifecycle: lifecycle);
  return _DurableRig(
    rig,
    TurnOutboxStore(lifecycle: lifecycle),
    sessionId: LegacyTuiGatewayServer.stored,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final secure = <String, String>{};
  setUp(() {
    LocalConversationCleanupFence.resetForTesting();
    TurnOutboxStore.resetSerializationForTesting();
    SharedPreferences.setMockInitialValues({});
    secure.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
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
  tearDown(() => MemorySealedFileIo.install(clearFiles: true));

  group('M2 prompt.submit written, reply lost (legacy)', () {
    test(
      'the server runs it: the chat follows the session and shows the '
      'answer once, with no send failure and no second submit',
      () => HttpOverrides.runZoned(() async {
        final server = await LegacyTuiGatewayServer.start();
        addTearDown(server.close);
        server.serveDelay = const Duration(milliseconds: 600);
        final d = await _legacyDurableRig(server);
        final chat = d.chat;
        server.loseNextSubmitReply = true;
        final sent = await d.send(d.prepared('B', 'turn-b'));
        await _until(
          () => _countText(chat, 'R:B') == 1 && !chat.isStreaming,
          what: 'answer shown',
          timeout: const Duration(seconds: 20),
          dump: chat,
        );
        await _settle();
        expect(sent, isTrue, reason: _dump(chat));
        expect(d.rig.events, isNot(contains(ActiveChatEvent.error)));
        expect(chat.state, isNot(ChatPipelineState.failed));
        expect(_countText(chat, 'B'), 1, reason: _dump(chat));
        expect(server.calls('prompt.submit'), hasLength(1));
      }, createHttpClient: _RealHttp().createHttpClient),
    );
  });

  test(
    'M2 legacy: lost before admission while another surface runs a turn '
    'stays unconfirmed',
    () => HttpOverrides.runZoned(() async {
      final server = await LegacyTuiGatewayServer.start();
      addTearDown(server.close);
      final d = await _legacyDurableRig(server);
      final rig = d.rig;
      server.serveSubmits = false;
      // The request never reaches Hermes; another surface starts a turn.
      server.dropNextSubmit = () {
        server.rows.add({
          'id': server.nextRowId(),
          'role': 'user',
          'content': 'other',
        });
        server.running = true;
        server.inflightUser = 'other';
      };
      final sent = await d.send(d.prepared('B', 'turn-b'));
      expect(sent, isFalse, reason: _dump(rig.chat));
      expect(server.submitLog, isEmpty);
      expect((await d.stored('turn-b'))?.state, PreparedTurnState.ambiguous);
      // The chat keeps showing the running turn (another surface's); the
      // send is not claimed by it.
      expect(server.calls('prompt.submit'), hasLength(1));
    }, createHttpClient: _RealHttp().createHttpClient),
  );
}
