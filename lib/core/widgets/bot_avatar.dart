import 'package:flutter/material.dart';

import '../design/tokens.dart';
import '../theme/app_theme.dart';

/// The face slot used alongside a bot's accessible name. The host announces
/// the bot once; neither the artwork nor its fallback initials speak again.
///
/// Hosts resolve existing artwork through the profile identity resolver.
/// This component only paints: it never looks up an identity or loads one.
class BotAvatar extends StatelessWidget {
  const BotAvatar({
    super.key,
    required this.botId,
    required this.displayName,
    required this.size,
    this.chosenAvatar,
  });

  /// Gateway profile key (or member key where there is no profile), never
  /// the editable display title.
  final String botId;
  final String displayName;
  final double size;
  final Widget? chosenAvatar;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: SizedBox.square(
      dimension: size,
      child: chosenAvatar ?? _generated(context),
    ),
  );

  Widget _generated(BuildContext context) {
    // Fixed-width FNV-1a, not String.hashCode (which is not a persistence
    // contract). The palette is finite; different bots can share an entry.
    var hash = 0x811c9dc5;
    for (final unit in botId.codeUnits) {
      hash = ((hash ^ unit) * 0x01000193) & 0x7fffffff;
    }
    final fills = HermesBotAvatarTokens.fills;
    final silhouette = (hash ~/ fills.length) % 3;
    final label = displayName.trim();
    return DecoratedBox(
      key: const ValueKey('generated-bot-avatar'),
      decoration: BoxDecoration(
        color: fills[hash % fills.length],
        border: Border.all(
          color: Theme.of(context).hermes.textPrimary,
          width: HermesBotAvatarTokens.outlineWidth,
        ),
        shape: silhouette == 1 ? BoxShape.circle : BoxShape.rectangle,
        borderRadius: switch (silhouette) {
          0 => HermesBotAvatarTokens.corner,
          2 => HermesBotAvatarTokens.diagonal,
          _ => null,
        },
      ),
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(HermesBotAvatarTokens.outlineWidth),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              label.isEmpty ? '?' : label.characters.first.toUpperCase(),
              maxLines: 1,
              style: TextStyle(
                color: HermesBotAvatarTokens.ink,
                fontSize: size * .42,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
