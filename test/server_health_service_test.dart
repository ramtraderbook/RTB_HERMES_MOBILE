import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/server_health_service.dart';

void main() {
  test('automatic refresh reads only dashboard, preserving bridge snapshot', () async {
    var bridgeCalls = 0;
    final service = ServerHealthService(
      dashboardRead: () async => {'gateway_running': true},
      bridgeRead: () async { bridgeCalls++; return {'outbox': {'pending': 3}}; },
    );
    final initial = await service.refresh();
    expect(initial.gatewayRunning, isTrue);
    expect(initial.pending, isNull);
    expect(bridgeCalls, 0);
    final first = await service.refresh(includeBridge: true);
    expect(first.pending, 3);
    final next = await service.refresh();
    expect(next.gatewayRunning, isTrue);
    expect(next.pending, 3);
    expect(bridgeCalls, 1);
  });

  test('failed reads fail independently and a missing bridge is unavailable', () async {
    final service = ServerHealthService(
      dashboardRead: () async => {'gateway_running': false},
      bridgeRead: () async => throw StateError('unavailable'),
    );
    final result = await service.refresh(includeBridge: true);
    expect(result.dashboardReachable, isTrue);
    expect(result.gatewayRunning, isFalse);
    expect(result.bridgeReachable, isFalse);
    expect(result.pending, isNull);
  });
}
