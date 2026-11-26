import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:hermes_android/core/models/capability_matrix.dart';
import 'package:hermes_android/core/models/connection.dart';
import 'package:hermes_android/core/services/diagnostic_bundle_service.dart';
import 'package:hermes_android/core/services/cache_settings.dart';
import 'package:hermes_android/core/services/cold_start_store.dart';
import 'package:hermes_android/core/screens/cache_settings_screen.dart';
import 'package:hermes_android/core/theme/app_theme.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import '../../cs1215_cold_start_store_test.dart' show MemoryColdStartStorage;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<void> save(ColdStartStore store, String server, String profile, String id) => store.saveTail(
    connectionId: server, profile: profile, storedSessionId: id,
    routeSessionId: id, aliases: {id}, newestFirst: [{'text': id}],
  );

  // S10: the cache is stored per server/profile and deletion is under the
  // owner's control; the Settings action clears the whole local cache.
  testWidgets('settings clear (owner action) removes the local chat cache', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final settings = CacheSettings(await SharedPreferences.getInstance());
    final store = ColdStartStore(storage: MemoryColdStartStorage(), settings: settings);
    await save(store, 'server-a', 'profile-a', 'chat-a');
    await save(store, 'server-b', 'profile-b', 'chat-b');
    expect(await store.loadTails(), hasLength(2));
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: Strings.localizationsDelegates,
      supportedLocales: Strings.supportedLocales,
      theme: AppTheme.hermesRedLight,
      home: CacheSettingsScreen(store: store, settings: settings),
    ));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('cache-clear')));
    await tester.tap(find.byKey(const ValueKey('cache-clear')));
    await tester.pumpAndSettle();
    expect(await store.loadTails(), isEmpty);
  });

  test('settings limit bounds stored chat tails', () async {
    SharedPreferences.setMockInitialValues({});
    final settings = CacheSettings(await SharedPreferences.getInstance());
    await settings.setMaxChats(10);
    final store = ColdStartStore(storage: MemoryColdStartStorage(), settings: settings);
    for (var i = 0; i < 11; i++) {
      await save(store, 'server-a', 'profile-a', 'chat-$i');
    }
    final tails = await store.loadTails();
    expect(tails, hasLength(10));
    expect(tails.map((tail) => tail.storedSessionId), isNot(contains('chat-0')));
    expect(tails.first.storedSessionId, 'chat-10');
  });

  test('diagnostic connection snapshot excludes private connection data', () {
    final connection = SavedConnection(
      id: 'connection',
      label: 'private-host.example',
      host: '100.101.102.103',
      port: 8642,
      apiKey: 'private-api-key',
      dashboardUrl: 'https://user:private-password@private-host.example/?token=private-token',
    );
    final bundle = DiagnosticBundleService().build(DiagnosticBundleInput(
      appVersion: '1.2.3',
      buildNumber: 1,
      flavor: DiagnosticFlavor.qa,
      androidApi: 35,
      formFactor: DiagnosticFormFactor.phone,
      connections: [DiagnosticConnectionSnapshot.fromConnection(
        ordinal: 1,
        connection: connection,
        matrix: const CapabilityMatrix(),
      )],
    ));
    for (final secret in ['private-password', 'private-token', 'private-api-key', '100.101.102.103', 'private-host.example']) {
      expect(bundle.preview, isNot(contains(secret)));
    }
    expect(bundle.toJson()['app']['version'], '1.2.3');
  });
}
