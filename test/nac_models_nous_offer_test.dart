// SPDX-License-Identifier: GPL-3.0-or-later
// SPDX-FileCopyrightText: 2026 Hermes Console contributors
//
// RTB hides new Nous sign-in while allowing removal of an existing account.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hermes_android/core/services/active_profile_scope.dart';

import 'support/models_server.dart';

ModelsServer _withNous({bool connected = false}) => ModelsServer()
  ..accounts = [
    {
      'id': 'nous',
      'name': 'Nous Portal',
      'flow': 'device_code',
      'disconnectable': true,
      'docs_url': 'https://portal.nousresearch.com',
      'status': {
        'logged_in': connected,
        'source_label': 'https://portal.nousresearch.com',
        'account_tier': connected ? 'pro' : null,
      },
    },
  ];

void main() {
  late ActiveProfileScope scope;
  setUp(() async => scope = await modelsScope());

  Finder key(String value) => find.byKey(ValueKey(value));
  Finder offer() => find.byWidgetPredicate(
    (w) =>
        w.key is ValueKey<String> &&
        (w.key as ValueKey<String>).value.startsWith('models-nous-offer-'),
  );

  for (final readOnly in [false, true]) {
    testWidgets('Nous sign-in is not offered (readOnly: $readOnly)', (
      tester,
    ) async {
      final server = _withNous();
      await pumpModels(tester, server, scope, readOnly: readOnly);
      await tester.pumpAndSettle();
      expect(offer(), findsNothing);
      expect(key('nac-card-connect'), findsNothing);
      expect(find.text('MAIN MODEL · PROVIDERS'), findsOneWidget);
      expect(server.writes, isEmpty);
    });
  }

  testWidgets('a connected account is listed, with its tier, not offered', (
    tester,
  ) async {
    await pumpModels(tester, _withNous(connected: true), scope);
    await tester.pumpAndSettle();
    expect(offer(), findsNothing);
    expect(
      find.descendant(
        of: key('models-account-nous'),
        matching: find.text('Connected · Pro'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('disconnect asks, deletes on the profile and re-reads', (
    tester,
  ) async {
    final server = _withNous(connected: true);
    await pumpModels(tester, server, scope);
    await tester.pumpAndSettle();
    await tapOn(tester, key('models-account-nous'));
    expect(key('models-account-signin-nous'), findsNothing);
    await tapOn(tester, key('models-account-disconnect-nous'));
    expect(server.writes, isEmpty, reason: 'nothing removed unasked');
    expect(find.text('Disconnect Nous Portal?'), findsOneWidget);
    await tapOn(
      tester,
      find.descendant(
        of: find.byKey(const ValueKey('hermes-dialog')),
        matching: find.text('Disconnect'),
      ),
    );
    final delete = server.of('DELETE', '/api/providers/oauth/nous');
    expect(delete.single.profile, 'ana');
    expect(key('models-account-nous'), findsNothing);
    expect(offer(), findsNothing);
  });

}
