import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/chat_draft_store.dart';
import 'package:hermes_android/core/services/session_deletion.dart';
import 'package:hermes_android/core/services/turn_outbox_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/memory_sealed_files.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SharedPreferences prefs;
  final secure = <String, String>{};

  setUp(() async {
    LocalConversationCleanupFence.resetForTesting();
    TurnOutboxStore.resetSerializationForTesting();
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    secure.clear();
    HookedSealedFileIo.install((_, _) async {});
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
  tearDown(MemorySealedFileIo.install);

  test('restores a draft in a new store instance', () async {
    await ChatDraftStore(prefs).save('server', 'chat', 'unfinished', const []);
    final restarted = ChatDraftStore(prefs);
    expect((await restarted.load('server', 'chat')).text, 'unfinished');
  });

  test('drafts are isolated by chat and profile', () async {
    final store = ChatDraftStore(prefs);
    await store.save('server', 'one', 'first', const [], profile: 'alice');
    await store.save('server', 'two', 'second', const [], profile: 'alice');
    await store.save('server', 'one', 'third', const [], profile: 'bob');
    expect((await store.load('server', 'one', profile: 'alice')).text, 'first');
    expect((await store.load('server', 'two', profile: 'alice')).text, 'second');
    expect((await store.load('server', 'one', profile: 'bob')).text, 'third');
    expect((await store.load('server', 'two', profile: 'bob')).text, isEmpty);
  });

  test('clearing a sent chat preserves other drafts', () async {
    final store = ChatDraftStore(prefs);
    await store.save('server', 'one', 'sent', const [], profile: 'alice');
    await store.save('server', 'two', 'keep', const [], profile: 'alice');
    await store.save('server', 'one', 'other profile', const [], profile: 'bob');
    await store.clear('server', 'one', profile: 'alice');
    expect((await store.load('server', 'one', profile: 'alice')).text, isEmpty);
    expect((await store.load('server', 'two', profile: 'alice')).text, 'keep');
    expect((await store.load('server', 'one', profile: 'bob')).text, 'other profile');
  });

  test('saving does not enqueue a turn', () async {
    // ChatDraftStore exposes storage operations, not a transport or send path.
    final outbox = TurnOutboxStore();
    expect(await outbox.loadForChat('server', 'chat'), isNull);
    await ChatDraftStore(prefs).save('server', 'chat', 'unsent', const []);
    expect(await outbox.loadForChat('server', 'chat'), isNull);
  });
}
