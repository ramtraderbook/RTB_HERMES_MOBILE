import 'dart:io';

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
  const repair =
      'Add a new connection with the HTTPS address, sign in again, then remove the old one.';
  for (final scenario in [
    ('http://192.168.1.10:9119', 'private', 500),
    ('http://example.com:9119', 'public', 500),
    ('https://example.com:9119', 'unauthorized', 401),
    ('https://example.com:9119', 'unreachable', 0),
    ('https://example.com:9119', 'server error', 500),
    ('http://example.com:9119', 'chat', 500),
  ]) {
    testWidgets('status guidance ${scenario.$2}', (tester) async {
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
        dashboardUrl: scenario.$1,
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
        if (scenario.$3 == 0) throw const SocketException('synthetic');
        return http.Response('{}', scenario.$3);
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
        final section = scenario.$2 == 'chat'
            ? SettingsSection.chat
            : SettingsSection.system;
        await tester.tap(
          find.byKey(ValueKey('settings-category-${section.name}')),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        if (scenario.$2 == 'public' || scenario.$2 == 'private') {
          final expected = scenario.$2 == 'public'
              ? s.transportPublicBlocked
              : s.rtbPrivateHttpRefused;
          final other = scenario.$2 == 'public'
              ? s.rtbPrivateHttpRefused
              : s.transportPublicBlocked;
          expect(find.text('$expected $repair'), findsOneWidget);
          expect(find.textContaining(other), findsNothing);
          expect(find.textContaining(s.sOriginChanged), findsNothing);
          expect(requests, isEmpty);
        } else if (scenario.$2 == 'chat') {
          expect(tester.takeException(), isNull);
          expect(
            find.text('${s.transportPublicBlocked} $repair'),
            findsOneWidget,
          );
          final rowFinder = find.ancestor(
            of: find.text(s.setActiveModelLabel),
            matching: find.byType(ListTile),
          );
          expect(tester.widget<ListTile>(rowFinder).onTap, isNull);
          expect(tester.widget<ListTile>(rowFinder).trailing, isNull);
          await tester.tap(rowFinder);
          await tester.pumpAndSettle();
          expect(find.byType(SettingsScreen), findsOneWidget);
          expect(tester.takeException(), isNull);
          expect(requests, isEmpty);
        } else {
          final expected = switch (scenario.$2) {
            'unauthorized' => s.setDashTokenNote,
            'unreachable' => s.setServerUnreachable,
            _ => s.setStatusCheckError,
          };
          expect(find.text(expected), findsOneWidget);
          expect(requests, isNotEmpty);
        }
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(seconds: 30));
        expect(tester.takeException(), isNull);
      }, () => client);
    });
  }
}
