import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:hermes_android/core/screens/settings_screen.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/settings/settings_sections.dart';
import 'package:hermes_android/core/theme/app_theme.dart';
import 'package:hermes_android/l10n/app_localizations.dart';

void main() {
  for (final address in [
    'http://192.168.1.10:9119',
    'http://example.com:9119',
    'https://example.com:9119',
  ]) {
    testWidgets('status guidance for $address', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final secure = <String, String>{};
      TestWidgetsFlutterBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('plugins.it_nomads.com/flutter_secure_storage'),
            (call) async {
              final args = (call.arguments as Map?) ?? {};
              if (call.method == 'write') secure[args['key']] = args['value'];
              if (call.method == 'read') return secure[args['key']];
              if (call.method == 'readAll') return secure;
              if (call.method == 'delete') secure.remove(args['key']);
              return null;
            },
          );
      final manager = await ConnectionManager.create(
        await SharedPreferences.getInstance(),
      );
      addTearDown(manager.dispose);
      final connection = SavedConnection(
        id: 'restored',
        label: 'Existing',
        host: '127.0.0.1',
        port: 8642,
        apiKey: 'synthetic',
        dashboardAuthMode: AuthMode.sessionToken,
        dashboardUrl: address,
      );
      await manager.upsertConnection(connection);
      await manager.setDashboardSecrets(
        connection.id,
        sessionToken: 'synthetic',
      );
      tester.view.physicalSize = const Size(1280, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final requests = <http.Request>[];
      final client = MockClient((request) async {
        requests.add(request);
        return http.Response('{}', 500);
      });
      await http.runWithClient(() async {
        await tester.pumpWidget(
          MaterialApp(
            locale: const Locale('en'),
            theme: AppTheme.hermesRedDark,
            localizationsDelegates: Strings.localizationsDelegates,
            supportedLocales: Strings.supportedLocales,
            home: SettingsScreen(connection: connection, connManager: manager),
          ),
        );
        await tester.pumpAndSettle();
        final s = Strings.of(tester.element(find.byType(SettingsScreen)));
        await tester.tap(
          find.byKey(
            ValueKey('settings-category-${SettingsSection.system.name}'),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        if (address.startsWith('http:')) {
          expect(find.textContaining('HTTPS'), findsWidgets);
          expect(find.textContaining(s.sOriginChanged), findsOneWidget);
          expect(find.text(s.setStatusCheckError), findsNothing);
          expect(requests, isEmpty);
        } else {
          expect(find.text(s.setStatusCheckError), findsOneWidget);
          expect(requests, isNotEmpty);
        }
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 30));
        expect(tester.takeException(), isNull);
      }, () => client);
    });
  }
}
