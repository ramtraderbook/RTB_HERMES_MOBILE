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
  Future<Map<String, dynamic>> Function()? runs;
  @override
  Future<Map<String, dynamic>> apiGet(
    String endpoint, {
    bool retried = false,
  }) async {
    if (endpoint.startsWith('cron/jobs/') && endpoint.contains('/runs')) {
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
              'finished_at': 1010,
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
  late SharedPreferences prefs;
  late NotificationService service;
  late BackgroundAutomationDiscovery discovery;
  late Sink sink;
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
    });
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => switch (call.method) {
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
      sendToMain: (_) {},
    );
    addTearDown(() async {
      discovery.close();
      await service.closeDelivery();
      messenger.setMockMethodCallHandler(channel, null);
      debugDefaultTargetPlatformOverride = null;
      NotificationService.setAutomationNotificationsEnabledForTest(false);
    });
  });
  Future<Map<String, Object?>> notify({String status = 'failed'}) async {
    await discovery.discoverCronRuns(service, prefs, [connection]);
    dashboard.status = status;
    await discovery.discoverCronRuns(service, prefs, [connection]);
    expect(sink.posts, hasLength(1));
    return sink.posts.single;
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
  for (final key in ['notif_routine_details', 'app_lock_enabled']) {
    test('$key keeps generic notification', () async {
      await prefs.setBool(key, key == 'app_lock_enabled');
      service.forceHideSensitiveContent = key == 'app_lock_enabled';
      dashboard.runs = () async => throw StateError('must not fetch');
      final row = await notify();
      expect(row['title'], 'Tareas programadas');
      expect(row['text'], 'Nueva actividad');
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
    });
  }
  for (final rows in [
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
      'ambiguous or unmatched history never supplies a preview (${rows.length})',
      () async {
        dashboard.runs = () async => {'runs': rows};
        final row = await notify();
        expect(row['title'], 'RTB-FLOW data');
        expect(row['text'], 'Falló');
      },
    );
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
