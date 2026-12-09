import '../models/server_health.dart';
import 'connection_manager.dart';
import 'hermes_update_probes.dart';

typedef HealthRead = Future<Map<String, dynamic>?> Function();

class ServerHealthService {
  ServerHealthService({required this.dashboardRead, required this.bridgeRead});
  final HealthRead dashboardRead;
  final HealthRead bridgeRead;

  factory ServerHealthService.forConnection(SavedConnection connection) {
    return ServerHealthService(
      dashboardRead: () => readPublicHermesStatus(connection),
      bridgeRead: () async {
        final client = DashboardClient.lazy(connection);
        try {
          return await client.apiGetBoundedWithin(
            'plugins/rtb_memory_bridge/status',
            maxBytes: 256 * 1024,
            timeout: const Duration(seconds: 10),
          );
        } finally {
          client.close();
        }
      },
    );
  }

  Map<String, dynamic>? _bridge;
  int _bridgeGeneration = 0;
  Future<Map<String, dynamic>?>? _dashboardInFlight;
  Future<Map<String, dynamic>?>? _bridgeInFlight;

  Future<Map<String, dynamic>?> _dashboardOnce() {
    final current = _dashboardInFlight;
    if (current != null) return current;
    final future = _safeRead(dashboardRead);
    _dashboardInFlight = future;
    future.whenComplete(() {
      if (identical(_dashboardInFlight, future)) _dashboardInFlight = null;
    });
    return future;
  }

  Future<Map<String, dynamic>?> _bridgeOnce() {
    final current = _bridgeInFlight;
    if (current != null) return current;
    final future = _safeRead(bridgeRead);
    _bridgeInFlight = future;
    future.whenComplete(() {
      if (identical(_bridgeInFlight, future)) _bridgeInFlight = null;
    });
    return future;
  }

  Future<Map<String, dynamic>?> _safeRead(HealthRead read) async {
    try {
      return await read();
    } catch (_) {
      return null;
    }
  }

  Future<ServerHealth> refresh({bool includeBridge = false}) async {
    final dashboardFuture = _dashboardOnce();
    if (includeBridge) {
      final generation = ++_bridgeGeneration;
      final bridge = await _bridgeOnce();
      if (generation == _bridgeGeneration) _bridge = bridge;
    }
    return ServerHealth.fromResponses(
      dashboard: await dashboardFuture,
      bridge: _bridge,
    );
  }
}
