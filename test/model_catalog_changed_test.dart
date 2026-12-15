// Hermes 1.0.4 broadcasts `model_catalog.changed` when a profile's cached
// model catalog manifest is replaced (tui_gateway/contracts/events.py:
// "an open model picker re-reads model.options"). The chat's cached picker
// inventory and the desktop catalog cache must not keep offering the old
// model list, and an open sheet must know to read again.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/models/desktop_model_catalog.dart';
import 'package:hermes_android/core/models/desktop_session_snapshot.dart';
import 'package:hermes_android/core/services/active_chat_service.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/model_picker_loader.dart';
import 'package:hermes_android/core/services/tui_gateway_client.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'support/in_memory_compression_restore_storage.dart';
import 'support/test_api_client.dart';

/// Same minimal fake as the background-task suite: only what `ActiveChat`
/// needs to reach a live desktop runtime and let a `TuiGatewayEvent` through.
class _FakeGateway
    implements HermesDesktopGateway, HermesDesktopSessionLifecycleGateway {
  final StreamController<TuiGatewayEvent> _events =
      StreamController<TuiGatewayEvent>.broadcast();

  @override
  Stream<TuiGatewayEvent> get events => _events.stream;

  @override
  bool get isConnected => true;

  @override
  Future<void> connect() async {}

  @override
  Future<DesktopSessionBinding> resumeSession(
    String storedSessionId, {
    String profile = '',
    List<Map<String, dynamic>> seedMessages = const [],
    String model = '',
  }) async => DesktopSessionBinding(
    runtimeSessionId: 'runtime-catalog',
    storedSessionId: storedSessionId,
    created: false,
  );

  @override
  Future<DesktopSessionSnapshot> resumeExisting(
    String storedSessionId, {
    String profile = '',
    bool omitMessages = false,
    bool deferHistory = false,
  }) async => DesktopSessionSnapshot.fromJson(
    {
      'session_id': 'runtime-catalog',
      'session_key': storedSessionId,
      'message_count': 0,
      'hydrating': false,
      'messages': <Object>[],
    },
    requestedStoredSessionId: storedSessionId,
    created: false,
    method: 'session.resume',
  );

  @override
  Future<DesktopSessionSnapshot> createForFirstSubmit({
    String profile = '',
    List<Map<String, dynamic>> seedMessages = const [],
    String model = '',
  }) => throw StateError('must not create');

  @override
  Future<void> submitPrompt(String runtimeSessionId, String text) async {}

  @override
  Future<void> steer(String runtimeSessionId, String text) async {}

  @override
  Future<void> interrupt(String runtimeSessionId) async {}

  @override
  Future<void> resolveApproval(
    String runtimeSessionId,
    String choice, {
    bool resolveAll = false,
    String? requestId,
  }) async {}

  @override
  Future<void> close() async {
    if (!_events.isClosed) await _events.close();
  }

  void emit(String type, Map<String, dynamic> payload, {String sessionId = ''}) =>
      _events.add(TuiGatewayEvent(type: type, sessionId: sessionId, payload: payload));
}

final _connection = SavedConnection(
  id: 'conn-catalog',
  label: 'Catalog',
  host: 'example.invalid',
  port: 443,
  apiKey: 'test-key',
  useHttps: true,
  kind: InstanceKind.vps,
);

ModelPickerResult _result() => ModelPickerResult(
  info: const ModelActiveInfo(
    model: 'old-model',
    provider: 'p',
    effectiveContextLength: 0,
  ),
  providers: const [
    ModelProvider(
      slug: 'p',
      name: 'P',
      isCurrent: true,
      authenticated: true,
      authType: '',
      oauthProviderId: '',
      keyEnv: '',
      warning: '',
      models: ['old-model'],
    ),
  ],
  source: ModelPickerSource.socket,
);

Future<void> _settle() async {
  for (var i = 0; i < 4; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _FakeGateway gateway;
  late ActiveChatService service;
  late ActiveChat chat;
  late List<ActiveChatEvent> events;
  const profile = 'default';
  final pickerKey = ModelPickerCache.key(_connection.id, profile);

  setUp(() async {
    gateway = _FakeGateway();
    service = ActiveChatService(
      compressionRestoreStore: testCompressionRestoreStore(),
    );
    chat = service.attach(
      connection: _connection,
      sessionId: 'stored-catalog',
      sessionTitle: 'Catalog',
      api: testApiClient(
        baseUrl: 'https://example.invalid',
        httpClient: MockClient((_) async => http.Response('unused', 500)),
      ),
      desktopGateway: gateway,
      sessionProfile: profile,
      attachDesktopRuntimeOnLoad: true,
      allowUnownedDesktopSnapshotForTesting: true,
    );
    events = [];
    chat.changes.listen(events.add);
    // Loading the chat subscribes to the gateway's global events.
    await chat.loadMessages();
    await _settle();
  });

  tearDown(() async {
    chat.dispose();
    service.dispose();
  });

  void seedCaches({required String model}) {
    service.modelPickerCache.write(pickerKey, _result());
    service.modelCatalogCache.write(
      _connection.id,
      profile,
      DesktopModelCatalog(currentModel: model, currentProvider: 'p'),
    );
  }

  test('model_catalog.changed invalidates the cached model lists', () async {
    seedCaches(model: 'old-model');
    expect(service.modelPickerCache.peek(pickerKey)!.fresh, isTrue);
    expect(service.modelCatalogCache.read(_connection.id, profile), isNotNull);

    gateway.emit('model_catalog.changed', const {'profile': profile});
    await _settle();

    final cached = service.modelPickerCache.peek(pickerKey);
    expect(cached, isNotNull, reason: 'stale entry stays for instant paint');
    expect(cached!.fresh, isFalse, reason: 'the next open re-reads model.options');
    expect(service.modelCatalogCache.read(_connection.id, profile), isNull);
    expect(events, contains(ActiveChatEvent.modelCatalogChanged));
  });

  test('model_catalog.changed reaches the chat without a session id', () async {
    seedCaches(model: 'old-model');
    // ChangeSignalPayload names no session: a global broadcast.
    gateway.emit('model_catalog.changed', const {});
    await _settle();
    expect(events, contains(ActiveChatEvent.modelCatalogChanged));
    expect(service.modelPickerCache.peek(pickerKey)!.fresh, isFalse);
  });

  test('an unrelated global event leaves the model caches fresh', () async {
    seedCaches(model: 'old-model');
    gateway.emit('skills.changed', const {});
    await _settle();
    expect(events, isNot(contains(ActiveChatEvent.modelCatalogChanged)));
    expect(service.modelPickerCache.peek(pickerKey)!.fresh, isTrue);
    expect(service.modelCatalogCache.read(_connection.id, profile), isNotNull);
  });
}
