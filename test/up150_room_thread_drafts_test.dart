import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:hermes_android/core/bots/ui/room/room_gateway.dart';
import 'package:hermes_android/core/bots/ui/room/room_launcher.dart';
import 'package:hermes_android/core/bots/ui/room/room_prefs.dart';
import 'package:hermes_android/core/bots/ui/room/room_screen.dart';
import 'package:hermes_android/core/bots/ui/room/room_thread_drafts.dart';
import 'package:hermes_android/core/models/attachment_draft.dart';
import 'package:hermes_android/core/models/hosted_groups.dart';
import 'package:hermes_android/core/services/chat_draft_store.dart';
import 'package:hermes_android/core/theme/app_theme.dart';
import 'package:hermes_android/core/widgets/chat/console_composer.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'bots/room/room_fixtures.dart';

void main() {
  test('parked drafts reopen separately without appearing in chat lists', () async {
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    ChatDraftRoomStore open({String profile = 'default'}) => ChatDraftRoomStore(
      store: ChatDraftStore(prefs),
      connectionId: 'draft-test',
      profile: profile,
      sessionId: 'mob-room-test',
    );
    final writer = open();
    await writer.save('active', threadId: 'thread-2');
    await Future.wait([
      writer.saveParked(null, 'in the room'),
      open().saveParked('thread-1', 'in the thread'),
    ]);
    final reopened = open();
    expect((await reopened.load()).text, 'active');
    expect(await reopened.loadParked(null), 'in the room');
    expect(await reopened.loadParked('thread-1'), 'in the thread');
    expect(await open(profile: 'other').loadParked('thread-1'), isEmpty);
    expect(await ChatDraftStore(prefs).listForConnection('draft-test'), isEmpty);
    await reopened.saveParked('thread-1', '');
    expect(await open().loadParked('thread-1'), isEmpty);
    expect(await open().loadParked(null), 'in the room');
  });

  testWidgets('room words are parked while a thread with its own answers', (tester) async {
    final drafts = _ThreadDrafts(parked: {'thread-1': 'borrador del hilo'});
    await _pumpRoom(tester, drafts);
    await tester.enterText(_field, 'texto de la sala');
    await tester.pump();
    await _reply(tester);
    expect(_text(tester), '@builder borrador del hilo');
    expect(drafts.parked, {null: 'texto de la sala'});
    await _leave(tester);
    expect(_text(tester), 'texto de la sala');
    expect(drafts.parked, {'thread-1': '@builder borrador del hilo'});
    expect(drafts.threadId, isNull);
  });

  testWidgets('restored active words never overwrite words already parked', (tester) async {
    final drafts = _ThreadDrafts(parked: {'thread-1': 'aparcado'}, text: 'en la caja', threadId: 'thread-1');
    await _pumpRoom(tester, drafts);
    expect(_text(tester), 'en la caja');
    await _leave(tester);
    expect(_text(tester), 'en la caja');
    expect(drafts.parked, {'thread-1': 'aparcado'});
  });

  testWidgets('words follow the composer if the thread has nothing parked', (tester) async {
    final drafts = _ThreadDrafts();
    await _pumpRoom(tester, drafts);
    await tester.enterText(_field, 'sigue');
    await tester.pump();
    await _reply(tester);
    expect(_text(tester), '@builder sigue');
    expect(drafts.parked, isEmpty);
    expect(drafts.threadId, 'thread-1');
  });
}

Finder get _field => find.descendant(of: find.byType(ConsoleComposer), matching: find.byType(TextField));
String _text(WidgetTester tester) => tester.widget<TextField>(_field).controller!.text;

Future<void> _reply(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('room-reply-message.member-2')));
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('room-thread-banner')), findsOneWidget);
}

Future<void> _leave(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('room-thread-leave')));
  await tester.pumpAndSettle();
}

final class _ThreadDrafts implements RoomDraftStore, RoomThreadDraftStore {
  final Map<String?, String> parked;
  String text;
  String? threadId;

  _ThreadDrafts({Map<String?, String>? parked, this.text = '', this.threadId}) : parked = {...?parked};

  @override
  Future<RoomDraft> load() async => (
    text: text,
    threadId: threadId,
    preparedId: null,
    preparedText: null,
    files: const <AttachmentDraft>[],
    missingFiles: const <String>[],
  );

  @override
  Future<void> save(String text, {String? threadId, String? preparedId, String? preparedText, List<AttachmentDraft> files = const []}) async {
    this.text = text;
    this.threadId = threadId;
  }

  @override
  Future<void> clear({required String preparedId}) async {}

  @override
  Future<void> retire(List<AttachmentDraft> files) async {}

  @override
  Future<String> loadParked(String? threadId) async => parked[threadId] ?? '';

  @override
  Future<void> saveParked(String? threadId, String text) async {
    if (text.trim().isEmpty) {
      parked.remove(threadId);
    } else {
      parked[threadId] = text;
    }
  }
}

final class _FakeTimer implements Timer {
  @override
  void cancel() {}
  @override
  bool get isActive => true;
  @override
  int get tick => 0;
}

final class _Gateway implements RoomGateway {
  final HostedGroupRoom room;
  final HostedGroupLogPage log;
  _Gateway(this.room, this.log);

  @override
  Future<HostedGroupWorkspaceReadback> read(HostedGroupRoom room) async => HostedGroupWorkspaceReadback(room: this.room, log: log, capabilityGeneration: 1);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> _pumpRoom(WidgetTester tester, RoomDraftStore drafts) async {
  final seq = EventSeq();
  final u = seq.user('¿quién mira esto?');
  final log = buildLog([u, seq.member('m-builder', 'builder', 'yo', u['event_id'] as String)]);
  final room = buildRoom(latestSeq: log.latestSeq);
  await tester.pumpWidget(MaterialApp(
    localizationsDelegates: Strings.localizationsDelegates,
    supportedLocales: Strings.supportedLocales,
    locale: const Locale('es'),
    theme: AppTheme.hermesRedDark,
    home: RoomScreen(
      room: room,
      log: log,
      gateway: _Gateway(room, log),
      capabilities: const RoomCapabilities(canSend: true),
      profileFor: (_) => null,
      prefs: MemoryRoomPrefs(),
      drafts: drafts,
      pollTimer: (_, _) => _FakeTimer(),
      clock: () => DateTime.fromMillisecondsSinceEpoch(1790000400 * 1000),
    ),
  ));
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}
