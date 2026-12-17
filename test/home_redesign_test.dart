import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/home/board/home_board_data.dart';
import 'package:hermes_android/core/home/board/home_board_kit.dart';
import 'package:hermes_android/core/home/board/home_board_model.dart';
import 'package:hermes_android/core/home/board/home_board_store.dart';
import 'package:hermes_android/core/home/board/home_board_view.dart';
import 'package:hermes_android/core/home/home_feed_cache.dart';
import 'package:hermes_android/core/models/cron_job.dart';
import 'package:hermes_android/core/models/hosted_groups.dart';
import 'package:hermes_android/core/models/mission_control.dart';
import 'package:hermes_android/core/screens/home_dashboard_screen.dart';
import 'package:hermes_android/core/services/bot_roster_store.dart';
import 'package:hermes_android/core/services/mission_snapshot_cache.dart';
import 'package:hermes_android/core/services/webapp_link_migration.dart';
import 'package:hermes_android/core/theme/look_feel.dart';
import 'package:hermes_android/core/theme/theme_contrast.dart';
import 'package:hermes_android/core/widgets/frosted_backdrop.dart';
import 'package:hermes_android/core/widgets/instance_status_panel.dart';
import 'package:hermes_android/l10n/app_localizations.dart';

import 'support/a11y_main_screen_harness.dart';
import 'support/spec070_fixtures.dart';

final _now = DateTime(2026, 10, 6, 9);
const _connection = ValueKey('home-connection-status');
const _attention = ValueKey('home-section-now');
const _bots = ValueKey('home-section-team');
const _routines = ValueKey('home-section-cron');
const _actions = ValueKey('home-quick-actions');

Future<void> _pump(
  WidgetTester tester, {
  bool approval = false,
  bool amoled = false,
  bool offered = false,
  double scale = 1,
  HomeBoardLayout? arranged,
}) async {
  useA11yPhoneView(tester);
  final manager = await createA11yManager();
  final connection = a11yConnection.copyWith(
    dashboardUrl: offered
        ? 'https://hermes.example.test'
        : 'http://127.0.0.2:8642',
  );
  await manager.upsertConnection(connection);
  await manager.setActiveConnection(connection.id);
  if (amoled) {
    await manager.prefs.setString(LookFeelPrefs.darkBackgroundKey, 'amoled');
  }
  if (arranged != null) {
    await HomeBoardStore(manager.prefs).save(connection.id, 'default', arranged);
  }
  final roster = BotRosterRegistry()
    ..publish(connection.id, connection.label, spec070Profiles());
  final mission = MissionSnapshotCache();
  if (approval) {
    mission.write(
      connection,
      MissionBackendSnapshot(
        loadedAt: _now,
        hostedGroupsCapability: MissionCapabilityState.available,
        hostedGroups: HostedGroupsSnapshot(
          capabilities: spec070Capabilities(),
          rooms: [spec070Room()],
          logs: [spec070LogPage('groups_log_page1')],
          driverStatuses: {'room-devs': spec070DriverStatus()},
          driverReadAt: {'room-devs': _now},
        ),
      ),
    );
  }
  CronJob job(String id, String name, int hours) => CronJob.fromJson({
    'id': id,
    'name': name,
    'next_run_at': _now.add(Duration(hours: hours)).toIso8601String(),
  });
  await tester.pumpWidget(
    MaterialApp(
      locale: const Locale('en'),
      theme: LookFeel.themeData(
        LookFeelPrefs.read(manager.prefs),
        Brightness.dark,
      ),
      localizationsDelegates: Strings.localizationsDelegates,
      supportedLocales: Strings.supportedLocales,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(scale),
          disableAnimations: true,
          alwaysUse24HourFormat: true,
        ),
        child: child!,
      ),
      home: HomeDashboardScreen(
        connManager: manager,
        clientFactory: (_) => A11yApiClient(sessions: [a11ySession()]),
        dashboardAuthProbe: (_) async => DashboardAuthCheck.ok,
        webappMigrationOverride: productionWebappLinkMigration(
          manager,
          probe: (_) async => true,
        ),
        rosterRegistryOverride: roster,
        missionSnapshotCacheOverride: mission,
        clockOverride: () => _now,
        feedCacheOverride: HomeFeedCache(),
        cronJobsLoader: (_, _) async => [
          job('later', 'Afternoon report', 4),
          job('soon', 'Morning report', 1),
        ],
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 600));
}

Future<void> _unmount(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump();
}

void main() {
  setUp(installA11yPlatformMocks);
  tearDown(clearA11yPlatformMocks);

  testWidgets('status, attention, bots, routines and shortcuts follow visual order', (tester) async {
    final semantics = tester.ensureSemantics();
    try {
      await _pump(tester);
      final sections = [_connection, _attention, _bots, _routines, _actions];
      final tops = [for (final key in sections) tester.getTopLeft(find.byKey(key)).dy];
      expect(tops, orderedEquals([...tops]..sort()));
      expect(tops.toSet(), hasLength(sections.length));
      expect(find.byKey(const ValueKey('home-now-calm')), findsOneWidget);
      expect(find.text('online · Default'), findsOneWidget);
      expect(find.text('10:00'), findsOneWidget);
      expect(tester.getTopLeft(find.text('Morning report')).dy, lessThan(tester.getTopLeft(find.text('Afternoon report')).dy));
      for (final (key, label) in [(_attention, 'Now'), (_bots, 'Active bots'), (_routines, 'Upcoming routines')]) {
        final heading = find.descendant(of: find.byKey(key), matching: find.text(label));
        await Scrollable.ensureVisible(tester.element(heading), alignment: 0.1);
        await tester.pump();
        expect(tester.getSemantics(heading).label, label);
      }
      await Scrollable.ensureVisible(tester.element(find.byKey(_actions)), alignment: 0.1);
      await tester.pump();
      expect(find.bySemanticsLabel('Dictation'), findsWidgets);
    } finally {
      semantics.dispose();
      await _unmount(tester);
    }
  });

  testWidgets('pending approval displaces the calm line and stays actionable', (tester) async {
    try {
      await _pump(tester, approval: true);
      final attention = find.byKey(_attention);
      expect(find.byKey(const ValueKey('home-now-calm')), findsNothing);
      expect(find.descendant(of: attention, matching: find.text('Allow')), findsOneWidget);
      expect(tester.getTopLeft(attention).dy, lessThan(tester.getTopLeft(find.byKey(_bots)).dy));
    } finally {
      await _unmount(tester);
    }
  });

  testWidgets('the offered migration banner precedes attention and dismisses', (tester) async {
    try {
      await _pump(tester, offered: true);
      final offer = find.text('Hermes has a new link. Switch to it?');
      expect(offer, findsOneWidget);
      expect(tester.getTopLeft(offer).dy, lessThan(tester.getTopLeft(find.byKey(_attention)).dy));
      final s = Strings.of(tester.element(offer));
      await tester.tap(find.text(s.webappLinkDismiss));
      await tester.pump();
      expect(offer, findsNothing);
      expect(find.byKey(_attention), findsOneWidget);
    } finally {
      await _unmount(tester);
    }
  });

  testWidgets('AMOLED at 200 percent fits status, attention and shortcuts', (tester) async {
    try {
      await _pump(tester, amoled: true, scale: 2, approval: true);
      final actions = find.byKey(_actions);
      final theme = Theme.of(tester.element(actions));
      expect(theme.scaffoldBackgroundColor, Colors.black);
      final heading = find.text('Upcoming routines');
      final palette = HomePalette.ofContext(tester.element(heading));
      final card = tester.widget<Card>(find.ancestor(of: heading, matching: find.byType(Card)));
      final surface = card.color ?? theme.cardTheme.color!;
      expect(surface, Colors.black);
      for (final ink in [palette.text, palette.textMuted]) {
        expect(ThemeContrast.ratio(ink, surface), greaterThanOrEqualTo(4.5));
      }
      final primary = theme.filledButtonTheme.style!;
      expect(
        ThemeContrast.ratio(
          primary.foregroundColor!.resolve({})!,
          primary.backgroundColor!.resolve({})!,
        ),
        greaterThanOrEqualTo(4.5),
      );
      await Scrollable.ensureVisible(tester.element(actions), alignment: 0.1);
      await tester.pump();
      expect(find.descendant(of: actions, matching: find.text('Dictation')).hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    } finally {
      await _unmount(tester);
    }
  });

  testWidgets('edit-mode wiggle stops in background or on battery saver', (
    tester,
  ) async {
    final tile = find.byKey(const ValueKey('home-tile-now-now'));
    double tilt() => tester.widget<Transform>(
      find.descendant(of: tile, matching: find.byType(Transform)).first,
    ).transform.entry(0, 1);
    try {
      await tester.pumpWidget(a11yHost(
        Scaffold(
          body: HomeBoardView(
            initiallyEditing: true,
            layout: HomeBoardLayout(const [
              HomeWidgetInstance(id: 'now', kind: HomeWidgetKind.now, size: HomeWidgetSize.wide),
            ]),
            data: HomeBoardData(now: _now),
            actions: HomeBoardActions(
              answer: (_, {required allow}) async {},
              viewApproval: (_) {},
              openChat: (_) {},
              openRoom: (_) {},
              openBot: (_) {},
              openAutomation: (_) {},
              openServer: () {},
              openSessions: () {},
            ),
            onChanged: (_) {},
            newId: () => 'new',
            clock: () => _now,
          ),
        ),
        textScale: 1,
      ));
      await tester.pump(const Duration(milliseconds: 100));
      expect(tilt(), isNot(0));

      FrostedBackdropPolicy.reducedPerformance.value = true;
      await tester.pump(const Duration(milliseconds: 100));
      expect(tilt(), 0, reason: 'Battery saver levels the edit tiles.');
      expect(tester.binding.transientCallbackCount, 0);

      FrostedBackdropPolicy.reducedPerformance.value = false;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(tilt(), isNot(0));

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump(const Duration(milliseconds: 100));
      expect(tilt(), 0);
      expect(tester.binding.transientCallbackCount, 0);

      FrostedBackdropPolicy.reducedPerformance.value = true;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump(const Duration(milliseconds: 100));
      expect(tilt(), 0);
      expect(tester.binding.transientCallbackCount, 0);

      FrostedBackdropPolicy.reducedPerformance.value = false;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(tilt(), isNot(0));

      tester.state<HomeBoardViewState>(find.byType(HomeBoardView)).setEditing(false);
      await tester.pumpAndSettle();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(tester.binding.transientCallbackCount, 0);
    } finally {
      await _unmount(tester);
      FrostedBackdropPolicy.reducedPerformance.value = false;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
    }
  });

  testWidgets('a saved arrangement keeps its order and omitted widgets', (tester) async {
    try {
      await _pump(tester, arranged: HomeBoardLayout(const [
        HomeWidgetInstance(id: 'cron', kind: HomeWidgetKind.cron, size: HomeWidgetSize.wide),
        HomeWidgetInstance(id: 'now', kind: HomeWidgetKind.now, size: HomeWidgetSize.wide),
      ]));
      final cron = find.byKey(const ValueKey('home-tile-cron-cron'));
      final now = find.byKey(const ValueKey('home-tile-now-now'));
      expect(tester.getTopLeft(cron).dy, lessThan(tester.getTopLeft(now).dy));
      expect(find.text('Active bots'), findsNothing);
      expect(find.text('Quick actions'), findsNothing);
    } finally {
      await _unmount(tester);
    }
  });
}
