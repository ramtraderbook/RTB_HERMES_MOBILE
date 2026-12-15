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
  int jobCount = 1;
  String? deliveryOutcome;
  Completer<void>? listingGate;
  Completer<void>? listingEntered;
  List<Map<String, dynamic>> sessions = [];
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
      if (listingGate != null) {
        if (!listingEntered!.isCompleted) listingEntered!.complete();
        await listingGate!.future;
      }
      return {
        'jobs': [
          for (var index = 0; index < jobCount; index++)
            {
              'id': index == 0 ? 'job' : 'job$index',
              'name': index == 0 ? 'RTB-FLOW data' : 'Routine $index',
              'latest_execution': {
                'id': index == 0 ? 'execution' : 'execution$index',
                'status': status,
                if (deliveryOutcome != null)
                  'delivery_outcome': deliveryOutcome,
                'claimed_at': 1000,
                'finished_at': finishedAt,
              },
            },
        ],
      };
    }
    return {'sessions': sessions};
  }
}

class ManualTimer implements Timer {
  ManualTimer(this.callback);
  final void Function() callback;
  bool _active = true;
  @override
  bool get isActive => _active;
  @override
  int get tick => _active ? 0 : 1;
  @override
  void cancel() => _active = false;
  void fire() {
    if (!_active) return;
    _active = false;
    callback();
  }
}

class Sink implements RichNotificationSink {
  final posts = <Map<String, Object?>>[];
  @override
  Future<bool> postConversation(Map<String, Object?> args) async {
    posts.add(args);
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
  late FakeDashboard otherDashboard;
  late SharedPreferences prefs;
  late NotificationService service;
  late BackgroundAutomationDiscovery discovery;
  late Sink sink;
  late List<InAppNotice> notices;
  Completer<bool>? permissionGate;
  Completer<void>? permissionEntered;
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
    permissionGate = null;
    permissionEntered = null;
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => switch (call.method) {
        'areNotificationsEnabled' when permissionGate != null =>
          await (() async {
            if (!permissionEntered!.isCompleted) permissionEntered!.complete();
            return await permissionGate!.future;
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
    otherDashboard = FakeDashboard();
    sink = Sink();
    notices = [];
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
        create: (connection) =>
            connection.id == 'test' ? dashboard : otherDashboard,
      ),
      discoveryBackoff: BackgroundDiscoveryBackoff(),
      sendToMain: (data) {
        final notice = BackgroundListener.automationNoticeFromData(data);
        if (notice != null) notices.add(notice);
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
    String? delivery,
  }) async {
    await discovery.discoverCronRuns(service, prefs, [connection]);
    dashboard.status = status;
    dashboard.deliveryOutcome = delivery;
    await discovery.discoverCronRuns(service, prefs, [connection]);
    expect(sink.posts, hasLength(1));
    return sink.posts.single;
  }

  test('delivery_outcome delivered is part of the routine body', () async {
    dashboard.sessions = [
      {
        'id': 'cron_job_19700101_001645',
        'source': 'cron',
        'started_at': 1005,
        'ended_at': 1008,
        'last_active': 1008,
        'is_active': false,
        'profile': 'default',
        'last_assistant_preview': 'Session result',
      },
    ];
    final row = await notify(status: 'completed', delivery: 'delivered');
    expect(row['title'], 'RTB-FLOW data');
    expect(row['text'], 'Completada · Entregado · Session result');
  });

  test('delivery_outcome failed is part of the routine body', () async {
    dashboard.sessions = [
      {
        'id': 'cron_job_19700101_001645',
        'source': 'cron',
        'started_at': 1005,
        'ended_at': 1008,
        'last_active': 1008,
        'is_active': false,
        'profile': 'default',
        'last_assistant_preview': 'Session result',
      },
    ];
    final row = await notify(delivery: 'failed');
    expect(row['title'], 'RTB-FLOW data');
    expect(row['text'], 'Falló · Entrega fallida · Session result');
  });

  test('a legacy execution keeps the routine body unchanged', () async {
    dashboard.sessions = [
      {
        'id': 'cron_job_19700101_001645',
        'source': 'cron',
        'started_at': 1005,
        'ended_at': 1008,
        'last_active': 1008,
        'is_active': false,
        'profile': 'default',
        'last_assistant_preview': 'Session result',
      },
    ];
    final row = await notify();
    expect(row['text'], 'Falló · Session result');
  });

  test('a delivery failure alerts even with no material preview', () async {
    // Completed execution, nothing delivered and no session preview: the old
    // rule suppressed it because execution.ok ignored delivery_outcome.
    final row = await notify(status: 'completed', delivery: 'failed');
    expect(row['title'], 'RTB-FLOW data');
    expect(row['text'], 'Falló · Entrega fallida');
    expect(row['alert'], isNotNull);
  });

  test('a delivery failure passes the failures-only mode', () async {
    await prefs.setString('notif_cron_mode_v1', 'failuresOnly');
    final row = await notify(status: 'completed', delivery: 'failed');
    expect(row['title'], 'RTB-FLOW data');
    expect(row['text'], 'Falló · Entrega fallida');
  });

  test('failures-only keeps suppressing a delivered run', () async {
    await prefs.setString('notif_cron_mode_v1', 'failuresOnly');
    await discovery.discoverCronRuns(service, prefs, [connection]);
    dashboard.status = 'completed';
    dashboard.deliveryOutcome = 'delivered';
    await discovery.discoverCronRuns(service, prefs, [connection]);
    expect(sink.posts, isEmpty);
  });

  for (final hasHistory in [false, true]) {
    test(
      'bound session summary takes precedence over history ($hasHistory)',
      () async {
        dashboard.sessions = [
          {
            'id': 'cron_job_19700101_001645',
            'source': 'cron',
            'started_at': 1005,
            'ended_at': 1008,
            'last_active': 1008,
            'is_active': false,
            'profile': 'default',
            'last_assistant_preview': 'Session result',
          },
        ];
        dashboard.runs = () async => {
          'runs': [
            if (hasHistory)
              {
                'id': 'output',
                'source': 'cron_output',
                'ended_at': 1005,
                'preview': 'History result',
              },
          ],
        };
        final row = await notify();
        expect(row['title'], 'RTB-FLOW data');
        expect(row['text'], 'Falló · Session result');
        expect(row['text'], isNot(contains('History result')));
        expect(sink.posts, hasLength(1));
      },
    );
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
    final row = await notify();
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
  test('failed preview still delivers status once', () async {
    dashboard.runs = () async => throw StateError('offline');
    final row = await notify();
    expect(row['title'], 'RTB-FLOW data');
    expect(row['text'], 'Falló');
  });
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

  for (final foreground in [false, true]) {
    test(
      'batch posts once after one shared fake deadline (foreground=$foreground)',
      () async {
        await prefs.setBool(BackgroundListener.uiForegroundKey, foreground);
        final second = SavedConnection(
          id: 'second',
          label: 'Second',
          host: '127.0.0.1',
          port: 8642,
          apiKey: 'test',
          dashboardUrl: 'http://127.0.0.1:9119',
        );
        dashboard.jobCount = 3;
        final started = Completer<void>();
        final results = List.generate(
          3,
          (_) => Completer<Map<String, dynamic>>(),
        );
        dashboard.runs = () {
          final index = dashboard.historyCalls - 1;
          if (dashboard.historyCalls == 3) started.complete();
          return results[index].future;
        };
        final deadlines = <void Function()>[];
        await runZoned(
          () async {
            await discovery.discoverCronRuns(service, prefs, [
              connection,
              second,
            ]);
            dashboard.status = 'failed';
            otherDashboard.listingGate = Completer<void>();
            otherDashboard.listingEntered = Completer<void>();
            final tick = discovery.discoverCronRuns(service, prefs, [
              connection,
              second,
            ]);
            await otherDashboard.listingEntered!.future.timeout(
              const Duration(seconds: 5),
            );
            await started.future.timeout(const Duration(seconds: 5));
            expect(sink.posts, isEmpty);
            expect(notices, isEmpty);
            results.first.complete({
              'runs': [rowAt(1005, 'first')],
            });
            await Future<void>.delayed(Duration.zero);
            expect(deadlines, hasLength(3));
            for (final deadline in deadlines) {
              deadline();
            }
            for (
              var i = 0;
              i < 100 && (foreground ? notices.length : sink.posts.length) < 3;
              i++
            ) {
              await Future<void>.delayed(const Duration(milliseconds: 10));
            }
            final shown = foreground
                ? notices.map((n) => n.body).toList()
                : sink.posts.map((p) => p['text'].toString()).toList();
            expect(shown, hasLength(3));
            expect(shown.where((text) => text.contains('first')), hasLength(1));
            expect(otherDashboard.listingGate!.isCompleted, isFalse);
            otherDashboard.listingGate!.complete();
            await tick;
            results[1].complete({
              'runs': [rowAt(1005, 'late')],
            });
            results[2].complete({
              'runs': [rowAt(1005, 'later')],
            });
            await Future<void>.delayed(Duration.zero);
            expect(foreground ? notices.length : sink.posts.length, 3);
          },
          zoneSpecification: ZoneSpecification(
            createTimer: (self, parent, zone, duration, callback) {
              if (duration == const Duration(seconds: 2)) {
                final timer = ManualTimer(() => zone.run(callback));
                deadlines.add(timer.fire);
                return timer;
              }
              return parent.createTimer(zone, duration, callback);
            },
          ),
        );
      },
    );
  }
  test('foreground forwards one notice with the matched preview', () async {
    await prefs.setBool(BackgroundListener.uiForegroundKey, true);
    dashboard.runs = () async => {
      'runs': [rowAt(1005, 'matched result')],
    };
    await discovery.discoverCronRuns(service, prefs, [connection]);
    dashboard.status = 'failed';
    await discovery.discoverCronRuns(service, prefs, [connection]);
    expect(notices, hasLength(1));
    expect(notices.single.title, 'Falló una tarea programada');
    expect(notices.single.body, contains('matched result'));
    expect(sink.posts, isEmpty);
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
  for (final key in [
    'notif_routine_details',
    'notif_hide_sensitive_content',
    'app_lock_enabled',
  ]) {
    test('foreground insertion rechecks $key', () async {
      await prefs.setBool(BackgroundListener.uiForegroundKey, true);
      dashboard.runs = () async => {
        'runs': [rowAt(1005, 'private result')],
      };
      await discovery.discoverCronRuns(service, prefs, [connection]);
      final gate = Completer<void>();
      final entered = Completer<void>();
      service.beforeForegroundDiscoveryForTest = () {
        entered.complete();
        return gate.future;
      };
      dashboard.status = 'failed';
      final tick = discovery.discoverCronRuns(service, prefs, [connection]);
      await entered.future.timeout(const Duration(seconds: 3));
      await prefs.setBool(key, key != 'notif_routine_details');
      gate.complete();
      await tick;
      expect(notices, hasLength(1));
      expect(notices.single.title, 'Nueva actividad en Hermes');
      expect(notices.single.body, 'Toca para verla');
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
    final row = await notify();
    final text = row['text']! as String;
    expect(text, startsWith('Falló · hello long'));
    expect(text, isNot(contains('\n')));
    expect(text.runes.length, lessThanOrEqualTo(310));
  });
}
