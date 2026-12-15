// SPDX-License-Identifier: MIT
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:hermes_android/core/models/attachment_draft.dart';
import 'package:hermes_android/core/models/prepared_turn.dart';
import 'package:hermes_android/core/services/active_chat_service.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/session_deletion.dart';
import 'package:hermes_android/core/services/sealed_local_files.dart';
import 'package:hermes_android/core/services/tui_gateway_client.dart';
import 'package:hermes_android/core/services/turn_outbox_store.dart';

import 'support/canonical_authority_server.dart';
import 'support/in_memory_compression_restore_storage.dart';
import 'support/memory_sealed_files.dart';
import 'support/remove_test_dir.dart';

class _RealHttp extends HttpOverrides {}

Future<void> _until(bool Function() condition) async {
  final deadline = DateTime.now().add(const Duration(seconds: 30));
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) fail('Timed out waiting for reconnect');
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    LocalConversationCleanupFence.resetForTesting();
    TurnOutboxStore.resetSerializationForTesting();
    SharedPreferences.setMockInitialValues({});
    MemorySealedFileIo.install();
    final secure = <String, String>{};
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'), (call) async {
        final args = (call.arguments as Map).cast<String, dynamic>();
        switch (call.method) {
          case 'read': return secure[args['key']];
          case 'readAll': return Map<String, String>.of(secure);
          case 'write': secure[args['key']] = args['value'];
          case 'delete': secure.remove(args['key']);
        }
        return null;
      },
    );
  });

  for (final kind in ['image', 'audio', 'video']) {
    for (final mode in ['reconnect', 'same', 'recreate']) {
      final image = kind == 'image';
      final reconnect = mode != 'same';
      test('$kind ${mode == 'same' ? 'same connection does not restage' : '$mode restages'}', () => HttpOverrides.runZoned(() async {
        final server = await CanonicalAuthorityServer.start();
        server.connectionScopedAttachmentPaths = true;
        addTearDown(server.close);
        final temp = await Directory.systemTemp.createTemp('restage-');
        addTearDown(() => removeTestDir(temp));
        final name = image ? 'photo.png' : kind == 'video' ? 'clip.mp4' : 'recording.mp3';
        final mime = image ? 'image/png' : kind == 'video' ? 'video/mp4' : 'audio/mpeg';
        final file = File('${temp.path}/$name');
        await file.writeAsBytes([1, 2, 3]);
        final connection = SavedConnection(kind: InstanceKind.localhost, id: 'c', label: 'fixture', host: '127.0.0.1', port: server.server.port, dashboardUrl: 'http://127.0.0.1:${server.server.port}', apiKey: 'fixture');
        late TuiGatewayClient gateway;
        ActiveChatService createService() => ActiveChatService(compressionRestoreStore: testCompressionRestoreStore(), desktopGatewayFactory: (c) => gateway = TuiGatewayClient(c));
        var service = createService();
        addTearDown(() => service.dispose());
        final lifecycle = LocalConversationCleanupFence.beginLifecycle(connectionId: 'c', profile: 'default', sessionId: 's');
        expect(LocalConversationCleanupFence.rehydrate(lifecycle), isTrue);
        var chat = service.attach(connection: connection, sessionId: 's', sessionTitle: 'fixture', sessionProfile: 'default', localConversationLifecycle: lifecycle, disableForegroundKeepAlive: true);
        expect(await chat.ensureDesktopRuntime(acquireForExplicitAction: true), isTrue);
        final String oldPath;
        if (image) {
          oldPath = (await gateway.attachImageBytes('s', filename: name, contentBase64: 'AQID')).path!;
        } else {
          oldPath = (await gateway.attachMediaBytes(sessionId: 's', filename: name, bytes: [1, 2, 3])).path!;
        }
        final now = DateTime.now().millisecondsSinceEpoch;
        final attachment = AttachmentDraft(localId: 'a', type: image ? AttachmentType.image : AttachmentType.document, name: name, mimeType: mime, sizeBytes: 3, localPath: file.path, uploadState: AttachmentUploadState.attached, remoteSessionId: 's', remoteTransport: AttachmentRemoteTransport.desktop, remoteRef: oldPath);
        final prepared = PreparedTurn(connectionId: 'c', sessionId: 's', clientTurnId: 'turn', createdAtMs: now, updatedAtMs: now, text: 'hello', fullText: 'hello', desktopText: 'hello', attachments: [attachment], model: 'm', profile: 'default', state: PreparedTurnState.prepared);
        final store = TurnOutboxStore(lifecycle: lifecycle);
        await store.save(prepared);
        final delivery = ActiveTurnDelivery(prepared: prepared, store: store);
        if (mode == 'recreate') {
          final oldGateway = gateway;
          service.dispose();
          service = createService();
          chat = service.attach(connection: connection, sessionId: 's', sessionTitle: 'fixture', sessionProfile: 'default', localConversationLifecycle: lifecycle, disableForegroundKeepAlive: true);
          expect(await chat.ensureDesktopRuntime(acquireForExplicitAction: true), isTrue);
          expect(identical(oldGateway, gateway), isFalse);
        } else if (reconnect) {
          final resumes = server.framesOf('session.resume').length;
          await server.sockets.last.close();
          await _until(() => server.sockets.length > 1 && server.framesOf('session.resume').length > resumes);
        }
        expect(await chat.send(fullText: 'hello', model: 'm', history: const [], profile: 'default', delivery: delivery), isTrue);
        final method = image ? 'image.attach_bytes' : 'media.attach_bytes';
        expect(server.framesOf(method), hasLength(reconnect ? 2 : 1));
        expect(server.framesOf('prompt.submit'), hasLength(1));
        final expectedPath = oldPath.replaceFirst('/1/', reconnect ? '/2/' : '/1/');
        expect(server.submittedAttachments.single, [{'path': expectedPath, 'mime': mime}]);
        if (reconnect) {
          expect(server.submittedAttachments.single.toString(), isNot(contains(oldPath)));
          final methods = server.frames.map((f) => f['method']).toList();
          expect(methods.lastIndexOf('session.resume'), lessThan(methods.lastIndexOf(method)));
          expect(methods.lastIndexOf(method), lessThan(methods.indexOf('prompt.submit')));
        }
      }, createHttpClient: _RealHttp().createHttpClient));
    }
  }

  test('reconnect between two attachments restages the first', () => HttpOverrides.runZoned(() async {
    final server = await CanonicalAuthorityServer.start();
    server.connectionScopedAttachmentPaths = true;
    addTearDown(server.close);
    final temp = await Directory.systemTemp.createTemp('restage-two-');
    addTearDown(() => removeTestDir(temp));
    final connection = SavedConnection(kind: InstanceKind.localhost, id: 'c', label: 'fixture', host: '127.0.0.1', port: server.server.port, dashboardUrl: 'http://127.0.0.1:${server.server.port}', apiKey: 'fixture');
    final service = ActiveChatService(compressionRestoreStore: testCompressionRestoreStore());
    addTearDown(service.dispose);
    final lifecycle = LocalConversationCleanupFence.beginLifecycle(connectionId: 'c', profile: 'default', sessionId: 's');
    expect(LocalConversationCleanupFence.rehydrate(lifecycle), isTrue);
    final chat = service.attach(connection: connection, sessionId: 's', sessionTitle: 'fixture', sessionProfile: 'default', localConversationLifecycle: lifecycle, disableForegroundKeepAlive: true);
    expect(await chat.ensureDesktopRuntime(acquireForExplicitAction: true), isTrue);
    final attachments = <AttachmentDraft>[];
    for (final name in ['first.png', 'second.png']) {
      final file = File('${temp.path}/$name');
      await file.writeAsBytes([1, 2, 3]);
      attachments.add(AttachmentDraft(localId: name, type: AttachmentType.image, name: name, mimeType: 'image/png', sizeBytes: 3, localPath: file.path));
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    final prepared = PreparedTurn(connectionId: 'c', sessionId: 's', clientTurnId: 'two', createdAtMs: now, updatedAtMs: now, text: 'hello', fullText: 'hello', desktopText: 'hello', attachments: attachments, model: 'm', profile: 'default', state: PreparedTurnState.prepared);
    final store = TurnOutboxStore(lifecycle: lifecycle);
    await store.save(prepared);
    final io = MemorySealedFileIo.of(SealedLocalFiles.outbox);
    var dropped = false;
    io.beforeWrite = (_) async {
      if (!dropped && server.framesOf('image.attach_bytes').length == 1) {
        dropped = true;
        await server.sockets.last.close();
        await _until(() => server.sockets.length > 1);
      }
    };
    addTearDown(() => io.beforeWrite = null);
    final delivery = ActiveTurnDelivery(prepared: prepared, store: store);
    expect(await chat.send(fullText: 'hello', model: 'm', history: const [], profile: 'default', delivery: delivery), isTrue);
    expect(dropped, isTrue);
    expect(server.framesOf('image.attach_bytes'), hasLength(3));
    expect(server.framesOf('prompt.submit'), hasLength(1));
    expect(server.submittedAttachments.single, unorderedEquals([
      {'path': '/home/ana/cache/images/2/first.png', 'mime': 'image/png'},
      {'path': '/home/ana/cache/images/2/second.png', 'mime': 'image/png'},
    ]));
    final methods = server.frames.map((f) => f['method']).toList();
    expect(methods.lastIndexOf('session.resume'), lessThan(methods.lastIndexOf('image.attach_bytes')));
    expect(methods.lastIndexOf('image.attach_bytes'), lessThan(methods.indexOf('prompt.submit')));
  }, createHttpClient: _RealHttp().createHttpClient));
}
