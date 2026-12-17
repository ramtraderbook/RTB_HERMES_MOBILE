import 'package:flutter/material.dart';

import '../../../l10n/app_localizations.dart';
import '../../design/tokens.dart' show HermesSpace;
import '../../models/agent_profile.dart';
import '../hermes_premium_ui.dart' show showHermesFloatingSurface;
import '../profile_face.dart';

Future<String?> showProjectNewThreadSheet(
  BuildContext context, {
  required List<AgentProfile> bots,
  required String preferred,
}) => showHermesFloatingSurface<String>(
  context: context,
  surfaceKey: const ValueKey('proj-new-thread-sheet'),
  builder: (sheet) => SingleChildScrollView(
    padding: const EdgeInsets.all(HermesSpace.x3),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          header: true,
          child: Text(Strings.of(sheet).hwPickBot),
        ),
        for (final bot in [
          ...bots.where((bot) => bot.name == preferred),
          ...bots.where((bot) => bot.name != preferred),
        ])
          ListTile(
            key: ValueKey('proj-new-thread-bot-${bot.name}'),
            leading: ExcludeSemantics(
              child: ProfileFace(profileName: bot.name, size: 36),
            ),
            title: Text(bot.botListName),
            subtitle: bot.botListName == bot.name ? null : Text(bot.name),
            onTap: () => Navigator.of(sheet).pop(bot.name),
          ),
      ],
    ),
  ),
);
