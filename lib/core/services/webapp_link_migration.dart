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
  });

  final WebappDismissalStore store;
  final Future<bool> Function(Uri) probe;
  final Future<void> Function(String connectionId, Uri newUrl) updateUrl;
  final Map<String, (Uri, Future<bool>)> _offers = {};

  Future<Uri?> offerFor(String connectionId, Uri url) async {
    final candidate = webappCandidateFor(url);
    if (candidate == null || await store.isDismissed(connectionId)) return null;
    final cached = _offers.putIfAbsent(
      connectionId,
      () => (candidate, Future.sync(() => probe(candidate))),
    );
    if (cached.$1 != candidate || !await cached.$2) return null;
    return candidate;
  }

  Future<bool> accept(String connectionId, Uri url) async {
    final candidate = webappCandidateFor(url);
    if (candidate == null || !await probe(candidate)) return false;
    await updateUrl(connectionId, candidate);
    return true;
  }

  Future<void> dismiss(String id) => store.setDismissed(id, true);

  Future<void> reoffer(String id) => store.setDismissed(id, false);
}
