import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/screens/session_list_screen.dart';
import 'package:hermes_android/core/widgets/chat/console_composer.dart';
import 'package:hermes_android/core/services/active_chat_service.dart';
import 'package:hermes_android/core/services/app_lock.dart';
import 'package:hermes_android/core/services/approval_policy.dart';
import 'package:hermes_android/core/services/font_size_service.dart';
import 'package:hermes_android/core/services/notifications/notification_service.dart';
import 'package:hermes_android/core/services/secure_storage.dart';
import 'package:hermes_android/core/services/sftp_transfer_service.dart';
import 'package:hermes_android/core/services/ssh_manager.dart';
import 'package:hermes_android/core/services/ssh_session_service.dart';
import 'package:hermes_android/main.dart';
import 'package:hermes_android/core/services/chat_draft_store.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/session_repository.dart';
import 'package:hermes_android/core/services/session_swipe_prefs.dart';
import 'package:hermes_android/core/theme/app_theme.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/memory_sealed_files.dart';
import 'support/test_api_client.dart';

const _connectionId = 'conn-bulk-archive';
Finder _key(String key) => find.byKey(ValueKey(key));

class _Server {
  final archived = <String>{};
  final patched = <(String, bool)>[];
  Set<String> refused = {};
  bool offline = false;
  bool rotated = false;
  void Function(String?, http.Response)? listed;
  Future<void>? holdLists;

  Future<http.Response> handle(http.Request request) async {
    if (offline) return http.Response('{}', 503);
    if (request.method == 'GET' && request.url.path == '/api/sessions') {
      final mode = request.url.queryParameters['archived'];
      final rows = [
        for (final id in ['s1', 's2', 's3'])
          if (mode == 'include' || archived.contains(id) == (mode == 'only'))
            {
              'id': id,
              '_lineage_root_id': rotated && id == 's1' ? 'root' : id,
              if (rotated && id == 's1') '_lineage_ids': ['root', 'mid', id],
              'title': 'Chat $id',
              'source': 'cli',
              'message_count': 4,
              'started_at': 10,
              'last_active': 20,
              'archived': archived.contains(id),
              'profile': 'default',
            },
      ];
      final response = http.Response(
        jsonEncode({'sessions': rows, 'total': rows.length}),
        200,
      );
      listed?.call(mode, response);
      final hold = holdLists;
      if (hold != null) await hold;
      return response;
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
    MemorySealedFileIo.install(clearFiles: true);
    SharedPreferences.setMockInitialValues({'onboarding_done': true});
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
    bool realChat = false,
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
      httpClient: MockClient((_) async => http.Response('{}', server.offline ? 503 : 200)),
    );
    final repository = SessionRepository(dashboard, gateway);
    addTearDown(() {
      repository.close();
      dashboard.close();
      gateway.close();
      manager.dispose();
    });
    final connection = SavedConnection(
      id: _connectionId,
      label: 'Bulk archive QA',
      host: '127.0.0.1',
      port: 8642,
      apiKey: 'k',
      dashboardUrl: 'http://127.0.0.1:9119',
      kind: InstanceKind.vps,
    );
    final screen = SessionListScreen(
      clockOverride: () => DateTime.fromMillisecondsSinceEpoch(3600000),
      connection: connection,
      connManager: manager,
      clientOverride: gateway,
      repositoryOverride: repository,
    );
    if (realChat) {
      final secureStorage = SecureStorage();
      final sshManager = SshManager(secureStorage, manager);
      final notifications = NotificationService(prefs);
      final chats = ActiveChatService(attachDesktopRuntimeOnLoad: false);
      // Both the buggy successor route and the draft-owner route stay on fakes.
      for (final id in ['s1', 'mid']) {
        final chat = chats.attach(
          connection: connection,
          sessionId: id,
          sessionTitle: 'Chat $id',
          api: gateway,
          attachDesktopRuntimeOnLoad: false,
          allowUnownedDesktopSnapshotForTesting: true,
        );
        chat.messagesLoaded = true;
      }
      addTearDown(chats.dispose);
      await tester.pumpWidget(HermesApp(
        connManager: manager,
        appLock: AppLockService(prefs),
        approvalPolicy: ApprovalPolicyService(prefs),
        fontSize: FontSizeService(prefs),
        sshManager: sshManager,
        sftpTransfers: SftpTransferService(sshManager, notifications),
        sshSessions: SshSessionService(sshManager),
        notifications: notifications,
        activeChats: chats,
      ));
      await _settle(tester);
      Navigator.of(tester.element(find.byType(Navigator).first)).push<void>(
        MaterialPageRoute(builder: (_) => screen),
      );
      await _settle(tester);
      return;
    }
    await tester.pumpWidget(MaterialApp(
      locale: const Locale('es'),
      theme: AppTheme.fromId('dark'),
      localizationsDelegates: Strings.localizationsDelegates,
      supportedLocales: Strings.supportedLocales,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: true),
        child: rtl ? Directionality(textDirection: TextDirection.rtl, child: child!) : child!,
      ),
      home: screen,
    ));
    await _settle(tester);
  }

  Future<void> restart(
    WidgetTester tester,
    _Server server, {
    required bool offline,
  }) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await _settle(tester);
    final prefs = await SharedPreferences.getInstance();
    SharedPreferences.setMockInitialValues({
      for (final key in prefs.getKeys()) key: prefs.get(key)!,
    });
    server.offline = offline;
    await pump(tester, server, swipeArchive: true);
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
    final bar = find.byType(AppBar);
    Finder inBar(String key) => find.descendant(of: bar, matching: _key(key));
    final count = inBar('session-selection-count');
    final title = tester.widget<Text>(count);
    expect(title.maxLines, 1);
    expect(title.overflow, TextOverflow.ellipsis);
    expect(tester.getSemantics(count).label, '0 seleccionadas');
    expect(find.byTooltip('Salir de la selección'), findsOneWidget);
    expect(find.byTooltip('Seleccionar todas'), findsOneWidget);
    expect(find.byTooltip('Archivar'), findsOneWidget);
    await _tap(tester, inBar('session-selection-all'));
    expect(tester.getSemantics(count).label, '3 seleccionadas');
    expect(find.byTooltip('Quitar la selección'), findsOneWidget);
    await _tap(tester, _key('session-selection-apply'));
    expect(find.text('¿Archivar 3 conversaciones?'), findsOneWidget);
    await _tap(tester, _key('session-bulk-cancel'));
    expect(server.patched, isEmpty);
    expect(server.archived, isEmpty);
    expect(find.text('3 seleccionadas'), findsOneWidget);
    await _tap(tester, _key('session-selection-close'));
    expect(_key('session-selection-count'), findsNothing);
  });

  archiveTest('rapid selection changes announce only the latest count', (
    tester,
  ) async {
    final spoken = <String>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockDecodedMessageHandler<Object?>(
      SystemChannels.accessibility,
      (message) async {
        if (message is Map && message['type'] == 'announce') {
          final data = message['data'];
          if (data is Map && data['message'] is String) {
            spoken.add(data['message'] as String);
          }
        }
        return null;
      },
    );
    addTearDown(
      () => messenger.setMockDecodedMessageHandler<Object?>(
        SystemChannels.accessibility,
        null,
      ),
    );
    final server = _Server();
    await pump(tester, server);
    await _startSelection(tester);
    expect(spoken, isEmpty);

    await tester.tap(find.text('Chat s1'));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(find.text('Chat s2'));
    await _settle(tester);
    expect(spoken, ['2 seleccionadas']);
    expect(
      tester.getSemantics(_key('session-selection-count')).label,
      '2 seleccionadas',
    );

    await tester.tap(_key('session-selection-all'));
    await tester.pump();
    await _tap(tester, _key('session-selection-close'));
    expect(spoken, ['2 seleccionadas']);
    expect(_key('session-selection-count'), findsNothing);
    expect(server.patched, isEmpty);
    expect(server.archived, isEmpty);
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

  for (final restoring in [false, true]) {
    archiveTest('drops a GET started before ${restoring ? 'restore' : 'archive'}', (tester) async {
      final server = _Server();
      if (restoring) server.archived.add('s1');
      await pump(tester, server, swipeArchive: true);
      if (restoring) await _tap(tester, _key('session-filter-archived'));
      final row = find.text('Chat s1');
      expect(row, findsOneWidget);
      final stale = Completer<void>();
      final later = Completer<void>();
      var oldListStarted = false;
      server.holdLists = stale.future;
      server.listed = (mode, response) {
        if (restoring ? mode == 'only' : mode != 'only') {
          oldListStarted = (jsonDecode(response.body)['sessions'] as List)
              .any((entry) => entry['id'] == 's1');
        }
      };
      try {
        final drafts = ChatDraftStore(await SharedPreferences.getInstance());
        await drafts.save(_connectionId, 's2', 'Trigger background GET', []);
        await _settle(tester);
        expect(oldListStarted, isTrue);
        server.listed = null;
        server.holdLists = later.future;
        await tester.drag(row, const Offset(200, 0));
        await _settle(tester);
        expect(server.patched, [('s1', !restoring)]);
        expect(row, findsNothing);
        stale.complete();
        await _settle(tester);
        expect(row, findsNothing);
        later.complete();
        await _settle(tester);
        await _tap(tester, _key('session-filter-archived'));
        expect(row, findsOneWidget);
      } finally {
        if (!stale.isCompleted) stale.complete();
        if (!later.isCompleted) later.complete();
      }
    });
  }

  archiveTest('confirmed archive survives an offline cold start; restore clears it', (tester) async {
    final server = _Server();
    await pump(tester, server, swipeArchive: true);
    final store = ChatDraftStore(await SharedPreferences.getInstance());
    const draft = 'A draft saved before archive';
    await store.save(_connectionId, 's1', draft, []);
    await _settle(tester);
    await tester.drag(find.text('Chat s1'), const Offset(200, 0));
    await _settle(tester);
    expect(server.patched, [('s1', true)]);

    await restart(tester, server, offline: true);
    expect(find.text(draft), findsNothing);
    expect(_key('session-draft-s1'), findsNothing);
    await _tap(tester, _key('session-filter-archived'));
    expect(find.text(draft), findsOneWidget);
    expect(_key('session-draft-s1'), findsOneWidget);

    await restart(tester, server, offline: false);
    await _tap(tester, _key('session-filter-archived'));
    await tester.drag(find.text('Chat s1'), const Offset(200, 0));
    await _settle(tester);
    expect(server.patched, [('s1', true), ('s1', false)]);
    await restart(tester, server, offline: true);
    expect(find.text(draft), findsOneWidget);
    expect(_key('session-draft-s1'), findsOneWidget);
  });

  archiveTest('online lists reconcile archive changes made elsewhere', (tester) async {
    final server = _Server()..rotated = true;
    server.archived.add('s1');
    final store = ChatDraftStore(await SharedPreferences.getInstance());
    await store.save(_connectionId, 'mid', 'Archived from Desktop', []);
    await store.save(_connectionId, 's2', 'Other active draft', []);
    await pump(tester, server);
    await _tap(tester, _key('session-filter-archived'));
    expect(_key('session-draft-s1'), findsOneWidget);

    await restart(tester, server, offline: true);
    expect(_key('session-draft-s2'), findsOneWidget);
    expect(_key('session-draft-mid'), findsNothing);
    await _tap(tester, _key('session-filter-archived'));
    expect(_key('session-draft-mid'), findsOneWidget);
    expect(_key('session-draft-s2'), findsNothing);

    server.archived.clear();
    await restart(tester, server, offline: false);
    expect(find.text('Chat s1'), findsOneWidget);
    await restart(tester, server, offline: true);
    expect(_key('session-draft-mid'), findsOneWidget);
    expect(_key('session-draft-s2'), findsOneWidget);
    await _tap(tester, _key('session-filter-archived'));
    expect(_key('session-draft-mid'), findsNothing);
    expect(server.patched, isEmpty);
  });

  archiveTest('opening the archived successor restores the alias draft', (tester) async {
    final server = _Server()..rotated = true;
    server.archived.add('s1');
    final store = ChatDraftStore(await SharedPreferences.getInstance());
    const draft = 'Written on the old segment';
    await store.save(_connectionId, 'mid', draft, []);
    await pump(tester, server, realChat: true);
    expect(find.text(draft), findsNothing);
    await _tap(tester, _key('session-filter-archived'));
    expect(find.text('Chat s1'), findsOneWidget);
    await _tap(tester, find.text('Chat s1'));
    final composer = find.descendant(
      of: find.byType(ConsoleComposer),
      matching: find.byType(TextField),
    );
    expect(tester.widget<TextField>(composer).controller!.text, draft);
    Navigator.of(tester.element(composer)).pop();
    await _settle(tester);
    expect(_key('session-draft-s1'), findsOneWidget);
    expect(_key('session-draft-mid'), findsNothing);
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
    final archived = mergeRemoteSessionsWithDrafts([tip(archived: true)], [draft]);
    expect(archived.single.id, 'tip-id');
    expect(archived.single.hasLocalDraft, isTrue);
    final hidden = mergeRemoteSessionsWithDrafts([tip(hidden: true)], [draft]);
    expect(hidden.single.id, 'tip-id');
    expect(hidden.single.hasLocalDraft, isFalse);
  });
}
