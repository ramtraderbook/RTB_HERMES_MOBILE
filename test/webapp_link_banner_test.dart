import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/services/webapp_link_migration.dart';
import 'package:hermes_android/core/widgets/webapp_link_banner.dart';
import 'package:hermes_android/l10n/app_localizations.dart';

class Store implements WebappDismissalStore {
  bool dismissed = false;
  @override
  Future<bool> isDismissed(String id) async => dismissed;
  @override
  Future<void> setDismissed(String id, bool value) async => dismissed = value;
}

class RetainedMigration extends WebappLinkMigration {
  RetainedMigration() : super(store: Store(), probe: (_) async => true, updateUrl: (_, _) async {});
  @override
  bool get restartRequired => true;
}

void main() {
  final connection = SavedConnection(id: 'a', label: 'A', host: 'example.com', port: 443, apiKey: '', useHttps: true, dashboardUrl: 'https://example.com');
  Future<void> pump(WidgetTester tester, WebappLinkMigration migration, {SavedConnection? conn, bool settings = false}) async {
    await tester.pumpWidget(MaterialApp(locale: const Locale('es'), localizationsDelegates: Strings.localizationsDelegates, supportedLocales: Strings.supportedLocales, home: Scaffold(body: WebappLinkBanner(connection: conn ?? connection, migration: migration, settings: settings))));
    await tester.pumpAndSettle();
  }
  testWidgets('offer, semantics, success and dismissal persistence', (tester) async {
    final store = Store();
    var updates = 0;
    final service = WebappLinkMigration(store: store, probe: (_) async => true, updateUrl: (_, _) async => updates++);
    final semantics = tester.ensureSemantics();
    await pump(tester, service);
    expect(find.text('Hermes cambió de link. ¿Pasar al link nuevo?'), findsOneWidget);
    expect(find.bySemanticsLabel('Pasar al link nuevo'), findsWidgets);
    await tester.tap(find.text('Pasar al link nuevo'));
    await tester.pumpAndSettle();
    expect(updates, 1);
    expect(find.text('Listo: ya usás el link nuevo'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await pump(tester, service);
    await tester.tap(find.text('Ahora no'));
    await tester.pumpAndSettle();
    expect(store.dismissed, isTrue);
    await pump(tester, service);
    expect(find.text('Hermes cambió de link. ¿Pasar al link nuevo?'), findsNothing);
    semantics.dispose();
  });
  testWidgets('success includes restart hint when a chat remains retained', (tester) async {
    await pump(tester, RetainedMigration());
    await tester.tap(find.text('Pasar al link nuevo'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Listo: ya usás el link nuevo'), findsOneWidget);
    expect(find.textContaining('Cerrá y volvé a abrir la app para terminar el cambio'), findsOneWidget);
  });
  testWidgets('failed acceptance retains URL', (tester) async {
    var healthy = true;
    var updates = 0;
    final service = WebappLinkMigration(store: Store(), probe: (_) async => healthy, updateUrl: (_, _) async => updates++);
    await pump(tester, service);
    healthy = false;
    await tester.tap(find.text('Pasar al link nuevo'));
    await tester.pumpAndSettle();
    expect(updates, 0);
    expect(connection.dashboardUrl, 'https://example.com');
    expect(find.text('No se pudo conectar al link nuevo; seguís con el anterior'), findsOneWidget);
  });
  for (final (reason, message) in [
    (WebappLinkResult.wrongCredentials, 'El link nuevo rechazó el usuario o la contraseña; seguís con el anterior'),
    (WebappLinkResult.privateLaunch, 'El link nuevo requiere abrir Hermes desde el servidor; seguís con el anterior'),
    (WebappLinkResult.network, 'No se pudo llegar al link nuevo. Revisá la conexión de red; seguís con el anterior'),
    (WebappLinkResult.unknown, 'No se pudo conectar al link nuevo; seguís con el anterior'),
  ]) {
    testWidgets('banner and settings explain ${reason.name} without updating URL', (tester) async {
      var updates = 0;
      for (final settings in [false, true]) {
        final store = Store()..dismissed = settings;
        final service = WebappLinkMigration(
          store: store,
          probe: (_) async => true,
          verify: (_, _) async => reason,
          updateUrl: (_, _) async => updates++,
        );
        await pump(tester, service, settings: settings);
        final action = settings ? 'Pasar al link nuevo de Hermes' : 'Pasar al link nuevo';
        await tester.tap(find.text(action));
        await tester.pumpAndSettle();
        expect(find.text(message), findsOneWidget);
        expect(find.text(action), findsOneWidget);
        expect(updates, 0);
        expect(connection.dashboardUrl, 'https://example.com');
        await tester.pumpWidget(const SizedBox.shrink());
      }
    });
  }
  testWidgets('unsupported link hides banner and settings entry', (tester) async {
    final service = WebappLinkMigration(store: Store(), probe: (_) async => true, updateUrl: (_, _) async {});
    final unsupported = connection.copyWith(dashboardUrl: 'https://example.com:8443');
    await pump(tester, service, conn: unsupported);
    expect(find.text('Hermes cambió de link. ¿Pasar al link nuevo?'), findsNothing);
    await pump(tester, service, conn: unsupported, settings: true);
    expect(find.text('Pasar al link nuevo de Hermes'), findsNothing);
    await pump(tester, service, settings: true);
    expect(find.text('Pasar al link nuevo de Hermes'), findsOneWidget);
  });
}
