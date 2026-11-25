// SPDX-License-Identifier: GPL-3.0-only
// SPDX-FileCopyrightText: Copyright (c) 2026 XPeta Lab
import 'dart:async';

import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../design/hermes_design.dart';
import '../widgets/dashboard_password_help.dart';

/// Shows the owner how to reset Dashboard access on the Hermes host.
Future<void> openRecoverAccess(BuildContext context) => Navigator.of(
  context,
).push<void>(MaterialPageRoute(builder: (_) => const RecoverAccessPage()));

class RecoverAccessPage extends StatelessWidget {
  const RecoverAccessPage({super.key});

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    return HermesPage(
      title: s.onb2RecoverTitle,
      children: [
        Text(s.dashPasswordHelpIntro),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            key: const ValueKey('recover-access-other'),
            onPressed: () => unawaited(showDashboardPasswordHelp(context)),
            child: Text(s.sPasswordTitle),
          ),
        ),
      ],
    );
  }
}
