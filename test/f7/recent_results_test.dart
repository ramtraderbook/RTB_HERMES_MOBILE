import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/models/cron_job.dart';
import 'package:hermes_android/core/screens/recent_results_screen.dart';
import 'package:hermes_android/l10n/app_localizations.dart';

CronJob job(String name, String? time, String status) => CronJob.fromJson({
  'id': name, 'name': name, 'profile': 'owner',
  'last_run_at': time, 'last_status': status,
});

Widget screen(Future<List<CronJob>> Function() load) => MaterialApp(
  localizationsDelegates: Strings.localizationsDelegates,
  supportedLocales: Strings.supportedLocales,
  home: RecentResultsScreen(loadJobs: load, onOpenJob: (_) {}),
);

void main() {
  testWidgets('orders runs and excludes jobs never run', (tester) async {
    await tester.pumpWidget(screen(() async => [
      job('older', '2024-01-01T00:00:00Z', 'ok'),
      job('never', null, ''),
      job('newer', '2025-01-01T00:00:00Z', 'error'),
    ]));
    await tester.pumpAndSettle();
    expect(find.text('never'), findsNothing);
    expect(tester.getTopLeft(find.text('newer')).dy, lessThan(tester.getTopLeft(find.text('older')).dy));
    expect(find.textContaining('owner'), findsWidgets);
    expect(find.byIcon(Icons.error_outline), findsOneWidget);
    expect(find.byIcon(Icons.check_circle_outline), findsOneWidget);
  });

  CronJob jobWithExecution(String name, String status, String? delivery) =>
      CronJob.fromJson({
        'id': name,
        'name': name,
        'profile': 'owner',
        'last_run_at': '2025-01-01T00:00:00Z',
        'last_status': 'ok',
        'latest_execution': {
          'id': 'exec-$name',
          'status': status,
          'delivery_outcome': ?delivery,
        },
      });

  testWidgets('shows the server delivery verdict when present', (tester) async {
    await tester.pumpWidget(screen(() async => [
      jobWithExecution('sent', 'completed', 'delivered'),
      jobWithExecution('lost', 'completed', 'failed'),
      jobWithExecution('quiet', 'completed', 'suppressed'),
    ]));
    await tester.pumpAndSettle();
    expect(find.textContaining('delivered'), findsOneWidget);
    expect(find.textContaining('delivery failed'), findsOneWidget);
    expect(find.textContaining('unconfirmed'), findsOneWidget);
    expect(find.byIcon(Icons.error_outline), findsOneWidget);
    expect(find.byIcon(Icons.check_circle_outline), findsNWidgets(2));
  });

  testWidgets('a legacy execution shows no delivery verdict', (tester) async {
    await tester.pumpWidget(
      screen(() async => [jobWithExecution('legacy', 'completed', null)]),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('delivered'), findsNothing);
    expect(find.textContaining('unconfirmed'), findsNothing);
    expect(find.byIcon(Icons.check_circle_outline), findsOneWidget);
  });

  testWidgets('shows empty state', (tester) async {
    await tester.pumpWidget(screen(() async => []));
    await tester.pumpAndSettle();
    expect(find.text('No recent results'), findsOneWidget);
  });

  testWidgets('retries failed loading', (tester) async {
    var calls = 0;
    await tester.pumpWidget(screen(() async {
      if (calls++ == 0) throw Exception('offline');
      return [job('recovered', '2025-01-01T00:00:00Z', 'ok')];
    }));
    await tester.pumpAndSettle();
    expect(find.text('Could not load recent results'), findsOneWidget);
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.text('recovered'), findsOneWidget);
  });

  test('run times: 0, non-finite and out of range are not times; seconds and ms both work', () {
    expect(cronRunTime(0), isNull);
    expect(cronRunTime('0'), isNull);
    expect(cronRunTime(double.nan), isNull);
    expect(cronRunTime('Infinity'), isNull);
    expect(cronRunTime(1e20), isNull);
    expect(cronRunTime(1735689600), DateTime.utc(2025, 1, 1));
    expect(cronRunTime(1735689600000), DateTime.utc(2025, 1, 1));
  });

  testWidgets('cancelled and delivery_failed are not shown as succeeded; rows open the job', (tester) async {
    CronJob? opened;
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: Strings.localizationsDelegates,
      supportedLocales: Strings.supportedLocales,
      home: RecentResultsScreen(
        loadJobs: () async => [
          job('cancelled-run', '2025-01-03T00:00:00Z', 'cancelled'),
          job('delivery', '2025-01-02T00:00:00Z', 'delivery_failed'),
        ],
        onOpenJob: (j) => opened = j,
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.check_circle_outline), findsNothing);
    expect(find.byIcon(Icons.error_outline), findsOneWidget);
    expect(find.byIcon(Icons.remove_circle_outline), findsOneWidget);
    await tester.tap(find.text('delivery'));
    expect(opened?.id, 'delivery');
  });
}
