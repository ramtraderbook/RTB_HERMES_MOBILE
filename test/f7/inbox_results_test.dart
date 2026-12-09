import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/models/inbox_item.dart';
import 'package:hermes_android/core/screens/recent_results_screen.dart';
import 'package:hermes_android/l10n/app_localizations.dart';

void main() {
  testWidgets('inbox item shows unread and marks read when opened', (tester) async {
    final calls = <String>[];
    final item = InboxItem.fromJson({
      'session_id': 'session-1', 'job_id': 'job-1', 'job_name': 'Daily',
      'delivered_at': 1735689600, 'preview': 'Result text',
      'unread': true, 'running': false,
    });
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: Strings.localizationsDelegates,
      supportedLocales: Strings.supportedLocales,
      home: RecentResultsScreen(
        loadJobs: () async => [], onOpenJob: (_) {},
        loadInbox: () async => [item],
        onOpenInbox: (item) async { calls.add(item.sessionId); },
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Daily'), findsOneWidget);
    expect(find.textContaining('Result text'), findsOneWidget);
    expect(find.byKey(const ValueKey('inbox-unread-session-1')), findsOneWidget);
    await tester.tap(find.text('Daily'));
    await tester.pumpAndSettle();
    expect(calls, ['session-1']);
  });
}
