import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/bots/ui/room/room_gateway.dart';
import 'package:hermes_android/core/bots/ui/room/room_prefs.dart';
import 'package:hermes_android/core/bots/ui/room/room_screen.dart';
import 'package:hermes_android/core/bots/ui/room/room_sheets.dart';
import 'package:hermes_android/core/models/hosted_groups.dart';
import 'package:hermes_android/core/theme/app_theme.dart';
import 'package:hermes_android/l10n/app_localizations.dart';

import 'bots/room/room_fixtures.dart';

HostedGroupRoom _stateRoom(Object? context) {
  final room = buildRoom(members: [memberJson('m-ada', 'ada', displayName: 'Ada')]);
  return HostedGroupRoom.fromJson(room.toJsonForTest(), stateContext: context);
}

void main() {
  testWidgets('reads purpose, notes and lead without exposing team writes', (tester) async {
    await _open(tester, _stateRoom({
      'purpose': 'Ship',
      'notes': 'Rules',
      'routing': 'lead',
      'lead_member_id': 'm-ada',
    }));
    expect(find.text('Ship'), findsOneWidget);
    expect(find.text('Rules'), findsOneWidget);
    expect(find.text('Lead: Ada'), findsOneWidget);
    expect(find.byType(TextField), findsOneWidget);
    expect(tester.widget<TextField>(find.byType(TextField)).enabled, false);
    expect(find.byKey(const ValueKey('room-team-save')), findsNothing);
  });

  testWidgets('a quiet state read exposes context on a read-only room', (tester) async {
    final log = buildLog([]);
    await tester.pumpWidget(MaterialApp(
      locale: const Locale('en'),
      localizationsDelegates: Strings.localizationsDelegates,
      supportedLocales: Strings.supportedLocales,
      theme: AppTheme.hermesRedDark,
      home: RoomScreen(
        room: _stateRoom(null),
        log: log,
        gateway: _Readback(_stateRoom({'purpose': 'Ship', 'notes': ''}), log),
        capabilities: RoomCapabilities.none,
        profileFor: (_) => null,
        prefs: MemoryRoomPrefs(),
      ),
    ));
    await tester.pumpAndSettle();
    final state = tester.state<RoomScreenState>(find.byType(RoomScreen));
    state.poller.readNow();
    await tester.pumpAndSettle();
    await tester.longPress(find.byKey(const ValueKey('room-header')));
    await tester.pumpAndSettle();
    final settings = find.byKey(const ValueKey('room-menu-settings'));
    expect(settings, findsOneWidget);
    await tester.tap(settings);
    await tester.pumpAndSettle();
    expect(find.text('Ship'), findsOneWidget);
    expect(find.byKey(const ValueKey('room-team-save')), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('missing context leaves existing rename available', (tester) async {
    await _open(tester, _stateRoom(null), canRename: true);
    expect(find.byKey(const ValueKey('room-team-context')), findsNothing);
    expect(tester.widget<FilledButton>(find.byKey(const ValueKey('room-settings-save'))).onPressed, isNotNull);
  });
}

final class _Readback implements RoomGateway {
  final HostedGroupRoom state;
  final HostedGroupLogPage log;
  _Readback(this.state, this.log);

  @override
  Future<HostedGroupWorkspaceReadback> read(HostedGroupRoom room) async =>
      HostedGroupWorkspaceReadback(room: state, log: log, capabilityGeneration: 1);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> _open(WidgetTester tester, HostedGroupRoom room, {bool canRename = false}) async {
  await tester.pumpWidget(MaterialApp(
    locale: const Locale('en'),
    localizationsDelegates: Strings.localizationsDelegates,
    supportedLocales: Strings.supportedLocales,
    theme: AppTheme.hermesRedDark,
    home: Builder(builder: (context) => Scaffold(body: TextButton(
      key: const ValueKey('open'),
      onPressed: () => showRoomSettingsSheet(context, name: room.name, room: room, canRename: canRename),
      child: const Text('Open'),
    ))),
  ));
  await tester.tap(find.byKey(const ValueKey('open')));
  await tester.pumpAndSettle();
  expect(find.byKey(const ValueKey('room-settings-sheet')), findsOneWidget);
}
