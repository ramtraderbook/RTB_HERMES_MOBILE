import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/models/inbox_item.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/new_session_launch_coordinator.dart';
import 'package:hermes_android/core/services/notifications/background_listener.dart';
import 'package:hermes_android/core/services/notifications/notification_service.dart';
import 'package:hermes_android/core/services/shared_gateway_pool.dart';
import 'package:hermes_android/core/services/tui_gateway_client.dart';
import 'package:shared_preferences/shared_preferences.dart';

class ReadGateway extends TuiGatewayClient {
  ReadGateway(super.connection);
  final calls = <String>[];
  bool fail = false;
  Completer<void>? entered;
  Completer<void>? gate;
  @override
  Future<void> readInbox(String sessionId, {String? profile}) async {
    calls.add('$profile:$sessionId');
    entered?.complete();
    if (gate != null) await gate!.future;
    if (fail) throw const SocketException('offline');
  }
  @override
  Future<List<InboxItem>?> listInbox({String? profile}) async => [];
}

class ReadDashboard extends DashboardClient {
  ReadDashboard() : super(host: '127.0.0.1', port: 1, manualToken: 'x');
  @override
  Future<Map<String, dynamic>> apiGet(String endpoint, {bool retried = false}) async => {'jobs': []};
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final scenario in ['success', 'failure', 'race']) {
  test('inbox read $scenario', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const secure = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
    messenger.setMockMethodCallHandler(secure, (_) async => null);
    final conn = SavedConnection(id: 'retry-node', label: 'Node', host: '127.0.0.1', port: 8642, apiKey: 'test');
    SharedPreferences.setMockInitialValues({
      'saved_connections': [jsonEncode(conn.toMap())],
      'notif_background_listen': true, 'notif_cron_results': true,
    });
    final prefs = await SharedPreferences.getInstance();
    final gateway = ReadGateway(conn)..fail = scenario == 'failure';
    if (scenario == 'race') {
      gateway.entered = Completer<void>();
      gateway.gate = Completer<void>();
    }
    final service = NotificationService(prefs, inboxGatewayFactory: (_) => gateway);
    service.onOpenSession = (_) => NavigationDeliveryOutcome.delivered;
    final discovery = BackgroundAutomationDiscovery(
      dashboardClients: BackgroundDashboardClientCache(create: (_) => ReadDashboard()),
      discoveryBackoff: BackgroundDiscoveryBackoff(),
      keptGateway: (_) => gateway, sendToMain: (_) {},
    );
    addTearDown(() async {
      discovery.close();
      await SharedGatewayPool.instance.closeAll();
      messenger.setMockMethodCallHandler(secure, null);
      debugDefaultTargetPlatformOverride = null;
    });
    final outcome = await service.deliverOpenForTesting(const NotificationOpen(
      connId: 'retry-node', sessionId: 'item-1', profile: 'default', inboxItem: true,
    ));
    expect(outcome, NavigationDeliveryOutcome.delivered);
    if (scenario == 'race') {
      await gateway.entered!.future;
      await discovery.discoverCronRuns(service, prefs, [conn]);
      expect(gateway.calls, ['default:item-1']);
      gateway.gate!.complete();
    }
    await service.inboxReadForTesting;
    expect(gateway.calls, ['default:item-1']);
    gateway.fail = false;
    await discovery.discoverCronRuns(service, prefs, [conn]);
    expect(gateway.calls, scenario == 'failure'
        ? ['default:item-1', 'default:item-1'] : ['default:item-1']);
    await discovery.discoverCronRuns(service, prefs, [conn]);
    expect(gateway.calls, hasLength(scenario == 'failure' ? 2 : 1));
  });
  }
}
