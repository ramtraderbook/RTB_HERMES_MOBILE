import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/screens/profile_flows.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/tui_gateway_client.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../../support/profile_model_fakes.dart';
import '../../support/rpc_frame_helpers.dart';

class _Auth extends DashboardClient {
  _Auth() : super(host: 'hermes.local', manualToken: 'test');

  @override
  Future<DashboardWebSocketAuth> webSocketAuth() async =>
      const DashboardWebSocketAuth(queryName: 'ticket', credential: 'test');
}

class _Socket implements WebSocketChannel {
  final incoming = StreamController<dynamic>();
  final Map<String, dynamic> Function(String, Map<String, dynamic>) handle;

  _Socket(this.handle) {
    incoming.add(
      jsonEncode({
        'jsonrpc': '2.0',
        'method': 'event',
        'params': {'type': 'gateway.ready', 'payload': <String, dynamic>{}},
      }),
    );
  }

  @override
  Future<void> get ready async {}

  @override
  Stream<dynamic> get stream => incoming.stream;

  @override
  late final WebSocketSink sink = _Sink((data) {
    final frame = Map<String, dynamic>.from(jsonDecode(data as String) as Map);
    if (isClientCapabilitiesFrame(frame)) {
      incoming.add(jsonEncode(clientCapabilitiesResponse(frame)));
      return;
    }
    incoming.add(
      jsonEncode({
        'jsonrpc': '2.0',
        'id': frame['id'],
        'result': handle(
          frame['method'] as String,
          Map<String, dynamic>.from(frame['params'] as Map),
        ),
      }),
    );
  });

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Sink implements WebSocketSink {
  final void Function(dynamic) send;
  final doneGate = Completer<void>();

  _Sink(this.send);

  @override
  void add(dynamic data) => send(data);

  @override
  Future<void> get done => doneGate.future;

  @override
  Future<void> close([int? code, String? reason]) async {
    if (!doneGate.isCompleted) doneGate.complete();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final class _RecordingCreate extends FakeIdentityGateway {
  Map<String, Object?>? created;

  @override
  Future<void> createProfileNative({
    required String name,
    String? cloneFrom,
    String description = '',
    String soul = '',
    String model = '',
    String provider = '',
    bool noSkills = false,
    bool shareAuth = true,
  }) async {
    created = {
      'name': name,
      'cloneFrom': cloneFrom,
      'noSkills': noSkills,
      'shareAuth': shareAuth,
    };
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('createProfileNative sends a fresh profiles.create map', () async {
    Map<String, dynamic>? sent;
    final client = TuiGatewayClient(
      SavedConnection(
        id: 'fresh',
        label: 'Fresh',
        host: 'hermes.local',
        useHttps: true,
        port: 8642,
        apiKey: '',
      ),
      dashboard: _Auth(),
      channelFactory: (_, _) => _Socket((method, params) {
        expect(method, 'profiles.create');
        sent = params;
        return {'ok': true};
      }),
    );
    addTearDown(client.close);

    await client.createProfileNative(name: 'nova');

    expect(sent, {
      'name': 'nova',
      'description': '',
      'clone_from_default': false,
      'no_skills': true,
      'share_auth': false,
      'mirror_credentials': false,
    });
    expect(sent!.containsKey('clone_from'), isFalse);
    expect(sent!.containsKey('keep_skills'), isFalse);
  });

  test('a picked skill is keep_skills and an unpicked one is not', () async {
    Map<String, dynamic>? sent;
    final client = TuiGatewayClient(
      SavedConnection(
        id: 'fresh-skills',
        label: 'Fresh',
        host: 'hermes.local',
        useHttps: true,
        port: 8642,
        apiKey: '',
      ),
      dashboard: _Auth(),
      channelFactory: (_, _) => _Socket((method, params) {
        expect(method, 'profiles.create');
        sent = params;
        return {'ok': true};
      }),
    );
    addTearDown(client.close);

    FreshCreateKeepSkills.stage(client, ['web']);
    await client.createProfileNative(name: 'nova');

    expect(sent, {
      'name': 'nova',
      'description': '',
      'clone_from_default': false,
      'no_skills': true,
      'keep_skills': ['web'],
      'share_auth': false,
      'mirror_credentials': false,
    });
    expect(sent!['keep_skills'], isNot(contains('memory')));
    expect(sent!.containsKey('clone_from'), isFalse);
  });

  testWidgets('openCreateProfile submits the fresh sentinel with share off', (
    tester,
  ) async {
    final gateway = _RecordingCreate();
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: Strings.localizationsDelegates,
        supportedLocales: Strings.supportedLocales,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => openCreateProfile(
                context,
                connection: SavedConnection(
                  id: 'fresh-ui',
                  label: 'Fresh',
                  host: '127.0.0.1',
                  port: 9,
                  apiKey: 'k',
                  dashboardUrl: 'http://127.0.0.1:9',
                ),
                existing: const {'default'},
                gateway: gateway,
                modelOptionsLoader: (_) async => const [],
              ),
              child: const Text('New'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('New'));
    for (var frame = 0; frame < 20; frame++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    final name = find.descendant(
      of: find.byKey(const ValueKey('bot-create-name')),
      matching: find.byType(TextField),
    );
    await tester.ensureVisible(name);
    await tester.enterText(name, 'nova');
    await tester.pump();
    final submit = find.byKey(const ValueKey('bot-create-submit'));
    await tester.ensureVisible(submit);
    await tester.tap(submit);
    for (var frame = 0; frame < 20; frame++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    expect(gateway.created?['cloneFrom'], isNull);
    expect(gateway.created?['noSkills'], isTrue);
    expect(gateway.created?['shareAuth'], isFalse);
  });
}
