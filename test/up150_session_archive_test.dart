import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/screens/session_list_screen.dart';
import 'package:hermes_android/core/services/chat_draft_store.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/session_repository.dart';
import 'package:hermes_android/core/services/session_swipe_prefs.dart';
import 'package:hermes_android/core/theme/app_theme.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/test_api_client.dart';

const _connectionId = 'conn-bulk-archive';
Finder _key(String key) => find.byKey(ValueKey(key));

class _Server {
  final archived = <String>{};
  final patched = <(String, bool)>[];
  Set<String> refused = {};

  Future<http.Response> handle(http.Request request) async {
    if (request.method == 'GET' && request.url.path == '/api/sessions') {
      final mode = request.url.queryParameters['archived'];
      final rows = [
        for (final id in ['s1', 's2', 's3'])
          if (mode == 'include' || archived.contains(id) == (mode == 'only'))
            {
              'id': id,
              '_lineage_root_id': id,
              'title': 'Chat $id',
              'source': 'cli',
              'message_count': 4,
              'started_at': 10,
              'last_active': 20,
              'archived': archived.contains(id),
              'profile': 'default',
            },
      ];
      return http.Response(jsonEncode({'sessions': rows, 'total': rows.length}), 200);
    }
    if (request.method == 'PATCH' && request.url.path.startsWith('/api/sessions/')) {
      final id = request.url.pathSegments.last;
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      final value = body['archived'] as bool;
      patched.add((id, value));
      if (refused.contains(id)) return http.Response('{}', 500);
      value ? archived.add(id) : archived.remove(id);
      return http.Response(jsonEncode({'ok': true, ...body}), 200);
    }
    return http.Response('{}', 404);
  }
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 16; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  expect(finder, findsOneWidget);
  await tester.tap(finder);
  await _settle(tester);
}

Future<void> _startSelection(WidgetTester tester) async {
  await _tap(tester, find.byTooltip('Más opciones'));
  await _tap(tester, find.text('Seleccionar varias'));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const secure = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  late Map<String, String> secureValues;

  setUp(() {
    secureValues = {};
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(secure, (call) async {
          final args = call.arguments;
          final key = args is Map ? args['key'] as String? : null;
          switch (call.method) {
            case 'read': return secureValues[key];
            case 'write': secureValues[key!] = call.arguments['value'] as String;
            case 'delete': secureValues.remove(key);
            case 'readAll': return Map<String, String>.of(secureValues);
          }
          return null;
        });
  });

  Future<void> pump(
    WidgetTester tester,
    _Server server, {
    bool rtl = false,
    bool swipeArchive = false,
  }) async {
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final prefs = await SharedPreferences.getInstance();
    final swipe = await SessionSwipePrefs.load(prefs);
    await swipe.setArchivesOnSwipe(swipeArchive);
    addTearDown(() => SessionSwipePrefs.debugUse(null));
    final manager = await ConnectionManager.create(prefs);
    final dashboard = DashboardClient(
      host: '127.0.0.1',
      port: 9119,
      manualToken: 'dashboard-token',
      httpClientOverride: MockClient(server.handle),
    );
    final gateway = testApiClient(
      baseUrl: 'http://127.0.0.1:8642',
      connectionId: _connectionId,
      httpClient: MockClient((_) async => http.Response('{}', 200)),
    );
    final repository = SessionRepository(dashboard, gateway);
    addTearDown(() {
      repository.close();
      dashboard.close();
      gateway.close();
    });
    await tester.pumpWidget(MaterialApp(
      locale: const Locale('es'),
      theme: AppTheme.fromId('dark'),
      localizationsDelegates: Strings.localizationsDelegates,
      supportedLocales: Strings.supportedLocales,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: true),
        child: rtl ? Directionality(textDirection: TextDirection.rtl, child: child!) : child!,
      ),
      home: SessionListScreen(
        clockOverride: () => DateTime.fromMillisecondsSinceEpoch(3600000),
        connection: SavedConnection(
          id: _connectionId,
          label: 'Bulk archive QA',
          host: '127.0.0.1',
          port: 8642,
          apiKey: 'k',
          dashboardUrl: 'http://127.0.0.1:9119',
          kind: InstanceKind.vps,
        ),
        connManager: manager,
        clientOverride: gateway,
        repositoryOverride: repository,
      ),
    ));
    await _settle(tester);
  }

  // Unmount while still in the widget test's fake clock, including on failure.
  void archiveTest(String name, Future<void> Function(WidgetTester) body) {
    testWidgets(name, (tester) async {
      final semantics = tester.ensureSemantics();
      try {
        await body(tester);
      } finally {
        semantics.dispose();
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 12));
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(secure, null);
      }
    });
  }

  archiveTest('select all asks first; cancelling sends nothing', (tester) async {
    final server = _Server();
    await pump(tester, server);
    expect(find.text('Chat s1'), findsOneWidget);
    await _startSelection(tester);
    expect(find.text('0 seleccionadas'), findsOneWidget);
    await _tap(tester, _key('session-selection-all'));
    expect(find.text('3 seleccionadas'), findsOneWidget);
    await _tap(tester, _key('session-selection-apply'));
    expect(find.text('¿Archivar 3 conversaciones?'), findsOneWidget);
    await _tap(tester, _key('session-bulk-cancel'));
    expect(server.patched, isEmpty);
    expect(server.archived, isEmpty);
    expect(find.text('3 seleccionadas'), findsOneWidget);
    await _tap(tester, _key('session-selection-close'));
    expect(_key('session-selection-count'), findsNothing);
  });

  archiveTest('Hidden never acts on the archived rows it does not show', (tester) async {
    final server = _Server()..archived.addAll(['s1', 's2', 's3']);
    await pump(tester, server);
    await _tap(tester, _key('session-filter-archived'));
    expect(find.text('Chat s1'), findsOneWidget);
    await _startSelection(tester);
    await _tap(tester, _key('archive-view-hidden'));
    expect(find.text('Chat s1'), findsNothing);
    expect(_key('session-selection-apply'), findsNothing);
    expect(server.patched, isEmpty);
    expect(server.archived, {'s1', 's2', 's3'});
  });

  archiveTest('a failed row stays picked and can be retried', (tester) async {
    final server = _Server()..refused = {'s2'};
    await pump(tester, server);
    await _startSelection(tester);
    await _tap(tester, find.text('Chat s1'));
    await _tap(tester, find.text('Chat s2'));
    expect(find.text('2 seleccionadas'), findsOneWidget);
    await _tap(tester, _key('session-selection-apply'));
    await _tap(tester, _key('session-bulk-confirm'));
    expect(server.patched, unorderedEquals([('s1', true), ('s2', true)]));
    expect(server.archived, {'s1'});
    expect(find.text('Chat s1'), findsNothing);
    expect(find.text('Chat s2'), findsOneWidget);
    expect(find.text('Chat s3'), findsOneWidget);
    expect(find.text('1 seleccionada'), findsOneWidget);
    expect(find.text('No se pudo confirmar el cambio en 1 de 2'), findsOneWidget);
    server.refused = {};
    await tester.pump(const Duration(seconds: 12));
    await _settle(tester);
    await _tap(tester, _key('session-selection-apply'));
    await _tap(tester, _key('session-bulk-confirm'));
    expect(server.patched.last, ('s2', true));
    expect(server.archived, {'s1', 's2'});
    expect(find.text('Chat s2'), findsNothing);
    expect(_key('session-selection-count'), findsNothing);
  });

  for (final rtl in [false, true]) {
    archiveTest('swipe to archive, then restore in Archive (rtl=$rtl)', (tester) async {
      final server = _Server();
      await pump(tester, server, rtl: rtl, swipeArchive: true);
      final row = find.text('Chat s1');
      final drag = Offset(rtl ? -200 : 200, 0);
      final swipe = find.ancestor(of: row, matching: find.byType(Dismissible));
      List<String?> actionLabels() => tester
          .getSemantics(swipe)
          .getSemanticsData()
          .customSemanticsActionIds
          ?.map((id) => CustomSemanticsAction.getAction(id)?.label)
          .toList() ?? const [];
      expect(actionLabels(), contains('Archivar'));
      expect(tester.widget<Dismissible>(swipe).movementDuration, Duration.zero);
      final gesture = await tester.startGesture(tester.getCenter(swipe));
      await gesture.moveBy(Offset(drag.dx / 4, 0));
      await tester.pump();
      await gesture.moveBy(Offset(drag.dx / 4, 0));
      await tester.pump();
      final affordance = find.descendant(of: swipe, matching: find.text('Archivar'));
      try {
        expect(affordance, findsOneWidget);
        final rowCenter = tester.getCenter(swipe).dx;
        final labelCenter = tester.getCenter(affordance).dx;
        expect(rtl ? labelCenter > rowCenter : labelCenter < rowCenter, isTrue);
      } finally {
        await gesture.moveBy(Offset(drag.dx / 2, 0));
        await gesture.up();
        await _settle(tester);
      }
      expect(server.patched, [('s1', true)]);
      expect(row, findsNothing);
      await _tap(tester, _key('session-filter-archived'));
      expect(actionLabels(), contains('Desarchivar'));
      await tester.drag(row, drag);
      await _settle(tester);
      expect(server.patched, [('s1', true), ('s1', false)]);
      expect(server.archived, isEmpty);
      expect(row, findsNothing);
    });
  }

  archiveTest('a draft of an archived conversation does not come back as a row', (tester) async {
    final server = _Server();
    await pump(tester, server, swipeArchive: true);
    final store = ChatDraftStore(await SharedPreferences.getInstance());
    await store.save(_connectionId, 's1', 'Keep my draft', []);
    await _settle(tester);
    expect(_key('session-draft-s1'), findsOneWidget);
    await tester.drag(find.text('Chat s1'), const Offset(200, 0));
    await _settle(tester);
    await store.save(_connectionId, 's1', 'Keep my edited draft', []);
    await _settle(tester);
    expect(find.text('Chat s1'), findsNothing);
    expect(_key('session-draft-s1'), findsNothing);
    expect(server.patched, [('s1', true)]);
    await _tap(tester, _key('session-filter-archived'));
    expect(find.text('Chat s1'), findsOneWidget);
    expect(_key('session-draft-s1'), findsOneWidget);
    expect((await store.load(_connectionId, 's1')).text, 'Keep my edited draft');
    expect(server.archived, {'s1'});
  });

  test('a rotated draft follows its conversation\'s archived/hidden state', () {
    Session tip({bool archived = false, bool? hidden}) => Session(
      id: 'tip-id', title: 'Rotated twice', model: 'model-a', source: 'mobile',
      messageCount: 4, isActive: false, preview: '', startedAt: 40,
      lineageRootId: 'root-id', lineageIds: const ['root-id', 'mid-id', 'tip-id'],
      archived: archived, hidden: hidden,
    );
    final draft = Session(
      id: 'mid-id', title: 'Typed between rotations', model: 'model-a',
      source: 'mobile-draft', messageCount: 0, isActive: false, preview: '', startedAt: 30,
    );
    final kept = mergeRemoteSessionsWithDrafts([tip()], [draft]);
    expect(kept.map((row) => row.id), ['tip-id', 'mid-id']);
    expect(kept.last.hasLocalDraft, isTrue);
    for (final suppressed in [tip(archived: true), tip(hidden: true)]) {
      expect(mergeRemoteSessionsWithDrafts([suppressed], [draft]).map((row) => row.id), ['tip-id']);
    }
  });
}
