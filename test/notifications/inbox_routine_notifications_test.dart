import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/models/inbox_item.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/notifications/background_listener.dart';
import 'package:hermes_android/core/services/notifications/notification_delivery_store.dart';
import 'package:hermes_android/core/services/notifications/notification_service.dart';
import 'package:hermes_android/core/services/tui_gateway_client.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart' as sqflite;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../support/remove_test_dir.dart';

class InboxGateway extends TuiGatewayClient {
  InboxGateway(super.connection);
  List<InboxItem>? items = [];
  bool failList = false;
  @override
  Future<List<InboxItem>?> listInbox({String? profile}) async {
    if (failList) throw const SocketException('temporary');
    return items;
  }
}

class InboxDashboard extends DashboardClient {
  InboxDashboard() : super(host: '127.0.0.1', port: 1, manualToken: 'x');
  List<Map<String, dynamic>> jobs = [];
  List<Map<String, dynamic>> runs = [];
  @override
  Future<Map<String, dynamic>> apiGet(String endpoint, {bool retried = false}) async {
    if (endpoint.contains('/runs?')) return {'runs': runs};
    if (endpoint.startsWith('cron/jobs')) return {'jobs': jobs};
    return {'sessions': <Object>[]};
  }
}

InboxItem item(String id) => InboxItem(
  sessionId: id, jobId: 'job-1', jobName: 'Nightly',
  deliveredAt: DateTime.utc(2025), preview: 'Finished', unread: true, running: false,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  sqflite.databaseFactory = databaseFactoryFfi;
  const channel = MethodChannel('dexterous.com/flutter/local_notifications');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  for (final scenario in ['two fires', 'restart', 'unsupported', 'privacy', 'failure', 'transient', 'ambiguous', 'ambiguous failure']) {
  test('inbox routines: $scenario', () async {
    final dir = await Directory.systemTemp.createTemp('inbox-routines-');
    addTearDown(() => removeTestDir(dir));
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    AndroidFlutterLocalNotificationsPlugin.registerWith();
    NotificationService.setAutomationNotificationsEnabledForTest(true);
    SharedPreferences.setMockInitialValues({
      'app_locale': 'en', 'notif_perm_requested': true,
      'notif_background_listen': true, 'notif_cron_results': true,
      'notif_hide_sensitive_content': false,
    });
    final shown = <Map>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'show') shown.add(call.arguments as Map);
      return switch (call.method) {
        'initialize' || 'areNotificationsEnabled' => true,
        'getNotificationAppLaunchDetails' => <String, dynamic>{
          'notificationLaunchedApp': false, 'notificationResponse': null,
        },
        _ => null,
      };
    });
    final prefs = await SharedPreferences.getInstance();
    final notif = NotificationService(prefs, deliveryStore: NotificationDeliveryStore(
      databaseFactory: databaseFactoryFfi, databasePath: '${dir.path}/delivery.db',
    ))..appInForeground = false;
    final connection = SavedConnection(id: 'node', label: 'Node', host: '127.0.0.1', port: 8642, apiKey: 'unused');
    final gateway = InboxGateway(connection)..items = scenario == 'unsupported' ? null : [item('first'), item('second')];
    final dashboard = InboxDashboard();
    if (scenario == 'failure') {
      gateway.items = [item('first')];
      dashboard.runs = [{'id': 'first', 'status': 'failed'}];
      await prefs.setBool('rtb.notifications.quiet_enabled', true);
      await prefs.setInt('rtb.notifications.quiet_start', 0);
      await prefs.setInt('rtb.notifications.quiet_end', 0);
    }
    if (scenario.startsWith('ambiguous')) {
      gateway.items = [item('first')];
      dashboard.runs = [
        {'id': 'run-a', 'ended_at': 1735689600, 'status': 'completed'},
        {'id': 'run-b', 'ended_at': 1735689600, 'status': scenario == 'ambiguous failure' ? 'failed' : 'completed'},
      ];
      await prefs.setBool('rtb.notifications.quiet_enabled', true);
      await prefs.setInt('rtb.notifications.quiet_start', 0);
      await prefs.setInt('rtb.notifications.quiet_end', 0);
    }
    if (scenario == 'privacy') await prefs.setBool('notif_hide_sensitive_content', true);
    final discovery = BackgroundAutomationDiscovery(
      dashboardClients: BackgroundDashboardClientCache(create: (_) => dashboard),
      discoveryBackoff: BackgroundDiscoveryBackoff(),
      sendToMain: (_) {}, keptGateway: (_) => gateway,
    );
    addTearDown(() async {
      discovery.close();
      await gateway.close();
      await notif.closeDelivery();
      messenger.setMockMethodCallHandler(channel, null);
      debugDefaultTargetPlatformOverride = null;
      NotificationService.setAutomationNotificationsEnabledForTest(false);
    });
    await notif.init();
    if (scenario == 'transient') {
      gateway.failList = true;
      dashboard.jobs = [{'id': 'job-1', 'name': 'Nightly', 'latest_execution': {'id': 'old', 'status': 'failed'}}];
      await discovery.discoverCronRuns(notif, prefs, [connection]);
      dashboard.jobs = [{'id': 'job-1', 'name': 'Nightly', 'latest_execution': {'id': 'new', 'status': 'failed'}}];
      await discovery.discoverCronRuns(notif, prefs, [connection]);
      expect(shown, isEmpty);
      gateway.failList = false;
      await discovery.discoverCronRuns(notif, prefs, [connection]);
      expect(shown, hasLength(2));
      await discovery.discoverCronRuns(notif, prefs, [connection]);
      expect(shown, hasLength(2));
    } else if (scenario == 'unsupported') {
      dashboard.jobs = [{'id': 'job-1', 'name': 'Nightly', 'latest_execution': {'id': 'old', 'status': 'running'}}];
      await discovery.discoverCronRuns(notif, prefs, [connection]);
      dashboard.jobs = [{'id': 'job-1', 'name': 'Nightly', 'latest_execution': {'id': 'new', 'status': 'failed'}}];
      await discovery.discoverCronRuns(notif, prefs, [connection]);
      expect(shown, hasLength(1));
    } else {
      await discovery.discoverCronRuns(notif, prefs, [connection]);
      if (scenario.startsWith('ambiguous')) {
        expect(shown, hasLength(1));
        expect(shown.single['body'], startsWith(scenario == 'ambiguous failure' ? 'Failed' : 'Finished'));
        if (scenario == 'ambiguous failure') {
          expect((shown.single['platformSpecifics'] as Map)['silent'], isFalse);
        }
      } else if (scenario == 'failure') {
        expect(shown, hasLength(1));
        expect(shown.single['body'], contains('Failed'));
        expect((shown.single['platformSpecifics'] as Map)['silent'], isFalse);
      } else {
        expect(shown, hasLength(2));
        expect(shown.map((event) => event['id']).toSet(), hasLength(2));
        if (scenario == 'privacy') {
          expect('$shown', isNot(contains('Nightly')));
          expect('$shown', isNot(contains('Finished')));
        }
        if (scenario == 'restart') {
          final restarted = BackgroundAutomationDiscovery(
            dashboardClients: BackgroundDashboardClientCache(create: (_) => dashboard),
            discoveryBackoff: BackgroundDiscoveryBackoff(), sendToMain: (_) {},
            keptGateway: (_) => gateway,
          );
          addTearDown(restarted.close);
          await notif.closeDelivery();
          final restartedNotif = NotificationService(prefs, deliveryStore: NotificationDeliveryStore(
            databaseFactory: databaseFactoryFfi, databasePath: '${dir.path}/delivery.db',
          ))..appInForeground = false;
          addTearDown(restartedNotif.closeDelivery);
          await restartedNotif.init();
          await restarted.discoverCronRuns(restartedNotif, prefs, [connection]);
          expect(shown, hasLength(2));
        }
      }
    }
  });
  }
}
