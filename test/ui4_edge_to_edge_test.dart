import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/platform/edge_to_edge.dart';
import 'package:hermes_android/core/services/connection_manager.dart';
import 'package:hermes_android/core/widgets/hermes_drawer.dart';
import 'package:hermes_android/core/widgets/hermes_premium_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:hermes_android/core/theme/app_theme.dart';
import 'package:hermes_android/core/widgets/chat/console_composer.dart';
import 'package:hermes_android/l10n/app_localizations.dart';

void main() {
  test('system bars are transparent with theme-appropriate icons', () {
    final light = edgeToEdgeOverlayStyle(Brightness.light);
    final dark = edgeToEdgeOverlayStyle(Brightness.dark);
    expect(light.statusBarColor, Colors.transparent);
    expect(light.systemNavigationBarColor, Colors.transparent);
    expect(light.statusBarIconBrightness, Brightness.dark);
    expect(light.systemNavigationBarIconBrightness, Brightness.dark);
    expect(dark.statusBarColor, Colors.transparent);
    expect(dark.systemNavigationBarColor, Colors.transparent);
    expect(dark.statusBarIconBrightness, Brightness.light);
    expect(dark.systemNavigationBarIconBrightness, Brightness.light);
  });

  testWidgets('drawer content respects both system bar insets', (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    tester.view.padding = const FakeViewPadding(top: 32, bottom: 40);
    tester.view.viewPadding = const FakeViewPadding(top: 32, bottom: 40);
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final manager = await ConnectionManager.create(await SharedPreferences.getInstance());
    final scaffold = GlobalKey<ScaffoldState>();
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.hermesRedDark,
      localizationsDelegates: Strings.localizationsDelegates,
      supportedLocales: Strings.supportedLocales,
      home: Scaffold(key: scaffold, drawer: HermesDrawer(
        connection: null, connManager: manager, current: DrawerSection.home,
      )),
    ));
    scaffold.currentState!.openDrawer();
    await tester.pumpAndSettle();
    final scroll = tester.getRect(find.byKey(const ValueKey('drawer-scroll')));
    expect(scroll.top, greaterThanOrEqualTo(32));
    expect(scroll.bottom, lessThanOrEqualTo(760));
  });

  testWidgets('floating sheet content stays clear of system bars', (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    tester.view.padding = const FakeViewPadding(top: 32, bottom: 40);
    tester.view.viewPadding = const FakeViewPadding(top: 32, bottom: 40);
    addTearDown(tester.view.reset);
    late BuildContext host;
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.hermesRedDark,
      localizationsDelegates: Strings.localizationsDelegates,
      supportedLocales: Strings.supportedLocales,
      home: Scaffold(body: Builder(builder: (context) {
        host = context;
        return const SizedBox();
      })),
    ));
    showHermesFloatingSurface<void>(
      context: host,
      builder: (_) => const SizedBox(key: ValueKey('sheet-content'), height: 600, child: Text('Sheet')),
    );
    await tester.pumpAndSettle();
    final content = tester.getRect(find.byKey(const ValueKey('sheet-content')));
    expect(content.top, greaterThanOrEqualTo(32));
    expect(content.bottom, lessThanOrEqualTo(760));
  });

  testWidgets('composer input remains above the navigation inset', (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    tester.view.padding = const FakeViewPadding(bottom: 40);
    tester.view.viewPadding = const FakeViewPadding(bottom: 40);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPadding);
    addTearDown(tester.view.resetViewPadding);
    final controller = TextEditingController();
    final focus = FocusNode();
    addTearDown(controller.dispose);
    addTearDown(focus.dispose);
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.hermesRedDark,
      localizationsDelegates: Strings.localizationsDelegates,
      supportedLocales: Strings.supportedLocales,
      home: Scaffold(body: Align(
        alignment: Alignment.bottomCenter,
        child: ConsoleComposer(controller: controller, focusNode: focus,
          onSend: (_, _) {}, showBotModeToggle: false),
      )),
    ));
    await tester.pumpAndSettle();
    expect(tester.getBottomLeft(find.byType(TextField).first).dy, lessThanOrEqualTo(760));
  });
}
