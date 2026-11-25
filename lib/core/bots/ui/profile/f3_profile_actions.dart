import 'package:flutter/material.dart';

import '../../../../l10n/app_localizations.dart';
import '../../state/bot_phone_archive.dart';

/// Entry points for fresh create, rename, phone archive, delete, and the
/// official capability editor. Archive is labelled as this phone only.
class F3ProfileActions extends StatelessWidget {
  final String profileName;
  final bool principal;
  final bool readOnly;
  final bool archived;
  final VoidCallback? onCreate;
  final VoidCallback? onRename;
  final VoidCallback? onDelete;
  final VoidCallback? onCapabilities;
  final Future<void> Function()? onArchive;
  final Future<void> Function()? onRestore;

  const F3ProfileActions({
    super.key,
    required this.profileName,
    required this.principal,
    required this.readOnly,
    required this.archived,
    this.onCreate,
    this.onRename,
    this.onDelete,
    this.onCapabilities,
    this.onArchive,
    this.onRestore,
  });

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: BotPhoneArchive.instance,
      builder: (context, _) {
        final archivedNow =
            archived || BotPhoneArchive.instance.contains(profileName);
        return _column(context, archivedNow);
      },
    );
  }

  Widget _column(BuildContext context, bool archivedNow) {
    final s = Strings.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(s.f3ArchiveLabel, key: const ValueKey('f3-archive-label')),
        if (!readOnly)
          TextButton(
            key: const ValueKey('f3-create-bot'),
            onPressed: onCreate,
            child: Text(s.f3CreateBot),
          ),
        if (!readOnly)
          TextButton(
            key: const ValueKey('f3-rename'),
            onPressed: onRename,
            child: Text(s.f3Rename),
          ),
        TextButton(
          key: ValueKey(archivedNow ? 'f3-restore' : 'f3-archive'),
          onPressed: () async {
            final archive = BotPhoneArchive.instance;
            if (archivedNow) {
              await archive.restore(profileName);
              await onRestore?.call();
            } else {
              await archive.archive(profileName);
              await onArchive?.call();
            }
          },
          child: Text(archivedNow ? s.f3Restore : s.f3Archive),
        ),
        if (!readOnly && !principal)
          TextButton(
            key: const ValueKey('f3-delete'),
            onPressed: onDelete,
            child: Text(s.f3Delete),
          ),
        TextButton(
          key: const ValueKey('f3-capabilities'),
          onPressed: onCapabilities,
          child: Text(s.f3Capabilities),
        ),
      ],
    );
  }
}
