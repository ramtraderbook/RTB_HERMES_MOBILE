import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/notifications/background_listener.dart';
import 'package:hermes_android/core/services/notifications/notification_delivery_store.dart';
import 'package:hermes_android/core/services/notifications/notification_service.dart';
import 'package:hermes_android/core/services/notifications/rich_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart' as sqflite;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/remove_test_dir.dart';

class FakeDashboard extends DashboardClient {
  FakeDashboard() : super(host: '127.0.0.1', port: 1, manualToken: 'unused');
  String status = 'running';
  int historyCalls = 0;
  int? finishedAt = 1010;
  Future<Map<String, dynamic>> Function()? runs;
  @override
  Future<Map<String, dynamic>> apiGet(
    String endpoint, {
    bool retried = false,
  }) async {
    if (endpoint.startsWith('cron/jobs/') && endpoint.contains('/runs')) {
      historyCalls++;
      return await runs!();
    }
    if (endpoint.startsWith('cron/jobs')) {
      return {
        'jobs': [
          {
            'id': 'job',
            'name': 'RTB-FLOW data',
            'latest_execution': {
              'id': 'execution',
              'status': status,
              'claimed_at': 1000,
              'finished_at': finishedAt,
            },
          },
        ],
      };
    }
    return {'sessions': []};
  }
}

class Sink implements RichNotificationSink {
  final posts = <Map<String, Object?>>[];
  final updated = Completer<void>();
  @override
  Future<bool> postConversation(Map<String, Object?> args) async {
    posts.add(args);
    if (posts.length == 2 && !updated.isCompleted) updated.complete();
    return true;
  }

  @override
  Future<void> postLiveUpdate(Map<String, Object?> args) async {}
  @override
  Future<void> cancel({required int id, String? tag}) async {}
  @override
  Future<void> confirm({
    required int id,
    String? tag,
    String? title,
    required String text,
    int timeoutMs = 4000,
    bool onlyIfActive = false,
  }) async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  sqflite.databaseFactory = databaseFactoryFfi;
  const channel = MethodChannel('dexterous.com/flutter/local_notifications');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late FakeDashboard dashboard;
  late SharedPreferences prefs;
  late NotificationService service;
  late BackgroundAutomationDiscovery discovery;
  late Sink sink;
  late List<InAppNotice> notices;
  late Completer<void> foregroundUpdated;
  late Completer<void> activeChecked;
  Completer<bool>? permissionGate;
  Completer<void>? permissionEntered;
  var dismissed = false;
  final connection = SavedConnection(
    id: 'test',
    label: 'Test',
    host: '127.0.0.1',
    port: 8642,
    apiKey: 'test',
    dashboardUrl: 'http://127.0.0.1:9119',
  );
  setUp(() async {
    final dir = await Directory.systemTemp.createTemp('routine-detail-');
    addTearDown(() => removeTestDir(dir));
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    NotificationService.setAutomationNotificationsEnabledForTest(true);
    SharedPreferences.setMockInitialValues({
      'app_locale': 'es',
      'notif_perm_requested': true,
      'notif_background_listen': true,
      'notif_hide_sensitive_content': false,
    });
    dismissed = false;
    permissionGate = null;
    permissionEntered = null;
    activeChecked = Completer<void>();
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => switch (call.method) {
        'areNotificationsEnabled' when permissionGate != null =>
          await (() async {
            if (!permissionEntered!.isCompleted) permissionEntered!.complete();
            return await permissionGate!.future;
          })(),
        'getActiveNotifications' => (() {
          if (!activeChecked.isCompleted) activeChecked.complete();
          return dismissed || sink.posts.isEmpty
              ? <Object?>[]
              : <Object?>[
                  {'id': sink.posts.last['id'], 'tag': sink.posts.last['tag']},
                ];
        })(),
        'initialize' || 'areNotificationsEnabled' => true,
        'getNotificationAppLaunchDetails' => {
          'notificationLaunchedApp': false,
          'notificationResponse': null,
        },
        _ => null,
      },
    );
    prefs = await SharedPreferences.getInstance();
    dashboard = FakeDashboard();
    sink = Sink();
    notices = [];
    foregroundUpdated = Completer<void>();
    service = NotificationService(
      prefs,
      deliveryStore: NotificationDeliveryStore(
        databaseFactory: databaseFactoryFfi,
        databasePath: '${dir.path}/delivery.db',
      ),
    )..appInForeground = false;
    service.setRichForTesting(sink);
    discovery = BackgroundAutomationDiscovery(
      dashboardClients: BackgroundDashboardClientCache(
        create: (_) => dashboard,
      ),
      discoveryBackoff: BackgroundDiscoveryBackoff(),
      sendToMain: (data) {
        final notice = BackgroundListener.automationNoticeFromData(data);
        if (notice != null) notices.add(notice);
        if (notices.length == 2 && !foregroundUpdated.isCompleted) {
          foregroundUpdated.complete();
        }
      },
    );
    addTearDown(() async {
      discovery.close();
      await service.closeDelivery();
      messenger.setMockMethodCallHandler(channel, null);
      debugDefaultTargetPlatformOverride = null;
      NotificationService.setAutomationNotificationsEnabledForTest(false);
    });
  });
  Future<Map<String, Object?>> notify({
    String status = 'failed',
    bool expectUpdate = false,
  }) async {
    await discovery.discoverCronRuns(service, prefs, [connection]);
    dashboard.status = status;
    await discovery.discoverCronRuns(service, prefs, [connection]);
    if (expectUpdate) {
      await sink.updated.future.timeout(const Duration(seconds: 2));
    }
    return sink.posts.last;
  }

  test('default shows private routine detail and generic public', () async {
    dashboard.runs = () async => {
      'runs': [
        {
          'id': 'cron_output:job:one',
          'source': 'cron_output',
          'started_at': 1005,
          'ended_at': 1005,
          'preview': '**First**\nSecond',
        },
      ],
    };
    final row = await notify(expectUpdate: true);
    expect(row['title'], 'RTB-FLOW data');
    expect(row['text'], 'Falló · First Second');
    expect(row['publicTitle'], 'Tareas programadas');
    expect(row['publicText'], 'Nueva actividad');
  });
  for (final key in [
    'notif_routine_details',
    'app_lock_enabled',
    'notif_hide_sensitive_content',
  ]) {
    test('$key keeps generic notification', () async {
      await prefs.setBool(key, key != 'notif_routine_details');
      service.forceHideSensitiveContent = key == 'app_lock_enabled';
      dashboard.runs = () async => throw StateError('must not fetch');
      final row = await notify();
      expect(row['title'], 'Tareas programadas');
      expect(row['text'], 'Nueva actividad');
      expect(dashboard.historyCalls, 0);
    });
  }
  for (final slow in [false, true]) {
    test('failed or timed out preview still delivers status ($slow)', () async {
      dashboard.runs = slow
          ? () => Completer<Map<String, dynamic>>().future
          : () async => throw StateError('offline');
      final row = await notify();
      expect(row['title'], 'RTB-FLOW data');
      expect(row['text'], 'Falló');
      if (slow) await Future<void>.delayed(const Duration(milliseconds: 3100));
      expect(sink.posts, hasLength(1));
    });
  }
  Map<String, Object> rowAt(int time, String preview) => {
    'id': '$time',
    'source': 'cron_output',
    'ended_at': time,
    'preview': preview,
  };
  for (final rows in [
    for (final time in [999, 1011]) [rowAt(time, 'wrong')],
    [
      {
        'id': 'cron_output:job:old',
        'source': 'cron_output',
        'ended_at': 900,
        'preview': 'wrong',
      },
    ],
    [
      {
        'id': 'cron_output:job:one',
        'source': 'cron_output',
        'ended_at': 1004,
        'preview': 'one',
      },
      {
        'id': 'cron_output:job:two',
        'source': 'cron_output',
        'ended_at': 1005,
        'preview': 'two',
      },
    ],
  ]) {
    test(
      'ambiguous or unmatched history never supplies a preview (${rows.first['id']})',
      () async {
        dashboard.runs = () async => {'runs': rows};
        final row = await notify();
        expect(row['title'], 'RTB-FLOW data');
        expect(row['text'], 'Falló');
      },
    );
  }
  test(
    'status is posted before history completes and updated at same address',
    () async {
      final pending = Completer<Map<String, dynamic>>();
      dashboard.runs = () => pending.future;
      await discovery.discoverCronRuns(service, prefs, [connection]);
      dashboard.status = 'failed';
      final tick = discovery.discoverCronRuns(service, prefs, [connection]);
      for (var i = 0; i < 100 && sink.posts.isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(sink.posts, hasLength(1));
      expect(sink.posts.single['text'], 'Falló');
      pending.complete({
        'runs': [rowAt(1005, 'result')],
      });
      await tick;
      await sink.updated.future.timeout(const Duration(seconds: 2));
      expect(sink.posts.last['text'], 'Falló · result');
      expect(sink.posts.last['id'], sink.posts.first['id']);
      expect(sink.posts.last['tag'], sink.posts.first['tag']);
      expect(sink.posts.last['alert'], isFalse);
    },
  );
  for (final key in ['notif_hide_sensitive_content', 'app_lock_enabled']) {
    test('$key enabled while platform is pending redacts routine', () async {
      permissionGate = Completer<bool>();
      permissionEntered = Completer<void>();
      final pending = service.cronFinished(
        title: 'secret job',
        ok: false,
        connId: 'test',
        sessionId: 'cron_job_1',
        executionId: 'run',
        jobId: 'job',
        preview: 'private result',
      );
      await permissionEntered!.future.timeout(const Duration(seconds: 2));
      await prefs.setBool(key, true);
      permissionGate!.complete(true);
      await pending;
      expect(sink.posts.single['title'], 'Tareas programadas');
      expect(sink.posts.single['text'], 'Nueva actividad');
      expect(sink.posts.single.toString(), isNot(contains('private result')));
    });
  }
  test('two matching rows with the same id are ambiguous', () async {
    dashboard.runs = () async => {
      'runs': [rowAt(1005, 'one'), rowAt(1005, 'two')],
    };
    await notify();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(sink.posts, hasLength(1));
    expect(sink.posts.single['text'], 'Falló');
  });
  test('missing finish time cannot match history', () async {
    dashboard.finishedAt = null;
    dashboard.runs = () async => {
      'runs': [rowAt(1005, 'wrong')],
    };
    final row = await notify();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(row['text'], 'Falló');
    expect(sink.posts, hasLength(1));
    expect(dashboard.historyCalls, 0);
  });
  test('dismissed routine is not reposted after history completes', () async {
    final pending = Completer<Map<String, dynamic>>();
    dashboard.runs = () => pending.future;
    await notify();
    dismissed = true;
    pending.complete({
      'runs': [rowAt(1005, 'result')],
    });
    await activeChecked.future.timeout(const Duration(seconds: 2));
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(sink.posts, hasLength(1));
  });
  test('foreground forwards status first then matched preview', () async {
    await prefs.setBool(BackgroundListener.uiForegroundKey, true);
    final pending = Completer<Map<String, dynamic>>();
    dashboard.runs = () => pending.future;
    await discovery.discoverCronRuns(service, prefs, [connection]);
    dashboard.status = 'failed';
    await discovery.discoverCronRuns(service, prefs, [connection]);
    expect(notices, hasLength(1));
    expect(notices.single.title, 'Falló una tarea programada');
    expect(notices.single.body, isNot(contains('matched result')));
    expect(sink.posts, isEmpty);
    pending.complete({
      'runs': [rowAt(1005, 'matched result')],
    });
    await foregroundUpdated.future.timeout(const Duration(seconds: 2));
    expect(notices, hasLength(2));
    expect(notices.last.body, contains('matched result'));
    expect(notices.last.open.jobId, notices.first.open.jobId);
    expect(dashboard.historyCalls, 1);
  });
  for (final key in [
    'notif_routine_details',
    'app_lock_enabled',
    'notif_hide_sensitive_content',
  ]) {
    test('foreground $key skips history', () async {
      await prefs.setBool(BackgroundListener.uiForegroundKey, true);
      await prefs.setBool(key, key != 'notif_routine_details');
      dashboard.runs = () async => {
        'runs': [rowAt(1005, 'private result')],
      };
      await discovery.discoverCronRuns(service, prefs, [connection]);
      dashboard.status = 'failed';
      await discovery.discoverCronRuns(service, prefs, [connection]);
      expect(notices, hasLength(1));
      expect(notices.single.body, isNot(contains('private result')));
      expect(dashboard.historyCalls, 0);
      expect(sink.posts, isEmpty);
    });
  }
  test('multiline result is flattened and bounded', () async {
    dashboard.runs = () async => {
      'runs': [
        {
          'id': 'cron_output:job:one',
          'source': 'cron_output',
          'started_at': 1005,
          'ended_at': 1005,
          'preview': '**hello**\n${'long ' * 100}',
        },
      ],
    };
    final row = await notify(expectUpdate: true);
    final text = row['text']! as String;
    expect(text, startsWith('Falló · hello long'));
    expect(text, isNot(contains('\n')));
    expect(text.runes.length, lessThanOrEqualTo(310));
  });
}
