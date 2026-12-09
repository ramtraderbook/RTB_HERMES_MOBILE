class ServerHealthQueue {
  const ServerHealthQueue(this.pending, this.failed, this.leased);
  final int? pending;
  final int? failed;
  final int? leased;
}

class ServerHealthFailure {
  const ServerHealthFailure(this.errorClass, this.message, this.time);
  final String errorClass;
  final String message;
  final DateTime? time;
}

/// A deliberately narrow projection of the two server health responses.
/// Missing or malformed fields remain unknown rather than being inferred.
class ServerHealth {
  const ServerHealth({
    required this.dashboardReachable,
    required this.bridgeReachable,
    this.gatewayRunning,
    this.gatewayState,
    this.platforms = const {},
    this.engramReachable,
    this.pending,
    this.failed,
    this.leased,
    this.failures = const [],
    this.allProfiles = false,
    this.profiles = const {},
  });

  final bool dashboardReachable;
  final bool bridgeReachable;
  final bool? gatewayRunning;
  final String? gatewayState;
  final Map<String, String> platforms;
  final bool? engramReachable;
  final int? pending;
  final int? failed;
  final int? leased;
  final List<ServerHealthFailure> failures;
  final bool allProfiles;
  final Map<String, ServerHealthQueue> profiles;

  factory ServerHealth.fromResponses({
    required Map<String, dynamic>? dashboard,
    required Map<String, dynamic>? bridge,
  }) {
    final rawPlatforms = dashboard?['gateway_platforms'];
    final platforms = <String, String>{};
    if (rawPlatforms is Map) {
      for (final name in const ['telegram', 'discord']) {
        final platform = rawPlatforms[name];
        if (platform is Map && platform['state'] is String) {
          platforms[name] = platform['state'] as String;
        }
      }
    }
    final aggregate = bridge?['status'] == 'denied' ? null : bridge?['outbox_all'];
    final allProfiles = aggregate is Map;
    final outbox = allProfiles ? aggregate : bridge?['outbox'];
    int? count(dynamic source, String key) {
      if (source is! Map) return null;
      final value = source[key];
      return value is int && value >= 0 ? value : null;
    }
    final profiles = <String, ServerHealthQueue>{};
    final rawProfiles = bridge?['outbox_by_profile'];
    if (allProfiles && rawProfiles is Map) {
      for (final entry in rawProfiles.entries) {
        final name = entry.key;
        if (name is! String || name.isEmpty || name.length > 100 ||
            RegExp(r'[\x00-\x1f\x7f-\x9f]').hasMatch(name) || entry.value is! Map) {
          continue;
        }
        profiles[name] = ServerHealthQueue(count(entry.value, 'pending'),
            count(entry.value, 'failed'), count(entry.value, 'leased'));
      }
    }

    final failures = <ServerHealthFailure>[];
    final history = bridge?['failure_history'];
    if (history is List && bridge?['status'] != 'denied') {
      for (final row in history) {
        final entries = row is Map ? row['failure_history'] : null;
        if (entries is! List) continue;
        for (final entry in entries) {
          if (entry is! Map) continue;
          final rawClass = entry['class'];
          final errorClass = rawClass is String &&
                  RegExp(r'^[A-Za-z]{1,60}(Error|Exception)$').hasMatch(rawClass)
              ? rawClass : 'Unknown';
          final rawMessage = entry['message'];
          final clean = rawMessage is String
              ? rawMessage.replaceAll(RegExp(r'[\x00-\x1f\x7f-\x9f]'), '')
              : '';
          final message = clean.length > 200 ? clean.substring(0, 200) : clean;
          final rawTime = entry['time'];
          failures.add(ServerHealthFailure(errorClass, message,
              rawTime is String ? DateTime.tryParse(rawTime) : null));
        }
      }
    }
    final store = bridge?['store'];
    return ServerHealth(
      dashboardReachable: dashboard != null,
      bridgeReachable: bridge != null && bridge['status'] != 'denied',
      gatewayRunning: dashboard?['gateway_running'] is bool
          ? dashboard!['gateway_running'] as bool
          : null,
      gatewayState: dashboard?['gateway_state'] is String
          ? dashboard!['gateway_state'] as String
          : null,
      platforms: Map.unmodifiable(platforms),
      engramReachable: store == 'available'
          ? true
          : store == 'unavailable'
          ? false
          : null,
      pending: count(outbox, 'pending'),
      failed: count(outbox, 'failed'),
      leased: count(outbox, 'leased'),
      allProfiles: allProfiles,
      profiles: Map.unmodifiable(profiles),
      failures: List.unmodifiable(failures),
    );
  }
}
