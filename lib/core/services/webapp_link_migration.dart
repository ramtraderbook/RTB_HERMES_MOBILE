import 'package:shared_preferences/shared_preferences.dart';

import 'connection_manager.dart';

enum WebappLinkResult { switched, wrongCredentials, privateLaunch, network, unknown }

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
  Future<WebappLinkResult> Function(Uri, SavedConnection)? verifyAuthenticated,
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
      return WebappLinkResult.unknown;
    }
    if (verifyAuthenticated != null) return verifyAuthenticated(uri, conn);
    return verifyWebappAuthenticated(uri, conn);
  },
  updateUrl: (id, uri) async {
    final conn = manager.resolveActiveConnection();
    if (conn == null || conn.id != id ||
        webappCandidateFor(conn.dashboardUri ?? Uri.parse(conn.effectiveDashboardUrl)) != uri) {
      throw StateError('Active connection changed');
    }
    final previousUrl = conn.dashboardUrl;
    final candidateUrl = uri.toString();
    // A URL-only upsert leaves credentials in secure storage untouched.
    await manager.upsertConnection(
      conn.copyWith(apiKey: '', dashboardUrl: candidateUrl),
    );
    try {
      if (reconnect != null) await reconnect(id);
    } catch (_) {
      final current = manager.getConnections().where((c) => c.id == id).firstOrNull;
      if (current != null && current.dashboardUrl == candidateUrl) {
        // Unlike copyWith, this can restore a null URL without touching secrets.
        await manager.upsertConnection(SavedConnection.fromMap({
          ...current.toMap(),
          'dashboard_url': previousUrl,
        }));
      }
      rethrow;
    }
  },
);

/// Verifies a protected identity endpoint with the saved Dashboard credentials.
Future<WebappLinkResult> verifyWebappAuthenticated(
  Uri candidate,
  SavedConnection connection,
) async {
  DashboardClient? client;
  try {
    client = DashboardClient.lazy(
      connection.copyWith(dashboardUrl: candidate.toString()),
    );
    final identity = await client.apiGetWithin(
      'auth/me', timeout: const Duration(seconds: 10),
    );
    final userId = identity['user_id'];
    return userId is String && userId.isNotEmpty
        ? WebappLinkResult.switched
        : WebappLinkResult.unknown;
  } catch (error) {
    return _failureResult(error);
  } finally {
    client?.close();
  }
}

WebappLinkResult _failureResult(Object error) => switch (error) {
  DashboardAuthException(cause: DashboardAuthFailureCause.privateLaunch) =>
    WebappLinkResult.privateLaunch,
  DashboardAuthException(cause: DashboardAuthFailureCause.transport) =>
    WebappLinkResult.network,
  DashboardAuthException(code: DashboardAuthFailureCode.invalidCredentials, statusCode: 401) =>
    WebappLinkResult.wrongCredentials,
  _ when isDashboardTransportFailure(error) => WebappLinkResult.network,
  _ => WebappLinkResult.unknown,
};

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
  final Future<WebappLinkResult> Function(String connectionId, Uri candidate)? verify;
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

  /// Compatibility for callers that only need to know whether the link changed.
  Future<bool> accept(String connectionId, Uri url) async =>
      await acceptWithResult(connectionId, url) == WebappLinkResult.switched;

  Future<WebappLinkResult> acceptWithResult(String connectionId, Uri url) async {
    final candidate = webappCandidateFor(url);
    if (candidate == null) return WebappLinkResult.unknown;
    final verifier = verify;
    try {
      final result = verifier != null
          ? await verifier(connectionId, candidate)
          : await probe(candidate)
              ? WebappLinkResult.switched
              : WebappLinkResult.unknown;
      if (result != WebappLinkResult.switched) return result;
      await updateUrl(connectionId, candidate);
      restartRequired = hasRetainedChats?.call(connectionId) ?? false;
      return WebappLinkResult.switched;
    } catch (error) {
      return _failureResult(error);
    }
  }

  Future<void> dismiss(String id) => store.setDismissed(id, true);

  Future<void> reoffer(String id) => store.setDismissed(id, false);
}
