// Hermes 1.0.4 attributes Kanban writes to the verified login
// (kanban web router `_dashboard_author`): the author the server returns is
// the one the app shows, and the app never sends a local name of its own.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/models/kanban.dart';
import 'package:hermes_android/core/screens/tasks_screen.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/kanban_client.dart';
import 'package:hermes_android/core/theme/app_theme.dart';
import 'package:hermes_android/core/widgets/kanban_task_detail_surface.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'support/pump_until_loaded.dart';

void main() {
  group('KanbanTask author', () {
    test('parses created_by the server returns', () {
      final task = KanbanTask.fromJson({
        'id': 't1',
        'title': 'Tarea',
        'status': 'todo',
        'created_by': 'ana',
      });
      expect(task.createdBy, 'ana');
    });

    test('absent or blank created_by stays null (older servers)', () {
      expect(
        KanbanTask.fromJson({'id': 't1', 'title': 'T', 'status': 'todo'})
            .createdBy,
        isNull,
      );
      expect(
        KanbanTask.fromJson({
          'id': 't1',
          'title': 'T',
          'status': 'todo',
          'created_by': '  ',
        }).createdBy,
        isNull,
      );
    });
  });

  Future<void> pumpSurface(
    WidgetTester tester,
    KanbanTaskDetail detail,
  ) async {
    tester.view.physicalSize = const Size(900, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('es'),
        localizationsDelegates: Strings.localizationsDelegates,
        supportedLocales: Strings.supportedLocales,
        theme: AppTheme.fromId('dark'),
        home: Scaffold(
          body: KanbanTaskDetailSurface(
            detail: detail,
            readOnly: false,
            onAddComment: (_) async {},
            onUploadAttachment: () async {},
            onDownloadAttachment: (_) async {},
            onDeleteAttachment: (_) async {},
            onInspectRun: (_) async {},
            onTerminateRun: (_) async {},
            onShowLog: () async {},
            onReclaim: () async {},
            onReassign: () async {},
            onSpecify: () async {},
            onDecompose: () async {},
            onConfigureModel: () async {},
            onOpenLinkedTask: (_) async {},
            onArchive: () {},
            onDelete: () {},
            onMove: () {},
            onEdit: () {},
          ),
        ),
      ),
    );
    await tester.pump();
  }

  Future<void> expand(WidgetTester tester, String key) async {
    final section = find.byKey(ValueKey(key));
    await tester.ensureVisible(section);
    await tester.tap(section);
    await tester.pumpAndSettle();
  }

  testWidgets('task detail shows the creator the server returned', (
    tester,
  ) async {
    final detail = KanbanTaskDetail.fromJson({
      'task': {
        'id': 't1',
        'title': 'Tarea',
        'status': 'todo',
        'created_by': 'ana',
        'assignee': 'luna',
      },
    });
    await pumpSurface(tester, detail);
    expect(find.textContaining('Creada por ana'), findsOneWidget);
  });

  testWidgets('a task without created_by shows no creator line', (tester) async {
    final detail = KanbanTaskDetail.fromJson({
      'task': {'id': 't1', 'title': 'Tarea', 'status': 'todo'},
    });
    await pumpSurface(tester, detail);
    expect(find.textContaining('Creada por'), findsNothing);
  });

  testWidgets('comments show the server author, never a local label', (
    tester,
  ) async {
    final detail = KanbanTaskDetail.fromJson({
      'task': {'id': 't1', 'title': 'Tarea', 'status': 'todo'},
      'comments': [
        {'id': 1, 'author': 'ana', 'body': 'Hecho'},
      ],
    });
    await pumpSurface(tester, detail);
    await expand(tester, 'kanban-detail-comments');
    expect(find.text('ana'), findsOneWidget);
    expect(find.text('mobile'), findsNothing);
    expect(find.text('dashboard'), findsNothing);
  });

  testWidgets('attachments show the uploader the server returned', (
    tester,
  ) async {
    final detail = KanbanTaskDetail.fromJson({
      'task': {'id': 't1', 'title': 'Tarea', 'status': 'todo'},
      'attachments': [
        {
          'id': 2,
          'filename': 'trace.txt',
          'size': 12,
          'uploaded_by': 'luis',
        },
      ],
    });
    await pumpSurface(tester, detail);
    await expand(tester, 'kanban-detail-attachments');
    expect(find.textContaining('Subido por luis'), findsOneWidget);
  });

  testWidgets('an attachment without uploaded_by keeps its size only', (
    tester,
  ) async {
    final detail = KanbanTaskDetail.fromJson({
      'task': {'id': 't1', 'title': 'Tarea', 'status': 'todo'},
      'attachments': [
        {'id': 2, 'filename': 'trace.txt', 'size': 12},
      ],
    });
    await pumpSurface(tester, detail);
    await expand(tester, 'kanban-detail-attachments');
    expect(find.textContaining('Subido por'), findsNothing);
  });

  testWidgets('the app never sends a local author name to the server', (
    tester,
  ) async {
    final connection = SavedConnection(
      id: 'kanban-author',
      label: 'QA',
      host: 'hermes.local',
      port: 8642,
      apiKey: 'gateway-key',
      useHttps: true,
    );
    final posted = <Map<String, dynamic>>[];
    final events = StreamController<KanbanEvent>.broadcast();
    addTearDown(events.close);
    tester.view.physicalSize = const Size(900, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final httpClient = MockClient((request) async {
      if (request.url.path == '/api/plugins/kanban/board') {
        return http.Response(
          jsonEncode({
            'columns': [
              {
                'name': 'triage',
                'tasks': [
                  {
                    'id': 'task-1',
                    'title': 'Revisar',
                    'body': 'Cuerpo',
                    'status': 'triage',
                  },
                ],
              },
            ],
          }),
          200,
        );
      }
      if (request.url.path == '/api/plugins/kanban/boards' ||
          request.url.path == '/api/plugins/kanban/profiles') {
        return http.Response('{}', 404);
      }
      if (request.url.path == '/api/plugins/kanban/tasks/task-1' &&
          request.method == 'GET') {
        return http.Response(
          jsonEncode({
            'task': {
              'id': 'task-1',
              'title': 'Revisar',
              'body': 'Cuerpo',
              'status': 'triage',
              'created_by': 'ana',
            },
            'comments': [
              {'id': 1, 'author': 'ana', 'body': 'Ya revisado'},
            ],
          }),
          200,
        );
      }
      if (request.url.path == '/api/plugins/kanban/tasks/task-1/decompose') {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        posted.add(body);
        return http.Response(jsonEncode({'ok': true, 'child_ids': []}), 200);
      }
      return http.Response('{}', 200);
    });
    final dashboard = DashboardClient(
      host: 'hermes.local',
      useHttps: true,
      manualToken: 'session-token',
      httpClientOverride: httpClient,
    );
    final client = KanbanClient(connection, dashboardClient: dashboard);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('es'),
        localizationsDelegates: Strings.localizationsDelegates,
        supportedLocales: Strings.supportedLocales,
        theme: AppTheme.fromId('dark'),
        home: TasksScreen(
          connection: connection,
          clientOverride: client,
          eventStreamOverride: events.stream,
        ),
      ),
    );
    await pumpUntilLoaded(tester);

    await tester.tap(find.text('Revisar'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('kanban-task-detail-rich')), findsOneWidget);
    expect(find.textContaining('Creada por ana'), findsOneWidget);

    final decompose = find.byKey(const ValueKey('kanban-task-decompose'));
    await tester.ensureVisible(decompose);
    await tester.pumpAndSettle();
    await tester.tap(decompose);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('hermes-confirm-dialog')),
      findsOneWidget,
    );
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('hermes-confirm-dialog')),
        matching: find.text('Descomponer'),
      ),
    );
    await tester.pumpAndSettle();

    expect(posted, hasLength(1));
    expect(posted.single.containsKey('author'), isFalse);
    expect(jsonEncode(posted.single), isNot(contains('mobile')));
  });
}
