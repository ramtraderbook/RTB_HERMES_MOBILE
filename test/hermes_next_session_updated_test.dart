import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/active_chat_service.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/model_picker_loader.dart';
import 'package:hermes_android/core/services/tui_gateway_client.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'support/canonical_authority_server.dart';
import 'support/in_memory_compression_restore_storage.dart';
import 'support/test_api_client.dart';

class _RealHttp extends HttpOverrides {}

class _Dashboard extends DashboardClient {
  _Dashboard() : super(host: '127.0.0.1', port: 1, manualToken: 'unused');

  @override
  Future<DashboardWebSocketAuth> webSocketAuth() async =>
      const DashboardWebSocketAuth(queryName: 'ticket', credential: 'fixture');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<void> withChat(
    Future<void> Function(
      CanonicalAuthorityServer server,
      TuiGatewayClient gateway,
      ActiveChat chat,
    ) body, {
    Map<String, dynamic> info = const {},
    Map<String, dynamic> resumeModelFields = const {},
  }) => HttpOverrides.runZoned(() async {
    final server = await CanonicalAuthorityServer.start();
    addTearDown(server.close);
    server.sessionInfo.addAll(info);
    server.resumeModelFields.addAll(resumeModelFields);
    final connection = SavedConnection(
      id: 'hermes-next',
      label: 'Fixture',
      host: '127.0.0.1',
      port: server.server.port,
      dashboardUrl: 'http://127.0.0.1:${server.server.port}',
      apiKey: 'fixture',
      kind: InstanceKind.localhost,
    );
    final dashboard = _Dashboard();
    addTearDown(dashboard.close);
    final gateway = TuiGatewayClient(connection, dashboard: dashboard);
    addTearDown(gateway.close);
    final service = ActiveChatService(
      compressionRestoreStore: testCompressionRestoreStore(),
    );
    addTearDown(service.dispose);
    final chat = service.attach(
      connection: connection,
      sessionId: 's',
      sessionTitle: 'Fixture',
      api: testApiClient(
        baseUrl: 'http://127.0.0.1:${server.server.port}',
        httpClient: MockClient((_) async => http.Response('[]', 200)),
      ),
      desktopGateway: gateway,
      sessionProfile: 'work',
      attachDesktopRuntimeOnLoad: true,
      disableForegroundKeepAlive: true,
    );
    await chat.loadMessages();
    expect(await chat.ensureDesktopRuntime(), isTrue);
    await body(server, gateway, chat);
  }, createHttpClient: _RealHttp().createHttpClient);

  test('messaging resume exposes optional model and effort to the chat', () {
    return withChat((_, _, chat) async {
      expect(chat.effectiveSessionConfig.model, 'resume-model');
      expect(chat.effectiveSessionConfig.provider, 'resume-provider');
      expect(chat.effectiveSessionConfig.reasoningEffort, 'medium');
    }, resumeModelFields: const {
      'model': 'resume-model',
      'provider': 'resume-provider',
      'reasoning_effort': 'medium',
    });
  });

  test('session.updated projects only the active session’s committed values', () {
    return withChat((server, gateway, chat) async {
      expect(chat.effectiveSessionConfig.model, 'initial');
      expect(chat.effectiveSessionConfig.reasoningEffort, 'low');
      expect(chat.desktopRuntimeInfo.cwd, '/fixture');

      Future<void> publish(Map<String, dynamic> payload) async {
        final received = gateway.events.firstWhere(
          (event) => event.type == 'session.updated' && event.sessionId == 's',
        );
        server.publish('session.updated', payload);
        await received;
      }

      server.deliver({
        'jsonrpc': '2.0',
        'method': 'event',
        'params': {
          'type': 'session.updated',
          'session_id': 'other',
          'seq': 1,
          'payload': {'committed_model': 'foreign', 'reasoning_effort': 'high'},
        },
      });
      await publish({
        'session_id': 's',
        'operation': 'reasoning',
        'status': 'refused',
        'reason': 'invalid_params',
        'detail': 'Unavailable',
      });
      expect(chat.effectiveSessionConfig.model, 'initial');
      expect(chat.effectiveSessionConfig.reasoningEffort, 'low');

      final displayed = Completer<void>();
      final changes = chat.changes.listen((event) {
        if (event == ActiveChatEvent.sessionInfo &&
            chat.effectiveSessionConfig.model == 'committed' &&
            !displayed.isCompleted) {
          displayed.complete();
        }
      });
      addTearDown(changes.cancel);
      await publish({
        'session_id': 's',
        'committed_model': 'committed',
        'committed_provider': 'next-provider',
        'reasoning_effort': 'high',
        'payload': {'model': 'unconfirmed', 'reasoning': 'max'},
        'cwd': '/ignored',
      });
      expect(chat.effectiveSessionConfig.model, 'committed');
      expect(chat.effectiveSessionConfig.provider, 'next-provider');
      expect(chat.effectiveSessionConfig.reasoningEffort, 'high');
      expect(chat.desktopRuntimeInfo.cwd, '/fixture');
      await displayed.future.timeout(const Duration(seconds: 2));

      await publish({'session_id': 's', 'reasoning_effort': 'medium'});
      expect(chat.effectiveSessionConfig.model, 'committed');
      expect(chat.effectiveSessionConfig.reasoningEffort, 'medium');
      expect(server.framesOf('session.mutate'), isEmpty);
      expect(server.framesOf('model.switch'), isEmpty);
      expect(server.framesOf('config.set'), isEmpty);
    }, info: const {'model': 'initial', 'reasoning_effort': 'low', 'cwd': '/fixture'});
  });

  test('session model options retries 4064 once without sending a profile', () {
    return withChat((server, gateway, chat) async {
      server.modelOptionsRefusals = 1;
      final rows = await gateway.pickerUsage(
        runtimeSessionId: 's',
        profile: 'unrelated',
      );
      expect(rows.single.slug, 'session-provider');
      expect(server.framesOf('model.options').map((frame) => frame['params']), [
        for (var i = 0; i < 2; i++) {
          'session_id': 's',
          'explicit_only': true,
          'include_unconfigured': false,
          'picker_usage': true,
        },
      ]);
    });
  });

  test('repeated 4064 leaves the chat free to use its picker fallback', () {
    return withChat((server, _, chat) async {
      server.modelOptionsRefusals = 3;
      final catalog = await loadModelPickerCatalog(
        cache: ModelPickerCache(),
        key: ModelPickerCache.key('hermes-next', 'work'),
        sources: {
          ModelPickerSource.socket: () async {
            expect(await chat.loadDesktopModelCatalog(), isNull);
            return null;
          },
          ModelPickerSource.dashboard: () async => ModelPickerResult(
            info: const ModelActiveInfo(
              model: 'fallback-model',
              provider: 'fallback-provider',
              effectiveContextLength: 0,
            ),
            providers: [
              ModelProvider.fromJson({
                'slug': 'fallback-provider',
                'models': ['fallback-model'],
              }),
            ],
            source: ModelPickerSource.dashboard,
          ),
        },
      );
      expect(catalog.source, ModelPickerSource.dashboard);
      expect(catalog.providers.single.models, ['fallback-model']);
      expect(server.framesOf('model.options'), hasLength(2));
      expect(server.modelOptionsRefusals, 1);
    });
  });
}
