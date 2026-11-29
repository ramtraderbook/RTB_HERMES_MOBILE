import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/bots/ui/profile/profile_rename_sheet.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/theme/app_theme.dart';
import 'package:hermes_android/l10n/app_localizations.dart';

Future<void> _pump(WidgetTester tester, Widget child) {
  return tester.pumpWidget(
    MaterialApp(
      locale: const Locale('en'),
      localizationsDelegates: Strings.localizationsDelegates,
      supportedLocales: Strings.supportedLocales,
      theme: AppTheme.hermesRedDark,
      home: child,
    ),
  );
}

void main() {
  testWidgets('rename waits for confirmation and shows the gateway impact', (
    tester,
  ) async {
    final renamed = <String>[];
    await _pump(
      tester,
      ProfileRenameSheet(
        name: 'nova',
        isDefault: false,
        existing: const {'nova', 'atlas'},
        rename: (next) async => renamed.add(next),
      ),
    );
    expect(
      find.text(
        "This bot's gateway stops for up to 10 s; references are preserved by Hermes.",
      ),
      findsOneWidget,
    );
    expect(renamed, isEmpty);
    await tester.enterText(find.byKey(const ValueKey('f3-rename-next')), 'atlas');
    await tester.tap(find.byKey(const ValueKey('f3-rename-confirm')));
    await tester.pumpAndSettle();
    expect(renamed, isEmpty);
    expect(find.text('A profile with that name already exists.'), findsOneWidget);

    await tester.enterText(find.byKey(const ValueKey('f3-rename-next')), 'Nova');
    await tester.tap(find.byKey(const ValueKey('f3-rename-confirm')));
    await tester.pumpAndSettle();
    expect(renamed, isEmpty);
    expect(find.text('That name is not valid.'), findsOneWidget);

    await tester.enterText(find.byKey(const ValueKey('f3-rename-next')), 'nova-2');
    await tester.tap(find.byKey(const ValueKey('f3-rename-confirm')));
    await tester.pumpAndSettle();
    expect(renamed, ['nova-2']);
  });

  testWidgets('default rename is display-name only and shows server conflicts', (
    tester,
  ) async {
    final renamed = <String>[];
    await _pump(
      tester,
      ProfileRenameSheet(
        name: 'default',
        isDefault: true,
        rename: (next) async {
          renamed.add(next);
          throw const DashboardHttpException(409, body: 'exists');
        },
      ),
    );
    expect(
      find.textContaining('only changes its display name'),
      findsOneWidget,
    );
    await tester.enterText(
      find.byKey(const ValueKey('f3-rename-next')),
      'Hermes General',
    );
    await tester.tap(find.byKey(const ValueKey('f3-rename-confirm')));
    await tester.pumpAndSettle();
    expect(renamed, ['Hermes General']);
    expect(find.text('A profile with that name already exists.'), findsOneWidget);
  });
}
