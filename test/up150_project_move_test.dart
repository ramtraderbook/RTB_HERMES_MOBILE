import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/models/desktop_control_center.dart';
import 'package:hermes_android/core/models/session_workspace_move.dart';
import 'package:hermes_android/core/screens/session_list_screen.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/session_repository.dart';
import 'package:hermes_android/core/services/shared_gateway_pool.dart';
import 'package:hermes_android/core/services/tui_gateway_client.dart';
import 'package:hermes_android/core/theme/app_theme.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/test_api_client.dart';

final class _MoveGateway extends TuiGatewayClient {
  _MoveGateway(super.connection);

  final moves = <(String, String, String?)>[];

  @override
  Future<ProjectTreeSnapshot> projectTree({String? profile}) async =>
      ProjectTreeSnapshot.fromJson({
        'projects': [
          {'id': 'p-beta', 'label': 'Beta', 'path': '/srv/work/beta'},
        ],
      });

  @override
  Future<SessionWorkspaceMoveResult> moveSessionWorkspace({
    required String sessionKey,
    required String cwd,
    String? profile,
  }) async {
    moves.add((sessionKey, cwd, profile));
    return SessionWorkspaceMoveResult(cwd: cwd);
  }

  @override
  Future<void> close() async {}
}

void main() {
  testWidgets('a stored chat only moves after confirming the destination', (tester) async {
    SharedPreferences.setMockInitialValues({});
    const storage = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(storage, (call) async =>
        call.method == 'readAll' ? <String, String>{} : null);
    addTearDown(() => messenger.setMockMethodCallHandler(storage, null));
    SharedGatewayPool.debugDefaultLinger = Duration.zero;
    addTearDown(() => SharedGatewayPool.debugDefaultLinger = null);
    tester.view.physicalSize = const Size(412, 892);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final prefs = await SharedPreferences.getInstance();
    final manager = await ConnectionManager.create(prefs);
    final connection = SavedConnection(
      id: 'up150-project-move',
      label: 'Hermes QA',
      host: '127.0.0.1',
      port: 8642,
      apiKey: 'fixture',
      dashboardUrl: 'http://127.0.0.1:9119',
      kind: InstanceKind.vps,
    );
    final gateway = _MoveGateway(connection);
    final dashboardReads = <String>[];
    final api = testApiClient(
      baseUrl: 'http://127.0.0.1:8642',
      connectionId: connection.id,
      httpClient: MockClient((_) async => http.Response('{}', 200)),
    );
    final dashboard = DashboardClient(
      host: '127.0.0.1',
      port: 9119,
      manualToken: 'fixture',
      httpClientOverride: MockClient((request) async {
        dashboardReads.add(request.url.path);
        return request.url.path == '/api/sessions'
          ? http.Response(jsonEncode({
              'sessions': [
                {
                  'id': 'stored-aaaa-1111',
                  '_lineage_root_id': 'stored-aaaa-1111',
                  'title': 'Trip plan',
                  'preview': '',
                  'model': 'model-a',
                  'source': 'mobile',
                  'profile': 'default',
                  'message_count': 2,
                  'cwd': '/srv/work/alpha',
                  'started_at': 1791978600,
                  'last_active': 1791979200,
                  'ended_at': 1791979200,
                  'is_active': false,
                  'archived': false,
                },
              ],
              'total': 1,
              'limit': 50,
              'offset': 0,
            }), 200)
          : http.Response('{}', 404);
      }),
    );
    final repo = SessionRepository(dashboard, api);
    addTearDown(repo.close);
    addTearDown(dashboard.close);
    await tester.pumpWidget(MaterialApp(
      locale: const Locale('en'),
      localizationsDelegates: Strings.localizationsDelegates,
      supportedLocales: Strings.supportedLocales,
      theme: AppTheme.fromId('dark'),
      home: SessionListScreen(
        connection: connection,
        connManager: manager,
        clientOverride: api,
        repositoryOverride: repo,
        gatewayFactory: (_) => gateway,
        clockOverride: () => DateTime(2026, 10, 14, 14),
      ),
    ));
    for (var i = 0; i < 80 && find.text('Trip plan').evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 25));
    }
    expect(find.text('Trip plan'), findsOneWidget, reason: 'Dashboard reads: $dashboardReads');
    Future<void> pickBeta() async {
      await tester.longPress(find.text('Trip plan'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Move to project'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Beta'));
      await tester.pumpAndSettle();
    }
    await pickBeta();
    expect(find.text('Change this chat’s folder to /srv/work/beta?'), findsOneWidget);
    expect(gateway.moves, isEmpty);
    await tester.tap(find.text('Cancel').last);
    await tester.pumpAndSettle();
    expect(gateway.moves, isEmpty);
    await pickBeta();
    await tester.tap(find.text('Move to project').last);
    await tester.pumpAndSettle();
    expect(gateway.moves, [('stored-aaaa-1111', '/srv/work/beta', 'default')]);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });
}
