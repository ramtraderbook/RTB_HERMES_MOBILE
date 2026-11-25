import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/models/core_read.dart';
import 'package:hermes_android/core/services/cache_settings.dart';
import 'package:hermes_android/core/services/chat_draft_store.dart';
import 'package:hermes_android/core/services/cold_start_store.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/session_repository.dart';
import 'package:hermes_android/core/services/tui_gateway_client.dart';
import 'package:hermes_android/core/utils/byte_bounded_lru_cache.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/rpc_frame_helpers.dart';
import '../../support/test_api_client.dart';

/// S12 (§8): server history is authoritative; the device cache is a bounded
/// read/state surface; offline work is a draft, not an execution; history and
/// the session library are paged; stop completes only on a server result;
/// reconnect resumes the same session and does not mint another.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('S12 server history is authoritative', () {
    test('a later server page replaces the cached row and drops omissions', () async {
      var generation = 0;
      final methods = <String>[];
      final dashboard = _dashboard(
        MockClient((request) async {
          methods.add(request.method);
          generation += 1;
          final rows = generation == 1
              ? [_row(1, title: 'cached title'), _row(2)]
              : [_row(1, title: 'server title')];
          return _page(rows, total: rows.length, limit: 20, offset: 0);
        }),
      );
      final gateway = _gateway(MockClient((_) async => http.Response('{}', 500)));
      final repository = SessionRepository(dashboard, gateway);
      addTearDown(() {
        repository.close();
        dashboard.close();
        gateway.close();
      });

      final first = await repository.refresh(const SessionLibraryQuery());
      expect(first.sessions, hasLength(2));
      expect(first.source, SessionLibrarySource.dashboard);

      final second = await repository.refresh(const SessionLibraryQuery());
      expect(second.sessions.map((row) => row.id), ['session-1']);
      expect(second.sessions.single.title, 'server title');
      expect(second.exhaustive, isTrue);
      expect(methods, everyElement('GET'));
    });

    test('a dashboard miss keeps the gateway listing non-exhaustive', () async {
      final dashboard = _dashboard(
        MockClient((_) async => http.Response('down', 503)),
      );
      final gateway = _gateway(
        MockClient((request) async {
          expect(request.method, 'GET');
          expect(request.url.queryParameters['min_messages'], '0');
          return _page([_row(7, title: 'gateway row')], total: 1, limit: 100);
        }),
      );
      final repository = SessionRepository(dashboard, gateway);
      addTearDown(() {
        repository.close();
        dashboard.close();
        gateway.close();
      });

      final snapshot = await repository.refresh(const SessionLibraryQuery());
      expect(snapshot.source, SessionLibrarySource.gateway);
      expect(snapshot.exhaustive, isFalse);
      expect(snapshot.sessions.single.title, 'gateway row');
      expect(snapshot.completeGatewayListing, isNotNull);
    });

    test('session.history returns the server rows and does not create a session', () async {
      final server = await _script();
      final client = server.client;
      await client.connect();
      final page = await client.sessionHistory(sessionId: 'runtime-1');
      expect(page.messages.single['text'], 'server-turn');
      expect(page.paginationProvided, isFalse);
      expect(server.methods, ['session.history']);
    });

    test('a history read while down does not dial or invent messages', () async {
      final server = await _script();
      await expectLater(
        server.client.sessionHistory(sessionId: 'runtime-1'),
        throwsA(
          isA<TuiGatewayRpcError>().having(
            (error) => error.failureKind,
            'failureKind',
            TuiGatewayRpcFailureKind.connectionLost,
          ),
        ),
      );
      expect(server.methods, isEmpty);
    });
  });

  group('S12 cache is read/state only, size-limited and LRU', () {
    test('message pages come from the server one window at a time', () async {
      final seen = <String>[];
      final api = testApiClient(
        httpClient: MockClient((request) async {
          seen.add(request.url.toString());
          final offset = int.parse(request.url.queryParameters['offset']!);
          final limit = int.parse(request.url.queryParameters['limit']!);
          expect(request.method, 'GET');
          return http.Response(
            jsonEncode({
              'session_id': 'stored-1',
              'messages': [
                {'role': 'user', 'content': 'page-$offset'},
              ],
              'pagination': {'limit': limit, 'offset': offset, 'returned': 1},
            }),
            200,
          );
        }),
      );
      addTearDown(api.close);

      final first = await api.getMessagesPage('stored-1', limit: 9000, offset: 0);
      final second = await api.getMessagesPage('stored-1', limit: 2, offset: 2);
      expect(first.messages.single['content'], 'page-0');
      expect(first.limit, 500);
      expect(second.messages.single['content'], 'page-2');
      expect(second.messages, isNot(contains(first.messages.single)));
      expect(seen, hasLength(2));
      expect(seen.first, contains('limit=500'));
      expect(seen.last, contains('offset=2'));
      await expectLater(
        api.getMessagesPage('stored-1', offset: -1),
        throwsA(isA<CoreReadException>()),
      );
    });

    test('library refresh reads one bounded page, then the next offset', () async {
      final offsets = <int>[];
      final dashboard = _dashboard(
        MockClient((request) async {
          expect(request.method, 'GET');
          final offset = int.parse(request.url.queryParameters['offset']!);
          final limit = int.parse(request.url.queryParameters['limit']!);
          offsets.add(offset);
          expect(limit, 10);
          return _page(
            [for (var i = 0; i < 10; i++) _row(offset + i)],
            total: 40,
            limit: limit,
            offset: offset,
          );
        }),
      );
      final gateway = _gateway(MockClient((_) async => http.Response('{}', 500)));
      final repository = SessionRepository(dashboard, gateway);
      addTearDown(() {
        repository.close();
        dashboard.close();
        gateway.close();
      });

      final first = await repository.refresh(const SessionLibraryQuery(pageSize: 1));
      expect(first.sessions, hasLength(10));
      expect(first.exhaustive, isFalse);
      final second = await repository.loadNext();
      expect(offsets, [0, 10]);
      expect(second.sessions, hasLength(20));
      expect(second.exhaustive, isFalse);
    });

    test('failed search reads the retained list and does not call it complete', () async {
      final dashboard = _dashboard(
        MockClient((request) async {
          if (request.url.path.endsWith('/search')) {
            return http.Response('down', 503);
          }
          return _page([_row(1, title: 'Alpha notes'), _row(2)], total: 2);
        }),
      );
      final gateway = _gateway(MockClient((_) async => http.Response('{}', 500)));
      final repository = SessionRepository(dashboard, gateway);
      addTearDown(() {
        repository.close();
        dashboard.close();
        gateway.close();
      });
      await repository.refresh(const SessionLibraryQuery());
      final local = await repository.search('alpha');
      expect(local.source, SessionLibrarySource.local);
      expect(local.exhaustive, isFalse);
      expect(local.sessions.single.id, 'session-1');
    });

    test('an entry over the byte budget is refused and the least recent is evicted', () {
      final cache = ByteBoundedLruCache<String, String>(
        maxEntries: 2,
        maxBytes: 5,
        sizeOf: (key, value) => value.length,
      );
      cache.put('huge', '123456');
      expect(cache.length, 0);
      cache.put('a', 'aa');
      cache.put('b', 'bb');
      cache.lookup('a');
      cache.put('c', 'c');
      expect(cache.keysOldestFirstForTesting, ['a', 'c']);
      expect(cache.bytes, lessThanOrEqualTo(5));
    });

    test('cached chats evict the least recently saved tail past the size limit', () async {
      SharedPreferences.setMockInitialValues({});
      final settings = CacheSettings(await SharedPreferences.getInstance());
      await settings.setMaxChats(10);
      final store = ColdStartStore(
        storage: _MemoryTails(),
        settings: settings,
        nowMs: () => 1_700_000_000_000,
      );
      for (var i = 0; i < 12; i++) {
        await _saveTail(store, 's$i');
      }
      await _saveTail(store, 's2');
      await _saveTail(store, 's12');
      final ids = (await store.loadTails()).map((tail) => tail.storedSessionId);
      expect(ids, hasLength(10));
      expect(ids, containsAll(['s2', 's12']));
      expect(ids, isNot(contains('s0')));
      expect(ids, isNot(contains('s3')));
      expect(ids.first, 's12');
    });
  });

  group('S12 offline is a draft, not an execution', () {
    setUp(_mockSecureStorage);

    test('a saved draft stays local and is not an admitted turn', () async {
      final prefs = await SharedPreferences.getInstance();
      final store = ChatDraftStore(prefs);
      final saved = await store.save(
        'conn-offline',
        'mob-draft-1',
        'unsent note',
        const [],
        profile: 'research',
      );
      expect(saved, isTrue);
      final loaded = await store.load(
        'conn-offline',
        'mob-draft-1',
        profile: 'research',
      );
      expect(loaded.text, 'unsent note');
      expect(loaded.submittedTurnClientTurnId, isNull);
      expect(loaded.preparedTurnClientTurnId, isNull);
      final session = (await store.listForConnection('conn-offline')).single.toSession(
        fallbackTitle: 'Draft',
      );
      expect(session.id, 'mob-draft-1');
      expect(session.source, 'mobile-draft');
      expect(session.hasLocalDraft, isTrue);
      expect(session.messageCount, 0);
      expect(session.isActive, isFalse);
      expect(session.profile, 'research');
    });
  });

  group('S12 stop, recovery and canonical reuse', () {
    setUp(() {
      GatewayReconnectBackoff.debugBaseOverride = const Duration(milliseconds: 1);
    });
    tearDown(() {
      GatewayReconnectBackoff.debugBaseOverride = null;
    });

    test('reconnect backoff stays inside the foreground cap', () {
      final backoff = GatewayReconnectBackoff(
        random: () => 1,
        base: GatewayReconnectBackoff.baseDelay,
      );
      expect(backoff.nextDelay(), GatewayReconnectBackoff.baseDelay);
      Duration last = Duration.zero;
      for (var i = 0; i < 12; i++) {
        last = backoff.nextDelay();
      }
      expect(last, GatewayReconnectBackoff.foregroundCap);
      backoff.markHealthy();
      expect(backoff.attempt, 0);
      expect(backoff.nextDelay(), GatewayReconnectBackoff.baseDelay);
    });

    test('stop is not done until the server acknowledges it', () async {
      final server = await _script(holdInterrupt: true);
      final client = server.client;
      await client.connect();
      final pending = client.interrupt('runtime-1');
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(server.methods, contains('session.interrupt'));
      server.releaseInterrupt();
      await pending;
      expect(server.methods, isNot(contains('session.create')));
    });

    test('a socket drop is not a cancel, and recovery resumes the same session', () async {
      final server = await _script(dropInterrupt: true);
      final client = server.client;
      await client.connect();
      final resumed = await client.resumeExisting('stored-1');
      expect(resumed.created, isFalse);
      expect(resumed.storedSessionId, 'stored-1');
      expect(resumed.runtimeSessionId, 'runtime-1');

      await expectLater(
        client.interrupt('runtime-1'),
        throwsA(
          isA<TuiGatewayRpcError>().having(
            (error) => error.failureKind,
            'failureKind',
            TuiGatewayRpcFailureKind.connectionLost,
          ),
        ),
      );
      await expectLater(
        client.sessionHistory(sessionId: 'runtime-1'),
        throwsA(isA<TuiGatewayRpcError>()),
      );

      DesktopSessionBinding? again;
      for (var attempt = 0; attempt < 20 && again == null; attempt++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        try {
          again = await client.resumeExisting('stored-1');
        } on TuiGatewayRpcError {
          again = null;
        }
      }
      expect(again, isNotNull);
      expect(again!.created, isFalse);
      expect(again.storedSessionId, 'stored-1');
      final page = await client.sessionHistory(sessionId: 'runtime-1');
      expect(page.messages.single['text'], 'server-turn');
      expect(server.methods.where((method) => method == 'session.create'), isEmpty);
      expect(server.methods.where((method) => method == 'session.resume'), hasLength(2));
    });

    test('an interrupt error is not treated as a stop', () async {
      final server = await _script(
        onCall: (method, params) {
          if (method == 'session.interrupt') {
            throw const _RpcReject(-32000, 'still running');
          }
          return null;
        },
      );
      await server.client.connect();
      await expectLater(
        server.client.interrupt('runtime-1'),
        throwsA(isA<TuiGatewayRpcError>()),
      );
      expect(server.methods, contains('session.interrupt'));
      expect(server.methods, isNot(contains('session.create')));
    });

    test('not_interrupted is not an interrupt and does not mint a session', () async {
      final server = await _script(
        onCall: (method, params) {
          if (method == 'session.interrupt') {
            return {'status': 'not_interrupted', 'interrupted': false};
          }
          return null;
        },
      );
      await server.client.connect();
      await expectLater(
        server.client.interrupt('runtime-1'),
        throwsA(isA<TuiGatewayRpcError>()),
      );
      expect(server.methods, ['session.interrupt']);
      expect(server.methods, isNot(contains('session.create')));
    });

    test('the canonical chat is looked up and pinned without session.create', () async {
      final chats = <Map<String, dynamic>>[
        {
          'id': 'stored-bot',
          'resolved_id': 'stored-bot',
          'title': 'Bot Chat',
        },
      ];
      var botMeta = <String, dynamic>{'title': 'Infra', 'shape': 'cloud'};
      final server = await _script(
        onCall: (method, params) {
          switch (method) {
            case 'session.list':
              expect(params['title'], 'Bot Chat');
              expect(params['profile'], 'infra');
              expect(params['include_hidden'], isTrue);
              return {'sessions': chats};
            case 'profiles.list':
              return {
                'profiles': [
                  {
                    'name': 'infra',
                    'ui_meta': {'hermes-bots': Map<String, dynamic>.from(botMeta)},
                  },
                ],
              };
            case 'session.title':
              expect(params['title'], 'Bot Chat');
              return {'pending': false, 'title': 'Bot Chat'};
            case 'session.set_hidden':
              return {'hidden': true};
            case 'profiles.configure':
              final uiMeta = Map<String, dynamic>.from(params['ui_meta'] as Map);
              botMeta = Map<String, dynamic>.from(uiMeta['hermes-bots'] as Map);
              return {
                'ok': true,
                'applied': {'ui_meta': true},
              };
            default:
              return null;
          }
        },
      );
      final client = server.client;
      final found = await client.findBotChatByTitle('infra');
      expect(found?.id, 'stored-bot');
      final again = await client.findBotChatByTitle('infra');
      expect(again?.id, found?.id);

      await client.persistCanonicalBotChat(
        profile: 'infra',
        runtimeSessionId: 'runtime-bot',
        storedSessionId: 'stored-bot',
      );
      await client.persistCanonicalBotChat(
        profile: 'infra',
        runtimeSessionId: 'runtime-bot',
        storedSessionId: 'stored-bot',
      );
      await expectLater(
        client.persistCanonicalBotChat(
          profile: 'infra',
          runtimeSessionId: 'runtime-other',
          storedSessionId: 'stored-other',
        ),
        throwsA(
          isA<TuiGatewayRpcError>().having(
            (error) => error.message,
            'message',
            'Canonical Bot Chat pin changed concurrently',
          ),
        ),
      );
      expect(server.methods, isNot(contains('session.create')));
      expect(
        server.methods.where((method) => method == 'session.title'),
        hasLength(2),
      );
    });
  });
}

Map<String, dynamic> _row(int index, {String title = ''}) => {
  'id': 'session-$index',
  '_lineage_root_id': 'root-$index',
  'title': title.isEmpty ? 'Conversation $index' : title,
  'preview': 'Preview $index',
  'model': 'model-a',
  'source': 'mobile',
  'message_count': 2,
  'started_at': 1000 + index,
  'last_active': 2000 + index,
  'archived': false,
};

http.Response _page(
  List<Map<String, dynamic>> rows, {
  required int total,
  int limit = 20,
  int offset = 0,
}) => http.Response(
  jsonEncode({
    'sessions': rows,
    'total': total,
    'limit': limit,
    'offset': offset,
  }),
  200,
);

DashboardClient _dashboard(http.Client client) => DashboardClient(
  host: '127.0.0.1',
  port: 9119,
  manualToken: 'dashboard-token',
  httpClientOverride: client,
);

ApiClient _gateway(http.Client client) => testApiClient(
  baseUrl: 'http://127.0.0.1:8642',
  httpClient: client,
);

Future<void> _saveTail(ColdStartStore store, String id) => store.saveTail(
  connectionId: 'c',
  profile: 'default',
  storedSessionId: id,
  routeSessionId: id,
  aliases: {id},
  newestFirst: [
    {'id': 1, 'role': 'user', 'content': id},
  ],
);

final class _MemoryTails implements ColdStartStorage {
  final Map<String, String> values = {};
  final Map<String, Uint8List> files = {};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async => values[key] = value;

  @override
  Future<void> delete(String key) async => values.remove(key);

  @override
  Future<Iterable<String>> keys() async => values.keys.toList();

  @override
  Future<Uint8List?> readFile(String name) async => files[name];

  @override
  Future<void> writeFile(String name, Uint8List bytes) async {
    files[name] = Uint8List.fromList(bytes);
  }

  @override
  Future<void> deleteFile(String name) async => files.remove(name);

  @override
  Future<List<String>> fileNames() async => files.keys.toList();
}

void _mockSecureStorage() {
  SharedPreferences.setMockInitialValues({});
  final secureStore = <String, String>{};
  TestWidgetsFlutterBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(
        const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
        (call) async {
          final args = (call.arguments as Map?)?.cast<String, dynamic>() ?? {};
          switch (call.method) {
            case 'write':
              secureStore[args['key'] as String] = args['value'] as String;
              return null;
            case 'read':
              return secureStore[args['key'] as String];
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
}

final class _RpcReject implements Exception {
  const _RpcReject(this.code, this.message);
  final int code;
  final String message;
}

final class _Script {
  _Script(this.server, this.client);
  final HttpServer server;
  final TuiGatewayClient client;
  final List<String> methods = [];
  Completer<void>? _holdInterrupt;
  bool dropInterrupt = false;
  bool holdInterrupt = false;
  Map<String, dynamic>? Function(String method, Map<String, dynamic> params)?
  onCall;

  void releaseInterrupt() {
    final held = _holdInterrupt;
    if (held != null && !held.isCompleted) held.complete();
  }

  Future<void> close() async {
    releaseInterrupt();
    await client.close();
    await server.close(force: true);
  }
}

class _TicketDashboard extends DashboardClient {
  _TicketDashboard() : super(host: '127.0.0.1', port: 1, manualToken: 'unused');

  @override
  Future<DashboardWebSocketAuth> webSocketAuth() async =>
      const DashboardWebSocketAuth(queryName: 'ticket', credential: 's12');
}

Future<_Script> _script({
  bool dropInterrupt = false,
  bool holdInterrupt = false,
  Map<String, dynamic>? Function(String method, Map<String, dynamic> params)?
  onCall,
}) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final client = TuiGatewayClient(
    SavedConnection(
      id: 's12',
      label: 'S12',
      host: '127.0.0.1',
      port: 8642,
      apiKey: 'owner-key',
      dashboardUrl: 'http://127.0.0.1:${server.port}',
    ),
    dashboard: _TicketDashboard(),
  );
  final script = _Script(server, client)
    ..dropInterrupt = dropInterrupt
    ..holdInterrupt = holdInterrupt
    ..onCall = onCall;
  if (holdInterrupt) script._holdInterrupt = Completer<void>();
  server.listen((request) async {
    final socket = await WebSocketTransformer.upgrade(request);
    socket.add(
      jsonEncode({
        'jsonrpc': '2.0',
        'method': 'event',
        'params': {'type': 'gateway.ready', 'payload': <String, dynamic>{}},
      }),
    );
    await for (final raw in socket) {
      final frame = jsonDecode(raw as String) as Map<String, dynamic>;
      if (isClientCapabilitiesFrame(frame)) {
        socket.add(jsonEncode(clientCapabilitiesResponse(frame)));
        continue;
      }
      final method = frame['method'] as String;
      final params = Map<String, dynamic>.from(
        (frame['params'] as Map?) ?? const <String, dynamic>{},
      );
      script.methods.add(method);
      if (method == 'session.interrupt' && script.dropInterrupt) {
        await socket.close();
        return;
      }
      if (method == 'session.interrupt' && script.holdInterrupt) {
        await script._holdInterrupt!.future;
      }
      final Object result;
      try {
        result =
            script.onCall?.call(method, params) ??
            _defaultResult(method, params);
      } on _RpcReject catch (error) {
        socket.add(
          jsonEncode({
            'jsonrpc': '2.0',
            'id': frame['id'],
            'error': {'code': error.code, 'message': error.message},
          }),
        );
        continue;
      }
      socket.add(
        jsonEncode({'jsonrpc': '2.0', 'id': frame['id'], 'result': result}),
      );
    }
  });
  addTearDown(script.close);
  return script;
}

Map<String, dynamic> _defaultResult(String method, Map<String, dynamic> params) {
  switch (method) {
    case 'gateway.capabilities':
      return {'per_session_exclusive_submit': true};
    case 'session.resume':
      return {
        'session_id': 'runtime-1',
        'stored_session_id': params['session_id'],
        'status': 'idle',
        'running': false,
      };
    case 'session.history':
      return {
        'count': 1,
        'messages': [
          {'role': 'assistant', 'text': 'server-turn', 'row_id': 7},
        ],
      };
    case 'session.interrupt':
      return {'status': 'interrupted', 'interrupted': true};
    default:
      return <String, dynamic>{};
  }
}
