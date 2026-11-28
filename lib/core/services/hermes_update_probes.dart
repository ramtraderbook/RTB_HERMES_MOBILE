import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'connection_manager.dart';
import 'hermes_update_monitor.dart';
import 'origin_bound_http_client.dart';

const _statusRedirectLimit = 5;
const _statusRedirectCodes = {301, 302, 303, 307, 308};

/// Public Dashboard status. A reverse proxy may canonicalize the path on
/// the same HTTPS origin. Follow only that redirect, without credentials,
/// and keep the shared HTTP client's automatic redirect guard enabled.
Future<Map<String, dynamic>?> readPublicHermesStatus(
  SavedConnection connection,
) async {
  final base = connection.effectiveDashboardUrl.replaceAll(RegExp(r'/+$'), '');
  final origin = Uri.parse('$base/api/status');
  if (origin.userInfo.isNotEmpty) return null;

  final client = OriginBoundHttpClient();
  try {
    return await _readStatus(
      client,
      origin,
    ).timeout(const Duration(seconds: 8));
  } finally {
    client.close();
  }
}

Future<Map<String, dynamic>?> _readStatus(
  OriginBoundHttpClient client,
  Uri origin,
) async {
  var current = origin;
  for (var redirects = 0; ; redirects++) {
    final response = await client.get(current);
    if (response.statusCode == 200) {
      final data = jsonDecode(response.body);
      return data is Map<String, dynamic> ? data : null;
    }
    if (origin.scheme != 'https' ||
        redirects == _statusRedirectLimit ||
        !_statusRedirectCodes.contains(response.statusCode)) {
      return null;
    }
    final location = response.headers['location']?.trim();
    if (location == null || location.isEmpty) return null;
    final next = current.resolve(location);
    if (next.scheme != 'https' ||
        next.host != origin.host ||
        next.port != origin.port ||
        next.userInfo.isNotEmpty) {
      return null;
    }
    current = next;
  }
}

/// Data sources that follow a server update of [connection]. They use their
/// own Dashboard client (closed with the session), because the session
/// outlives the screen that started it.
HermesUpdateProbes hermesUpdateProbesFor(
  SavedConnection connection,
  HermesUpdateSession session,
) {
  final client = DashboardClient.lazy(connection);
  session.result.whenComplete(client.close);
  Future<Map<String, dynamic>?> publicStatus() async {
    try {
      return await readPublicHermesStatus(connection);
    } catch (_) {
      return null;
    }
  }

  return HermesUpdateProbes(
    actionStatus: () async {
      try {
        return await client.getUpdateActionStatus();
      } on DashboardHttpException catch (e) {
        if (e.statusCode == 404) throw const HermesUpdateEndpointMissing();
        rethrow;
      }
    },
    serverStatus: publicStatus,
    updateStillAvailable: () async {
      try {
        final check = await client.checkUpdate(force: true);
        final available = check['update_available'];
        return available is bool ? available : null;
      } catch (_) {
        return null;
      }
    },
  );
}

/// Resumes every server update persisted before Android killed the process
/// (cold start, back to foreground, App Lock opened). Updates of deleted
/// connections are dropped. Callers gate this on App Lock.
Future<void> resumePersistedHermesUpdates(
  Iterable<SavedConnection> connections,
) async {
  try {
    for (final id in await HermesUpdateSession.persistedConnectionIds()) {
      SavedConnection? connection;
      for (final candidate in connections) {
        if (candidate.id == id) connection = candidate;
      }
      if (connection == null) {
        await HermesUpdateSession.discardPersisted(id);
        continue;
      }
      final session = await HermesUpdateSession.resumePersisted(id);
      if (session == null) continue;
      unawaited(session.track(hermesUpdateProbesFor(connection, session)));
    }
  } catch (error) {
    debugPrint('[hermes-update] resume failed (${error.runtimeType})');
  }
}
