// SPDX-License-Identifier: MIT
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/active_chat_service.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/local_transcript_store.dart';
import 'package:hermes_android/core/services/sealed_local_files.dart';
import 'package:hermes_android/core/services/session_deletion.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/desktop_chat_socket.dart';
import 'support/in_memory_compression_restore_storage.dart';
import 'support/memory_sealed_files.dart';

SavedConnection _conn(String id) => SavedConnection(
  id: id,
  label: 'Unsaved fixture',
  host: 'example.invalid',
  port: 443,
  apiKey: 'fixture',
  useHttps: true,
  kind: InstanceKind.vps,
);

/// The locally kept replies the chat currently shows.
List<Map<String, dynamic>> _localReplies(ActiveChat chat) => chat.messages
    .where((m) => m['role'] == 'assistant' && m['content'] == 'Respuesta local')
    .toList();

Future<void> _waitFor(bool Function() condition) async {
  final deadline = DateTime.now().add(const Duration(seconds: 3));
  while (!condition() && DateTime.now().isBefore(deadline)) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  expect(condition(), isTrue);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final secureStore = <String, String>{};

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    LocalConversationCleanupFence.resetForTesting();
    secureStore.clear();
    MemorySealedFileIo.install();
    MemorySealedFileIo.of(SealedLocalFiles.transcripts).files.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
          (call) async {
            final args =
                (call.arguments as Map?)?.cast<String, dynamic>() ?? {};
            switch (call.method) {
              case 'read':
                return secureStore[args['key'] as String];
              case 'write':
                secureStore[args['key'] as String] = args['value'] as String;
                return null;
              case 'delete':
                secureStore.remove(args['key'] as String);
                return null;
              case 'readAll':
                return Map<String, String>.from(secureStore);
              case 'containsKey':
                return secureStore.containsKey(args['key'] as String);
            }
            return null;
          },
        );
  });

  ActiveChat chatFor(
    DesktopChatSocket socket, {
    required String connectionId,
    required String sessionId,
    required List<Map<String, dynamic>> Function() serverMessages,
  }) {
    final chat = ActiveChat(
      connection: _conn(connectionId),
      sessionId: sessionId,
      sessionTitle: 'Unsaved',
      sessionProfile: 'default',
      notifications: null,
      onTerminal: () {},
      desktopGateway: socket,
      storedMessageLoader: (_, _) async => serverMessages(),
      compressionRestoreStore: testCompressionRestoreStore(),
      terminalReconcileBudget: Duration.zero,
    )..smoothStreaming = false;
    return chat;
  }

  Future<void> sendAndComplete(
    ActiveChat chat,
    DesktopChatSocket socket,
    Map<String, dynamic> complete,
  ) async {
    expect(
      await chat.send(
        fullText: 'pregunta guardada',
        model: 'hermes-agent',
        history: const [],
      ),
      isTrue,
    );
    socket.emit('message.start');
    socket.emit('message.complete', complete);
    await _waitFor(
      () =>
          chat.messages.any(
            (m) => m['role'] == 'assistant' && m['content'] == complete['text'],
          ),
    );
  }

  test(
    'two unsaved replies with identical text from different turns both survive '
    'reconcile and reload',
    () async {
      final socket = DesktopChatSocket();
      addTearDown(socket.close);
      final serverMessages = <Map<String, dynamic>>[];
      final chat = chatFor(
        socket,
        connectionId: 'conn-unsaved-turns',
        sessionId: 'sess-unsaved-turns',
        serverMessages: () => serverMessages,
      );
      addTearDown(chat.dispose);

      List<Map<String, dynamic>> replies() => chat.messages
          .where(
            (m) =>
                m['role'] == 'assistant' && m['content'] == 'Respuesta local',
          )
          .toList();

      Future<void> sendUnsavedTurn(String prompt, int expected) async {
        expect(
          await chat.send(
            fullText: prompt,
            model: 'hermes-agent',
            history: const [],
          ),
          isTrue,
        );
        socket.emit('message.start');
        socket.emit('message.complete', const {
          'text': 'Respuesta local',
          'status': 'complete',
          'unsaved': 'disk',
        });
        await _waitFor(() => replies().length >= expected);
      }

      // Same prompt and same reply on two separate turns: they are two turns.
      await sendUnsavedTurn('repite', 1);
      await sendUnsavedTurn('repite', 2);
      expect(replies(), hasLength(2));
      expect(replies().every((m) => m['unsaved'] == true), isTrue);

      // Same-chat reconcile against a server transcript with only the saved
      // prompts must keep both local replies.
      serverMessages.addAll([
        {'id': 31, 'role': 'user', 'content': 'repite'},
        {'id': 32, 'role': 'user', 'content': 'repite'},
      ]);
      await chat.loadMessages(profile: 'default', passiveOnly: true);
      expect(replies(), hasLength(2));
      expect(replies().every((m) => m['unsaved'] == true), isTrue);

      // Reopening the chat restores both local replies from the sidecar.
      chat.dispose();
      final reloadSocket = DesktopChatSocket();
      addTearDown(reloadSocket.close);
      final reloaded = chatFor(
        reloadSocket,
        connectionId: 'conn-unsaved-turns',
        sessionId: 'sess-unsaved-turns',
        serverMessages: () => serverMessages,
      );
      addTearDown(reloaded.dispose);
      await reloaded.loadMessages(profile: 'default');
      // The sidecar read is real I/O and never holds the load's completion.
      await _waitFor(() => _localReplies(reloaded).length >= 2);
      final restored = _localReplies(reloaded);
      expect(restored, hasLength(2));
      expect(restored.every((m) => m['unsaved'] == true), isTrue);
    },
  );

  test(
    'an unsaved reply keeps its text locally, shows the marker, and survives '
    'reconcile and reload without duplicating the prompt or reply',
    () async {
      final socket = DesktopChatSocket();
      addTearDown(socket.close);
      final serverMessages = <Map<String, dynamic>>[
        {'id': 11, 'role': 'user', 'content': 'pregunta guardada'},
      ];
      final chat = chatFor(
        socket,
        connectionId: 'conn-unsaved',
        sessionId: 'sess-unsaved',
        serverMessages: () => serverMessages,
      );
      addTearDown(chat.dispose);

      await sendAndComplete(chat, socket, const {
        'text': 'Respuesta local',
        'status': 'complete',
        'unsaved': 'disk',
      });

      expect(chat.state, ChatPipelineState.completed);
      expect(
        chat.messages
            .where(
              (m) =>
                  m['role'] == 'assistant' && m['content'] == 'Respuesta local',
            )
            .toList(),
        hasLength(1),
      );
      expect(
        chat.messages
            .where((m) => m['role'] == 'assistant')
            .last['unsaved'],
        isTrue,
      );
      expect(
        chat.messages
            .where(
              (m) =>
                  m['role'] == 'user' && m['content'] == 'pregunta guardada',
            )
            .toList(),
        hasLength(1),
      );

      // The sidecar is in the existing local transcript store.
      final stored = await LocalTranscriptStore.load(
        'conn-unsaved',
        'sess-unsaved',
        profile: 'default',
      );
      expect(
        stored.any(
          (m) =>
              m['role'] == 'assistant' &&
              m['content'] == 'Respuesta local' &&
              m['unsaved'] == true,
        ),
        isTrue,
      );

      // Same-chat history reconciliation with a server transcript that has
      // only the saved prompt must not drop or duplicate either row.
      await chat.loadMessages(profile: 'default', passiveOnly: true);
      expect(
        chat.messages
            .where(
              (m) =>
                  m['role'] == 'assistant' && m['content'] == 'Respuesta local',
            )
            .toList(),
        hasLength(1),
      );
      expect(
        chat.messages
            .where(
              (m) =>
                  m['role'] == 'user' && m['content'] == 'pregunta guardada',
            )
            .toList(),
        hasLength(1),
      );
      expect(
        chat.messages.firstWhere(
          (m) =>
              m['role'] == 'assistant' && m['content'] == 'Respuesta local',
        )['unsaved'],
        isTrue,
      );

      // Reopen the chat: the local unsaved reply is merged back with the
      // server history, still once and still marked unsaved.
      chat.dispose();
      final reloadSocket = DesktopChatSocket();
      addTearDown(reloadSocket.close);
      final reloaded = chatFor(
        reloadSocket,
        connectionId: 'conn-unsaved',
        sessionId: 'sess-unsaved',
        serverMessages: () => serverMessages,
      );
      addTearDown(reloaded.dispose);
      await reloaded.loadMessages(profile: 'default');
      await _waitFor(() => _localReplies(reloaded).isNotEmpty);

      expect(
        reloaded.messages
            .where(
              (m) =>
                  m['role'] == 'assistant' && m['content'] == 'Respuesta local',
            )
            .toList(),
        hasLength(1),
      );
      expect(
        reloaded.messages
            .where(
              (m) =>
                  m['role'] == 'user' && m['content'] == 'pregunta guardada',
            )
            .toList(),
        hasLength(1),
      );
      expect(
        reloaded.messages.firstWhere(
          (m) =>
              m['role'] == 'assistant' && m['content'] == 'Respuesta local',
        )['unsaved'],
        isTrue,
      );

      // Even if the server saved neither row, reopening keeps the local pair.
      serverMessages.clear();
      final emptySocket = DesktopChatSocket();
      addTearDown(emptySocket.close);
      final emptyReload = chatFor(
        emptySocket,
        connectionId: 'conn-unsaved',
        sessionId: 'sess-unsaved',
        serverMessages: () => serverMessages,
      );
      addTearDown(emptyReload.dispose);
      await emptyReload.loadMessages(profile: 'default');
      await _waitFor(() => _localReplies(emptyReload).isNotEmpty);

      expect(
        emptyReload.messages
            .where(
              (m) =>
                  m['role'] == 'assistant' && m['content'] == 'Respuesta local',
            )
            .toList(),
        hasLength(1),
      );
      expect(
        emptyReload.messages
            .where(
              (m) =>
                  m['role'] == 'user' && m['content'] == 'pregunta guardada',
            )
            .toList(),
        hasLength(1),
      );
      expect(
        emptyReload.messages.firstWhere(
          (m) => m['role'] == 'assistant',
        )['unsaved'],
        isTrue,
      );
    },
  );

  test(
    'absent or false unsaved leaves the reply unmarked and stores nothing '
    'locally',
    () async {
      for (final (index, payload) in <(String, Map<String, dynamic>)>[
        ('absent', const {'text': 'Respuesta normal', 'status': 'complete'}),
        (
          'false',
          const {
            'text': 'Respuesta normal',
            'status': 'complete',
            'unsaved': false,
          },
        ),
      ]) {
        final socket = DesktopChatSocket();
        addTearDown(socket.close);
        final connectionId = 'conn-normal-$index';
        final sessionId = 'sess-normal-$index';
        final chat = chatFor(
          socket,
          connectionId: connectionId,
          sessionId: sessionId,
          serverMessages: () => [
            {'id': 21, 'role': 'user', 'content': 'pregunta guardada'},
            {'id': 22, 'role': 'assistant', 'content': payload['text']!},
          ],
        );
        addTearDown(chat.dispose);

        await sendAndComplete(chat, socket, payload);

        final reply = chat.messages.firstWhere(
          (m) => m['role'] == 'assistant',
        );
        expect(reply['content'], payload['text']);
        expect(reply.containsKey('unsaved'), isFalse, reason: index);
        final stored = await LocalTranscriptStore.load(
          connectionId,
          sessionId,
          profile: 'default',
        );
        expect(stored, isEmpty, reason: index);
      }
    },
  );
}
