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
