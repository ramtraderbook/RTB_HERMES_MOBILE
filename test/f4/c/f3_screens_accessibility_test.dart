import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/bots/ui/profile/fresh_profile_wizard.dart';
import 'package:hermes_android/core/bots/ui/profile/profile_rename_sheet.dart';
import 'package:hermes_android/core/bots/ui/profile/profile_delete_flow.dart';
import 'package:hermes_android/core/bots/ui/profile/profile_capability_editor.dart';
import 'package:hermes_android/core/services/bot_profile_client.dart';
import 'package:hermes_android/core/theme/app_theme.dart';
import 'package:hermes_android/l10n/app_localizations.dart';

final class _Gateway implements BotProfileGateway {
  @override
  Future<Map<String, dynamic>> describeBotProfile(String profile) async => {
    'name': profile,
    'skills': [{'name': 'memory', 'enabled': true}],
    'toolsets': [{'name': 'web', 'enabled': false}],
  };
  @override
  Future<Map<String, dynamic>> configureBotProfile(String profile, Map<String, dynamic> changes) async => {};
  @override
  Future<void> patchBotMetadata(String profile, Map<String, dynamic> patch, {Set<String> remove = const {}}) async {}
  @override
  Future<String> duplicateBotProfile(String profile) async => profile;
}

void main() {
  final screens = <String, Widget Function()>{
    'wizard': () => FreshProfileWizard(onSubmit: (_) async => throw StateError('unused')),
    'rename': () => ProfileRenameSheet(name: 'nova', isDefault: false, rename: (_) async {}),
    'delete': () => ProfileDeleteDialog(name: 'nova', isPrincipal: false, export: () async {}, delete: () async {}),
    'capabilities': () => ProfileCapabilityEditor(profile: 'nova', gateway: _Gateway()),
  };
  for (final screen in screens.entries) {
    for (final size in [const Size(320, 640), const Size(640, 320)]) {
      for (final dark in [false, true]) {
        testWidgets('${screen.key} $size ${dark ? 'dark' : 'light'} accessibility', (tester) async {
          tester.view.physicalSize = size;
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          final semantics = tester.ensureSemantics();
          await tester.pumpWidget(MaterialApp(
            locale: const Locale('en'),
            localizationsDelegates: Strings.localizationsDelegates,
            supportedLocales: Strings.supportedLocales,
            theme: dark ? AppTheme.hermesRedDark : AppTheme.hermesRedLight,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(2)),
              child: child!,
            ),
            home: Scaffold(body: screen.value()),
          ));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
          await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
          semantics.dispose();
        });
      }
    }
  }
}
