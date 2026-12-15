import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/webapp_link_migration.dart';

class MemoryDismissals implements WebappDismissalStore {
  final ids = <String>{};
  @override
  Future<bool> isDismissed(String id) async => ids.contains(id);
  @override
  Future<void> setDismissed(String id, bool dismissed) async {
    if (dismissed) { ids.add(id); } else { ids.remove(id); }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final dashboard = Uri.parse('https://example.ts.net/base?q=1');
  final candidate = Uri.parse('https://example.ts.net:8443/base?q=1');

  test('candidate rules preserve paths and reject unsupported endpoints', () {
    for (final entry in {
      'https://example.ts.net/base?q=1': 'https://example.ts.net:8443/base?q=1',
      'https://example.ts.net:443/path': 'https://example.ts.net:8443/path',
      'http://127.0.0.1:9120/path': 'http://127.0.0.1:9121/path',
      'https://localhost:9120/path': 'https://localhost:9121/path',
    }.entries) {
      expect(webappCandidateFor(Uri.parse(entry.key)), Uri.parse(entry.value));
    }
    for (final url in ['https://example.ts.net:8443', 'http://localhost:9121', 'https://example.ts.net:9999', 'http://example.ts.net']) {
      expect(webappCandidateFor(Uri.parse(url)), isNull);
    }
  });

  test('offers probe once, honor dismissal and reoffer', () async {
    final store = MemoryDismissals();
    var calls = 0;
    var healthy = false;
    final service = WebappLinkMigration(store: store, probe: (_) async { calls++; return healthy; }, updateUrl: (_, _) async {});
    expect(await service.offerFor('a', dashboard), isNull);
    healthy = true;
    expect(await service.offerFor('a', dashboard), isNull);
    expect(calls, 1);
    await service.dismiss('b');
    expect(await service.offerFor('b', dashboard), isNull);
    expect(calls, 1);
    await service.reoffer('b');
    expect(await service.offerFor('b', dashboard), candidate);
    expect(await service.offerFor('b', dashboard), candidate);
    expect(calls, 2);
  });

  test('accept rechecks and only updates after a successful probe', () async {
    var healthy = true;
    var probes = 0;
    final updates = <(String, Uri)>[];
    final service = WebappLinkMigration(store: MemoryDismissals(), probe: (_) async { probes++; return healthy; }, updateUrl: (id, url) async { updates.add((id, url)); });
    expect(await service.offerFor('a', dashboard), candidate);
    expect(await service.accept('a', dashboard), isTrue);
    expect(updates, [('a', candidate)]);
    healthy = false;
    expect(await service.accept('a', dashboard), isFalse);
    expect(updates, [('a', candidate)]);
    expect(probes, 3);
  });

  test('a failed health check leaves the URL unchanged', () async {
    var updates = 0;
    final service = WebappLinkMigration(
      store: MemoryDismissals(),
      probe: (_) async => throw StateError('unreachable'),
      updateUrl: (_, _) async => updates++,
    );
    expect(await service.accept('a', dashboard), isFalse);
    expect(updates, 0);
  });

  test('production store persists dismissal and migration preserves the connection', () async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final manager = await ConnectionManager.create(prefs);
    addTearDown(manager.dispose);
    final original = SavedConnection(id: 'a', label: 'A', host: 'example.ts.net', port: 443, apiKey: 'key', useHttps: true, dashboardUrl: dashboard.toString());
    await manager.upsertConnection(original);
    await manager.setActiveConnection('a');
    var reconnects = 0;
    final service = productionWebappLinkMigration(manager, probe: (_) async => true, reconnect: (_) async { reconnects++; });
    await service.dismiss('a');
    expect(await productionWebappLinkMigration(manager, probe: (_) async => true).offerFor('a', dashboard), isNull);
    await service.reoffer('a');
    expect(await service.accept('a', dashboard), isTrue);
    expect(manager.getConnections().single.dashboardUrl, candidate.toString());
    expect(manager.getConnections().single.apiKey, 'key');
    expect(reconnects, 1);
  });

  test('existing persistence updates dashboard URL in place preserving credentials', () async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final manager = await ConnectionManager.create(await SharedPreferences.getInstance());
    addTearDown(manager.dispose);
    final original = SavedConnection(id: 'a', label: 'A', host: 'example.ts.net', port: 443, apiKey: 'key', useHttps: true, dashboardUrl: dashboard.toString(), dashboardAuthMode: AuthMode.basicAuth);
    await manager.upsertConnection(original);
    await manager.setDashboardSecrets('a', username: 'user', password: 'pass');
    await manager.upsertConnection(manager.getConnections().single.copyWith(dashboardUrl: candidate.toString()));
    final updated = manager.getConnections().single;
    final secrets = await manager.getDashboardSecrets('a');
    expect(updated.id, 'a');
    expect(updated.apiKey, 'key');
    expect(updated.dashboardAuthMode, AuthMode.basicAuth);
    expect(updated.dashboardUrl, candidate.toString());
    expect(secrets.username, 'user');
    expect(secrets.password, 'pass');
  });
}
