import 'dart:async';
import 'package:flutter/material.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/screens/server_health_screen.dart';
import 'package:hermes_android/core/services/server_health_service.dart';
import 'package:hermes_android/core/services/connection_status.dart';

class FakeRelay extends ChangeNotifier implements ConnectionLinkSource, RelayCloseLinkSource {
  @override Listenable get linkListenable => this;
  @override bool get isConnected => false;
  @override bool get isClosed => false;
  @override bool get linkAuthRejected => false;
  @override DateTime? get linkReconnectAt => DateTime(2030);
  @override int get linkReconnectAttempt => 1;
  @override bool get linkParked => false;
  @override int? get linkRelayCloseCode => 4513;
}

void main() {
  testWidgets('opening waits for manual bridge refresh and shows aggregate breakdown', (tester) async {
    var bridgeCalls = 0;
    final service = ServerHealthService(
      dashboardRead: () async => {'gateway_state': 'running'},
      bridgeRead: () async { bridgeCalls++; return {
        'outbox': {'pending': 1},
        'outbox_all': {'pending': 3, 'failed': 1},
        'outbox_by_profile': {'owner': {'pending': 1, 'failed': 0}, 'bot': {'pending': 2, 'failed': 1}},
      }; },
    );
    await tester.pumpWidget(MaterialApp(localizationsDelegates: Strings.localizationsDelegates, supportedLocales: Strings.supportedLocales, locale: const Locale('en'), home: ServerHealthScreen(service: service)));
    await tester.pump();
    expect(bridgeCalls, 0);
    await tester.scrollUntilVisible(find.text('Tap refresh to check the memory bridge'), 250);
    expect(find.text('Tap refresh to check the memory bridge'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.refresh));
    await tester.pump();
    expect(bridgeCalls, 1);
    await tester.scrollUntilVisible(find.text('Pending: 3'), 250);
    expect(find.text('All profiles'), findsOneWidget);
    expect(find.text('Pending: 3'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('bot'), 250);
    expect(find.text('bot'), findsOneWidget);
    expect(find.text('Pending: 2 · Failed: 1 · Leased: Unknown'), findsOneWidget);
  });

  testWidgets('shows dashboard, gateway, platform and bridge queue', (tester) async {
    final service = ServerHealthService(
      dashboardRead: () async => {'gateway_running': false, 'gateway_state': 'stopped', 'gateway_platforms': {'telegram': {'state': 'connected'}}},
      bridgeRead: () async => {'store': 'available', 'outbox': {'pending': 2, 'failed': 1}},
    );
    await tester.pumpWidget(MaterialApp(localizationsDelegates: Strings.localizationsDelegates, supportedLocales: Strings.supportedLocales, locale: const Locale('en'), home: ServerHealthScreen(service: service)));
    await tester.pump();
    expect(find.text('Dashboard'), findsOneWidget);
    expect(find.text('stopped'), findsOneWidget);
    expect(find.text('telegram: connected'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.refresh));
    await tester.pump();
    await tester.drag(find.byType(ListView), const Offset(0, -400));
    await tester.pump();
    expect(find.text('Pending: 2'), findsOneWidget);
    expect(find.text('Current profile'), findsOneWidget);
  });

  testWidgets('shows bridge failure and Engram availability', (tester) async {
    final service = ServerHealthService(
      dashboardRead: () async => {},
      bridgeRead: () async => {'store': 'available', 'failure_history': [
        {'failure_history': [{'class': 'ValueError', 'message': 'connection\u0000 refused', 'time': '2026-01-02T03:04:05Z'}]}
      ]},
    );
    await tester.pumpWidget(MaterialApp(localizationsDelegates: Strings.localizationsDelegates, supportedLocales: Strings.supportedLocales, locale: const Locale('en'), home: ServerHealthScreen(service: service)));
    await tester.pump();
    await tester.tap(find.byIcon(Icons.refresh));
    await tester.pump();
    await tester.drag(find.byType(ListView), const Offset(0, -900));
    await tester.pump();
    expect(find.textContaining('Engram: Reachable'), findsOneWidget);
    expect(find.textContaining('ValueError'), findsOneWidget);
    expect(find.textContaining('connection refused'), findsOneWidget);
    expect(find.textContaining('2026-01-02'), findsOneWidget);
  });

  testWidgets('shows relay 4513 state', (tester) async {
    final registry = ConnectionStatusRegistry.instance;
    final relay = FakeRelay();
    registry.bind('health-test', relay);
    final service = ServerHealthService(dashboardRead: () async => {}, bridgeRead: () async => null);
    await tester.pumpWidget(MaterialApp(localizationsDelegates: Strings.localizationsDelegates, supportedLocales: Strings.supportedLocales, locale: const Locale('en'), home: ServerHealthScreen(service: service, connectionId: 'health-test')));
    await tester.pump();
    expect(find.text('Gateway unavailable (4513)'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    registry.reset();
    relay.dispose();
  });

  testWidgets('timer cannot supersede a manual bridge refresh', (tester) async {
    var bridgeCalls = 0;
    final pending = Completer<Map<String, dynamic>?>();
    final service = ServerHealthService(
      dashboardRead: () async => {'gateway_state': 'running'},
      bridgeRead: () { bridgeCalls++; return pending.future; },
    );
    await tester.pumpWidget(MaterialApp(localizationsDelegates: Strings.localizationsDelegates, supportedLocales: Strings.supportedLocales, locale: const Locale('en'), home: ServerHealthScreen(service: service)));
    await tester.pump();
    await tester.tap(find.byIcon(Icons.refresh));
    await tester.pump();
    await tester.pump(const Duration(seconds: 15));
    expect(bridgeCalls, 1);
    pending.complete({'outbox': {'pending': 7}});
    await tester.pump();
    await tester.pump();
    await tester.drag(find.byType(ListView), const Offset(0, -400));
    await tester.pump();
    expect(find.text('Pending: 7'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('manual refresh shares an in-flight timed dashboard read', (tester) async {
    var dashboardCalls = 0;
    var bridgeCalls = 0;
    final pending = Completer<Map<String, dynamic>?>();
    final service = ServerHealthService(
      dashboardRead: () { dashboardCalls++; return dashboardCalls == 1 ? Future.value({'gateway_state': 'running'}) : pending.future; },
      bridgeRead: () async { bridgeCalls++; return {'outbox': {'pending': bridgeCalls}}; },
    );
    await tester.pumpWidget(MaterialApp(localizationsDelegates: Strings.localizationsDelegates, supportedLocales: Strings.supportedLocales, locale: const Locale('en'), home: ServerHealthScreen(service: service)));
    await tester.pump();
    await tester.pump(const Duration(seconds: 15));
    await tester.tap(find.byIcon(Icons.refresh));
    await tester.pump();
    expect(dashboardCalls, 2);
    expect(bridgeCalls, 1);
    pending.complete({'gateway_state': 'stopped'});
    await tester.pump();
    await tester.pump();
    expect(find.text('stopped'), findsOneWidget);
    await tester.drag(find.byType(ListView), const Offset(0, -400));
    await tester.pump();
    expect(find.text('Pending: 1'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('refreshes dashboard only on timer and stops on disposal', (tester) async {
    var dashboardCalls = 0;
    var bridgeCalls = 0;
    final service = ServerHealthService(
      dashboardRead: () async { dashboardCalls++; return {}; },
      bridgeRead: () async { bridgeCalls++; return {}; },
    );
    await tester.pumpWidget(MaterialApp(localizationsDelegates: Strings.localizationsDelegates, supportedLocales: Strings.supportedLocales, locale: const Locale('en'), home: ServerHealthScreen(service: service)));
    await tester.pump();
    expect(dashboardCalls, 1);
    expect(bridgeCalls, 0);
    await tester.pump(const Duration(seconds: 15));
    await tester.pump();
    expect(dashboardCalls, 2);
    expect(bridgeCalls, 0);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 30));
    expect(dashboardCalls, 2);
    expect(bridgeCalls, 0);
  });

  testWidgets('pauses in background and refreshes once on resume', (tester) async {
    var dashboardCalls = 0;
    var bridgeCalls = 0;
    final service = ServerHealthService(
      dashboardRead: () async { dashboardCalls++; return {}; },
      bridgeRead: () async { bridgeCalls++; return {}; },
    );
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpWidget(MaterialApp(localizationsDelegates: Strings.localizationsDelegates, supportedLocales: Strings.supportedLocales, locale: const Locale('en'), home: ServerHealthScreen(service: service)));
    await tester.pump();
    expect(dashboardCalls, 1);
    expect(bridgeCalls, 0);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump(const Duration(seconds: 45));
    expect(dashboardCalls, 1);
    expect(bridgeCalls, 0);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(dashboardCalls, 2);
    expect(bridgeCalls, 0);
    await tester.pump(const Duration(seconds: 15));
    await tester.pump();
    expect(dashboardCalls, 3);
    expect(bridgeCalls, 0);
    await tester.pumpWidget(const SizedBox());
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump(const Duration(seconds: 30));
    expect(dashboardCalls, 3);
    expect(bridgeCalls, 0);
  });

  testWidgets('never displays unrecognized server state text', (tester) async {
    final service = ServerHealthService(
      dashboardRead: () async => {'gateway_state': 'password=secret-value', 'gateway_platforms': {'telegram': {'state': 'token=secret-value'}}},
      bridgeRead: () async => null,
    );
    await tester.pumpWidget(MaterialApp(localizationsDelegates: Strings.localizationsDelegates, supportedLocales: Strings.supportedLocales, locale: const Locale('en'), home: ServerHealthScreen(service: service)));
    await tester.pump();
    expect(find.textContaining('secret-value'), findsNothing);
  });
}
