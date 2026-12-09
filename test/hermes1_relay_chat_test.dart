import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/active_chat_service.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/tui_gateway_client.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/in_memory_compression_restore_storage.dart';
import 'support/test_api_client.dart';

class _Ticket extends DashboardClient {
  _Ticket() : super(host: '127.0.0.1', port: 1, manualToken: 'unused');
  @override
  Future<DashboardWebSocketAuth> webSocketAuth() async =>
      const DashboardWebSocketAuth(queryName: 'ticket', credential: 'test');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('4513 before ready leaves send unsent and a later retry can send', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    var sockets = 0;
    var prompts = 0;
    server.listen((request) async {
      final socket = await WebSocketTransformer.upgrade(request);
      sockets++;
      if (sockets == 1) {
        await socket.close(4513, 'gateway unavailable');
        return;
      }
      socket.add(jsonEncode({'jsonrpc': '2.0', 'method': 'event', 'params': {'type': 'gateway.ready', 'payload': <String, dynamic>{}}}));
      await for (final raw in socket) {
        final frame = jsonDecode(raw as String) as Map<String, dynamic>;
        final method = frame['method'];
        if (method == 'prompt.submit') prompts++;
        final result = switch (method) {
          'gateway.capabilities' => {'per_session_exclusive_submit': true},
          'session.create' || 'session.resume' => {'session_id': 'runtime', 'stored_session_id': 'session-relay', 'created': false},
          _ => <String, dynamic>{},
        };
        if (frame['id'] != null) socket.add(jsonEncode({'jsonrpc': '2.0', 'id': frame['id'], 'result': result}));
      }
    });
    final connection = SavedConnection(id: 'relay-chat', label: 'relay', host: '127.0.0.1', port: 1, apiKey: '', dashboardUrl: 'http://127.0.0.1:${server.port}');
    final gateway = TuiGatewayClient(connection, dashboard: _Ticket(), heartbeatInterval: Duration.zero, reconnectBackoff: GatewayReconnectBackoff(random: () => 1, base: const Duration(milliseconds: 100)));
    final chat = ActiveChat(compressionRestoreStore: testCompressionRestoreStore(), connection: connection, sessionId: 'session-relay', sessionTitle: 'relay', notifications: null, onTerminal: () {}, api: testApiClient(baseUrl: 'http://127.0.0.1:1', httpClient: MockClient((_) async => http.Response('not found', 404))), desktopGateway: gateway, turnIdempotencyCapability: () async => false, allowUnownedDesktopSnapshotForTesting: true);
    addTearDown(() async { chat.dispose(); await gateway.close(); await server.close(force: true); });
    final first = await chat.send(fullText: 'relay prompt', model: 'hermes-agent', history: const []);
    expect(first, isFalse);
    expect(prompts, 0);
    expect(chat.isStreaming, isFalse);
    expect(chat.messages.where((row) => row['role'] == 'user' && row['content'] == 'relay prompt' && row['_optimistic'] == true), hasLength(1));
    expect(chat.messages.where((row) => row['role'] == 'assistant_error' && row['_prompt'] == 'relay prompt'), hasLength(1));
    await Future<void>.delayed(const Duration(milliseconds: 150));
    expect(chat.removeLatestFailedPromptProjection('relay prompt', allowLegacyContentPair: true), isTrue);
    final retry = await chat.send(fullText: 'relay prompt', model: 'hermes-agent', history: const []);
    expect(retry, isTrue);
    expect(prompts, 1);
    expect(chat.messages.where((row) => row['role'] == 'user' && row['content'] == 'relay prompt'), hasLength(1));
  });

  test('4514 reconnect reconciles a completed turn once', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final sockets = <WebSocket>[];
    final reconnected = Completer<void>();
    var submits = 0;
    server.listen((request) async {
      final socket = await WebSocketTransformer.upgrade(request);
      sockets.add(socket);
      socket.add(jsonEncode({'jsonrpc': '2.0', 'method': 'event', 'params': {'type': 'gateway.ready', 'payload': <String, dynamic>{}}}));
      if (sockets.length == 2) reconnected.complete();
      await for (final raw in socket) {
        final frame = jsonDecode(raw as String) as Map<String, dynamic>;
        final method = frame['method'];
        if (method == 'prompt.submit') submits++;
        final result = switch (method) {
          'gateway.capabilities' => {'per_session_exclusive_submit': true},
          'session.create' || 'session.resume' => {'session_id': 'runtime', 'stored_session_id': 'session-relay-lost', 'created': false},
          'session.active_list' => {'sessions': <dynamic>[]},
          _ => <String, dynamic>{},
        };
        if (frame['id'] != null) socket.add(jsonEncode({'jsonrpc': '2.0', 'id': frame['id'], 'result': result}));
      }
    });
    final connection = SavedConnection(id: 'relay-chat-lost', label: 'relay', host: '127.0.0.1', port: 1, apiKey: '', dashboardUrl: 'http://127.0.0.1:${server.port}');
    final gateway = TuiGatewayClient(connection, dashboard: _Ticket(), heartbeatInterval: Duration.zero, reconnectBackoff: GatewayReconnectBackoff(random: () => 1, base: const Duration(milliseconds: 100)));
    var loads = 0;
    final chat = ActiveChat(compressionRestoreStore: testCompressionRestoreStore(), connection: connection, sessionId: 'session-relay-lost', sessionTitle: 'relay', notifications: null, onTerminal: () {}, api: testApiClient(baseUrl: 'http://127.0.0.1:1', httpClient: MockClient((_) async => http.Response('not found', 404))), desktopGateway: gateway, turnIdempotencyCapability: () async => false, allowUnownedDesktopSnapshotForTesting: true, storedMessageLoader: (_, _) async { await reconnected.future; loads++; return const [{'message_id': 'one', 'role': 'user', 'content': 'question'}, {'message_id': 'two', 'role': 'assistant', 'content': 'answer'}]; });
    addTearDown(() async { chat.dispose(); await gateway.close(); await server.close(force: true); });
    expect(await chat.send(fullText: 'question', model: 'hermes-agent', history: const []), isTrue);
    expect(submits, 1);
    await sockets.first.close(4514, 'gateway lost');
    final reconnect = gateway.connect();
    final deadline = DateTime.now().add(const Duration(seconds: 5));
    while ((chat.state != ChatPipelineState.completed || sockets.length < 2) && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    await reconnect;
    expect(sockets.length, greaterThanOrEqualTo(2));
    expect(loads, greaterThan(0));
    expect(chat.state, ChatPipelineState.completed);
    expect(chat.messages.where((row) => row['role'] == 'user' && row['content'] == 'question'), hasLength(1));
    expect(chat.messages.where((row) => row['role'] == 'assistant' && row['content'] == 'answer'), hasLength(1));
    expect(submits, 1);
  });
}
