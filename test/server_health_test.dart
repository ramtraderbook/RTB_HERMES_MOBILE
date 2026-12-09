import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/models/server_health.dart';

void main() {
  test('projects dashboard and bridge health without unrelated data', () {
    final health = ServerHealth.fromResponses(
      dashboard: {
        'gateway_running': true,
        'gateway_state': 'running',
        'gateway_platforms': {'telegram': {'state': 'connected'}},
      },
      bridge: {
        'store': 'available',
        'outbox': {'pending': 2, 'failed': 1},
      },
    );
    expect(health.dashboardReachable, isTrue);
    expect(health.gatewayState, 'running');
    expect(health.platforms['telegram'], 'connected');
    expect(health.engramReachable, isTrue);
    expect(health.pending, 2);
    expect(health.failed, 1);
    expect(health.leased, isNull);
  });

  test('aggregate counts and profiles override legacy counts', () {
    final health = ServerHealth.fromResponses(dashboard: {}, bridge: {
      'outbox': {'pending': 1},
      'outbox_all': {'pending': 4, 'failed': 2},
      'outbox_by_profile': {'bot': {'pending': 3, 'failed': 2}},
    });
    expect(health.allProfiles, isTrue);
    expect(health.pending, 4);
    expect(health.failed, 2);
    expect(health.profiles['bot']?.pending, 3);
    expect(health.profiles['bot']?.failed, 2);
  });

  test('missing responses remain unknown and gateway down is retained', () {
    final health = ServerHealth.fromResponses(
      dashboard: {'gateway_running': false},
      bridge: null,
    );
    expect(health.gatewayRunning, isFalse);
    expect(health.bridgeReachable, isFalse);
    expect(health.engramReachable, isNull);
    expect(health.pending, isNull);
  });
}
