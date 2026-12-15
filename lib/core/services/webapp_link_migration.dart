import 'package:shared_preferences/shared_preferences.dart';

import 'connection_manager.dart';

class PreferencesWebappDismissalStore implements WebappDismissalStore {
  PreferencesWebappDismissalStore(this.prefs);
  final SharedPreferences prefs;
  static const prefix = 'webapp_link_dismissed_';

  @override
  Future<bool> isDismissed(String connectionId) async =>
      prefs.getBool('$prefix$connectionId') ?? false;

  @override
  Future<void> setDismissed(String connectionId, bool dismissed) async {
    await prefs.setBool('$prefix$connectionId', dismissed);
  }
}

WebappLinkMigration productionWebappLinkMigration(
  ConnectionManager manager, {
  Future<bool> Function(Uri)? probe,
  Future<bool> Function(Uri, SavedConnection)? verifyAuthenticated,
  Future<void> Function(String)? reconnect,
  bool Function(String)? hasRetainedChats,
}) => WebappLinkMigration(
  hasRetainedChats: hasRetainedChats,
  store: PreferencesWebappDismissalStore(manager.prefs),
  probe: probe ?? (uri) async {
    final conn = manager.resolveActiveConnection();
    if (conn == null) return false;
    final client = ApiClient.forConnection(conn.copyWith(dashboardUrl: uri.toString()));
    try {
      return await client.healthReachable();
    } finally {
      client.close();
    }
  },
  verify: (id, uri) async {
    final conn = manager.resolveActiveConnection();
    if (conn == null || conn.id != id ||
        webappCandidateFor(conn.dashboardUri ?? Uri.parse(conn.effectiveDashboardUrl)) != uri) {
      return false;
    }
    if (verifyAuthenticated != null) return verifyAuthenticated(uri, conn);
    final secrets = await manager.getDashboardSecrets(id);
    return verifyWebappAuthenticated(uri, conn, secrets);
  },
  updateUrl: (id, uri) async {
    final conn = manager.resolveActiveConnection();
    if (conn == null || conn.id != id ||
        webappCandidateFor(conn.dashboardUri ?? Uri.parse(conn.effectiveDashboardUrl)) != uri) {
      throw StateError('Active connection changed');
    }
    await manager.upsertConnection(conn.copyWith(dashboardUrl: uri.toString()));
    if (reconnect != null) await reconnect(id);
  },
);

/// Checks the protected status endpoint with the saved Dashboard credentials.
Future<bool> verifyWebappAuthenticated(
  Uri candidate,
  SavedConnection connection,
  DashboardSecrets secrets,
) async {
  final client = DashboardClient.forConnection(
    connection.copyWith(dashboardUrl: candidate.toString()),
    secrets: secrets,
  );
  try {
    await client.apiGetWithin('status', timeout: const Duration(seconds: 10));
    return true;
  } catch (_) {
    return false;
  } finally {
    client.close();
  }
}

/// Returns the corresponding Webapp URL for a supported Dashboard URL.
Uri? webappCandidateFor(Uri dashboard) {
  if (dashboard.host.isEmpty) return null;
  if ((dashboard.scheme == 'http' || dashboard.scheme == 'https') &&
      (dashboard.host == 'localhost' || dashboard.host == '127.0.0.1') &&
      dashboard.port == 9120) {
    return dashboard.replace(port: 9121);
  }
  if (dashboard.scheme == 'https' && dashboard.port == 443) {
    return dashboard.replace(port: 8443);
  }
  return null;
}

/// Persistence of the user's dismissal, scoped to a connection ID.
abstract interface class WebappDismissalStore {
  Future<bool> isDismissed(String connectionId);
  Future<void> setDismissed(String connectionId, bool dismissed);
}

class WebappLinkMigration {
  WebappLinkMigration({
    required this.store,
    required this.probe,
    required this.updateUrl,
    this.verify,
    this.hasRetainedChats,
  });

  final WebappDismissalStore store;
  final Future<bool> Function(Uri) probe;
  final Future<bool> Function(String connectionId, Uri candidate)? verify;
  final Future<void> Function(String connectionId, Uri newUrl) updateUrl;
  final bool Function(String connectionId)? hasRetainedChats;
  bool restartRequired = false;
  final Map<String, (Uri, Future<bool>)> _offers = {};

  Future<Uri?> offerFor(String connectionId, Uri url) async {
    final candidate = webappCandidateFor(url);
    if (candidate == null || await store.isDismissed(connectionId)) return null;
    if (_offers[connectionId]?.$1 != candidate) _offers.remove(connectionId);
    final cached = _offers.putIfAbsent(
      connectionId,
      () => (candidate, Future.sync(() => probe(candidate))),
    );
    if (cached.$1 != candidate || !await cached.$2) return null;
    return candidate;
  }

  Future<bool> accept(String connectionId, Uri url) async {
    final candidate = webappCandidateFor(url);
    if (candidate == null) return false;
    try {
      if (!await (verify?.call(connectionId, candidate) ?? probe(candidate))) return false;
    } catch (_) {
      return false;
    }
    await updateUrl(connectionId, candidate);
    restartRequired = hasRetainedChats?.call(connectionId) ?? false;
    return true;
  }

  Future<void> dismiss(String id) => store.setDismissed(id, true);

  Future<void> reoffer(String id) => store.setDismissed(id, false);
}
