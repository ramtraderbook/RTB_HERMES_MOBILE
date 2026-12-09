// SPDX-License-Identifier: GPL-3.0-only
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/notifications/background_listener.dart';
import 'package:hermes_android/core/services/notifications/notification_delivery_store.dart';
import 'package:hermes_android/core/services/notifications/notification_service.dart';
import 'package:hermes_android/core/services/tui_gateway_client.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart' as sqflite;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../support/remove_test_dir.dart';
import 'listener_idle_support.dart';

class _Dashboard extends DashboardClient {
  _Dashboard() : super(host: '127.0.0.1', port: 1, manualToken: 'x');
  String latest = 'baseline';
  bool scriptOnly = false;
  bool unknown = false;
  @override
  Future<Map<String, dynamic>> apiGet(String endpoint, {bool retried = false}) async {
    if (endpoint.startsWith('cron/jobs/job-1/runs')) {
      return {'runs': [
        {'id': 'first', 'session_id': 's1', 'status': unknown ? 'unknown' : 'failed', 'ended_at': 100},
        {'id': 'second', 'session_id': 's2', 'status': 'failed', 'ended_at': 101},
        {'id': 'third', 'session_id': 's3', 'status': 'completed', 'ended_at': 102},
        {'id': 'fourth', 'session_id': 's4', 'status': 'unknown', 'ended_at': 103},
      ]};
    }
    if (endpoint.startsWith('cron/jobs')) {
      return {'jobs': [{'id': 'job-1', 'name': 'Routine', 'no_agent': scriptOnly, 'deliver': 'local', 'latest_execution': {'id': latest, 'status': 'failed'}}]};
    }
    return {'sessions': []};
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  sqflite.databaseFactory = databaseFactoryFfi;

  for (final scenario in ['two fires', 'empty inbox script-only failure', 'transient inbox error', 'unknown status retries', 'failures only', 'restart pending retry', 'unsupported inbox']) {
  test(scenario, () async {
    final dir = await Directory.systemTemp.createTemp('inbox-supplement-');
    addTearDown(() => removeTestDir(dir));
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    NotificationService.setAutomationNotificationsEnabledForTest(true);
    SharedPreferences.setMockInitialValues({'app_locale': 'en', 'notif_perm_requested': true, 'notif_background_listen': true, 'notif_hide_sensitive_content': false, 'notif_cron_results': true, if (scenario == 'failures only') 'notif_cron_mode_v1': 'failuresOnly'});
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const channel = MethodChannel('dexterous.com/flutter/local_notifications');
    final shown = <Object?>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'show') shown.add(call.arguments);
      return switch (call.method) {
        'initialize' || 'areNotificationsEnabled' => true,
        'getNotificationAppLaunchDetails' => <String, dynamic>{'notificationLaunchedApp': false, 'notificationResponse': null},
        _ => null,
      };
    });
    final prefs = await SharedPreferences.getInstance();
    final notif = NotificationService(prefs, deliveryStore: NotificationDeliveryStore(databaseFactory: databaseFactoryFfi, databasePath: '${dir.path}/delivery.db'))..appInForeground = false;
    await notif.init();
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    var items = <Map<String, Object>>[];
    var inboxReads = 0;
    server.listen((request) async {
      final socket = await WebSocketTransformer.upgrade(request);
      socket.add(jsonEncode({'jsonrpc': '2.0', 'method': 'event', 'params': {'type': 'gateway.ready', 'payload': {'change_events': false}}}));
      socket.listen((raw) {
        final rpc = jsonDecode(raw as String) as Map;
        if (rpc['method'] == 'inbox.list') inboxReads++;
        socket.add(jsonEncode({'jsonrpc': '2.0', 'id': rpc['id'], if (rpc['method'] == 'inbox.list' && scenario == 'unsupported inbox') 'error': {'code': -32601, 'message': 'Method not found'} else if (rpc['method'] == 'inbox.list' && (scenario == 'transient inbox error' || scenario == 'restart pending retry') && inboxReads == 1) 'error': {'code': -32000, 'message': 'temporary'} else 'result': rpc['method'] == 'inbox.list' ? {'items': items, 'unread_count': items.length} : <String, Object>{}}));
      });
    });
    final connection = SavedConnection(id: 'node', label: 'node', host: '127.0.0.1', port: 8642, apiKey: 'unused', dashboardUrl: 'http://127.0.0.1:${server.port}');
    final client = TuiGatewayClient(connection, dashboard: IdleTicket(), heartbeatInterval: Duration.zero);
    final dashboard = _Dashboard();
    BackgroundAutomationDiscovery createDiscovery() => BackgroundAutomationDiscovery(dashboardClients: BackgroundDashboardClientCache(create: (_) => dashboard), discoveryBackoff: BackgroundDiscoveryBackoff(), keptGateway: (_) => client, sendToMain: (_) {});
    var discovery = createDiscovery();
    addTearDown(() async {
      discovery.close();
      await client.close();
      await server.close(force: true);
      await notif.closeDelivery();
      messenger.setMockMethodCallHandler(channel, null);
      debugDefaultTargetPlatformOverride = null;
      NotificationService.setAutomationNotificationsEnabledForTest(false);
    });
    await client.connect();
    await discovery.discoverCronRuns(notif, prefs, [connection]);
    await discovery.discoverCronRuns(notif, prefs, [connection]);
    expect(inboxReads, 0, reason: 'idle polls must not read the inbox');
    dashboard.latest = 'second';
    dashboard.scriptOnly = scenario == 'empty inbox script-only failure';
    dashboard.unknown = scenario == 'unknown status retries';
    items = scenario == 'empty inbox script-only failure' ? [] : [
      {'session_id': 's2', 'job_id': 'job-1', 'job_name': 'Routine', 'delivered_at': 101, 'preview': 'Second', 'unread': true, 'running': false},
      {'session_id': 's1', 'job_id': 'job-1', 'job_name': 'Routine', 'delivered_at': 100, 'preview': 'First', 'unread': true, 'running': false},
      if (scenario == 'failures only') ...[
        {'session_id': 's3', 'job_id': 'job-1', 'job_name': 'Routine', 'delivered_at': 102, 'preview': 'Success', 'unread': true, 'running': false},
        {'session_id': 's4', 'job_id': 'job-1', 'job_name': 'Routine', 'delivered_at': 103, 'preview': 'Unknown', 'unread': true, 'running': false},
      ],
    ];
    await discovery.discoverCronRuns(notif, prefs, [connection]);
    if (scenario == 'restart pending retry') {
      expect(shown, hasLength(1));
      discovery.close();
      discovery = createDiscovery();
      await discovery.discoverCronRuns(notif, prefs, [connection]);
      expect(shown, hasLength(2));
      await discovery.discoverCronRuns(notif, prefs, [connection]);
      expect(shown, hasLength(2));
      expect(inboxReads, 2);
    } else if (scenario == 'unsupported inbox') {
      expect(shown, hasLength(1));
      dashboard.latest = 'third';
      await discovery.discoverCronRuns(notif, prefs, [connection]);
      await discovery.discoverCronRuns(notif, prefs, [connection]);
      expect(shown, hasLength(2));
      expect(inboxReads, 1);
    } else if (scenario == 'unknown status retries') {
      expect(shown, hasLength(1));
      final unknownIdentity = BackgroundCronWatch.notificationIdentity(
        connId: connection.id,
        profile: 'default',
        execution: const CronExecutionSnapshot(jobKey: 'default::job-1', jobId: 'job-1', title: 'Routine', profile: 'default', executionId: 'first', status: 'unknown'),
      );
      expect(await notif.hasDiscoveryEvent(unknownIdentity), isFalse);
      for (var i = 0; i < 3; i++) {
        await discovery.discoverCronRuns(notif, prefs, [connection]);
        expect(shown, hasLength(1));
        expect(await notif.hasDiscoveryEvent(unknownIdentity), isFalse);
      }
      await discovery.discoverCronRuns(notif, prefs, [connection]);
      expect(shown, hasLength(2));
      final extra = shown.last as Map;
      expect('${extra['body']}'.toLowerCase(), isNot(contains('failed')));
      expect('${extra['body']}'.toLowerCase(), isNot(contains('completed')));
      expect(inboxReads, 5);
    } else if (scenario == 'failures only') {
      for (var i = 0; i < 5; i++) {
        await discovery.discoverCronRuns(notif, prefs, [connection]);
      }
      expect(shown, hasLength(2));
      expect(shown.map((event) => '${(event as Map)['body']}'), everyElement(contains('Failed')));
    } else {
      await discovery.discoverCronRuns(notif, prefs, [connection]);
      expect(shown, hasLength(scenario == 'empty inbox script-only failure' ? 1 : 2));
      expect(inboxReads, scenario == 'transient inbox error' ? 2 : 1);
    }
  });
  }
}
