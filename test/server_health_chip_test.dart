import 'package:flutter/material.dart';
import 'package:hermes_android/l10n/app_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/widgets/server_health_chip.dart';

void main() {
  testWidgets('health chip opens its health destination', (tester) async {
    await tester.pumpWidget(MaterialApp(localizationsDelegates: Strings.localizationsDelegates, supportedLocales: Strings.supportedLocales, locale: const Locale('en'), home: Builder(builder: (context) => Scaffold(
      body: ServerHealthChip(dashboardReachable: true, onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('Health destination'))))),
    ))));
    await tester.tap(find.byTooltip('Server health'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Health destination'), findsOneWidget);
  });
}
