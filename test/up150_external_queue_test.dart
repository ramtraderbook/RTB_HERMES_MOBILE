// Adapted from upstream P1 and the mounted legacy-reopen regression.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/models/desktop_session_snapshot.dart';
import 'package:hermes_android/core/services/active_chat_service.dart';
import 'package:hermes_android/core/services/session_reconciler.dart';

import 'support/a11y_main_screen_harness.dart';

const _queued = 'Siguiente en cola';
const _placeholder = {
  'role': 'user',
  'text': _queued,
  'display_metadata': {'_queued_prompt': true},
};

Map<String, dynamic> _payload({bool messages = true, bool queued = true}) => {
  if (messages)
    'messages': [
      {'role': 'user', 'text': 'Pregunta previa'},
      {'role': 'assistant', 'text': 'Respuesta previa'},
      _placeholder,
    ],
  'inflight': {
    'user': 'Turno en curso',
    'assistant': 'Respuesta viva',
    'streaming': true,
  },
  if (queued) 'queued': {'user': _queued},
  'running': true,
  'status': 'working',
};

DesktopSessionSnapshot _snapshot(Map<String, dynamic> payload) =>
    DesktopSessionSnapshot.fromJson(
      {...payload, 'session_id': 'runtime', 'session_key': 'stored'},
      requestedStoredSessionId: 'stored',
      created: false,
      method: 'session.resume',
    );

void main() {
  test('P1: only one marked stand-in is replaced, never a real same-text row', () {
    const reconciler = DesktopSessionReconciler();
    final snapshot = _snapshot({
      ..._payload(),
      'messages': [
        {'role': 'user', 'text': _queued},
        {'role': 'assistant', 'text': 'Respuesta previa'},
        _placeholder,
      ],
    });
    final projection = reconciler.project(snapshot);
    expect(projection.queuedUser, _queued);
    expect(projection.messagesNewestFirst.where((row) => row['content'] == _queued), hasLength(1));
    final withoutQueue = reconciler.project(_snapshot(_payload(queued: false)));
    expect(withoutQueue.queuedUser, isNull);
    expect(withoutQueue.messagesNewestFirst.where((row) => row['content'] == _queued), hasLength(1));
  });

  test('P1: a REST placeholder is replaced when resume omits messages', () {
    final standIn = normalizeTranscriptMessageForDisplay({
      'role': 'user',
      'content': _queued,
      'display_metadata': '{"_queued_prompt":true}',
    })!;
    final projection = const DesktopSessionReconciler().project(
      _snapshot(_payload(messages: false)),
      fallbackNewestFirst: [standIn],
    );
    expect(projection.queuedUser, _queued);
    expect(projection.messagesNewestFirst.where((row) => row['content'] == _queued), isEmpty);
  });

  testWidgets(
    'legacy reopen: server-queued row is drawn once below the live reply',
    timeout: const Timeout(Duration(seconds: 30)),
    (tester) async {
      installA11yPlatformMocks();
      addTearDown(clearA11yPlatformMocks);
      final gateway = A11yDesktopGateway(resumePayload: _payload());
      ActiveChat? mountedChat;
      try {
        await pumpA11yChat(
          tester,
          textScale: 1,
          desktopGateway: gateway,
          onChat: (value) => mountedChat = value,
        );
        final chat = mountedChat!;
        await tester.pump(const Duration(milliseconds: 200));
        expect(
          chat.isStreaming,
          isTrue,
          reason: 'resumeCalls=${gateway.resumeCalls} state=${chat.state} '
              'loaded=${chat.messagesLoaded} runtime=${chat.desktopRuntimeSessionId}',
        );
        gateway.emit('message.delta', const {'text': ' y tokens nuevos'});
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pump(const Duration(milliseconds: 300));

        final reply = find.textContaining('tokens nuevos', findRichText: true);
        final queued = find.text(_queued);
        expect(reply, findsWidgets);
        expect(queued, findsOneWidget);
        expect(
          tester.getTopLeft(queued).dy,
          greaterThan(tester.getTopLeft(reply.first).dy),
        );
        expect(chat.messages.first['role'], 'assistant');
        expect(
          chat.messages.where((row) => row['content'] == _queued),
          hasLength(1),
        );
        gateway.emit('message.complete', const {
          'text': 'Respuesta viva y tokens nuevos',
        });
        await tester.pump(const Duration(milliseconds: 500));
      } finally {
        await tester.pumpWidget(const SizedBox());
        mountedChat?.dispose();
        final closed = gateway.close();
        await tester.pump(const Duration(minutes: 6));
        await closed;
      }
      expect(tester.takeException(), isNull);
    },
  );
}
