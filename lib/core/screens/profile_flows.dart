import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../main.dart';
import '../bots/ui/profile/profile_delete_flow.dart';
import '../design/modal.dart' show showHermesDialogRoute;
import '../services/active_profile_scope.dart';
import '../services/bot_roster_store.dart';
import '../services/connection_manager.dart';
import '../services/profile_transfer_service.dart';
import '../services/tui_gateway_client.dart';
import 'bot_create_screen.dart';
import 'lock_screen.dart';
import '../feedback/feedback_policy.dart';

/// The one create flow for a profile. Profiles and Bot Mode both open it:
/// a bot is a profile, so there is one form (Desktop's "New Bot" dialog,
/// with the Dashboard as fallback on Gateways without `profiles.create`).
/// Returns the new profile name, or null when cancelled.
Future<String?> openCreateProfile(
  BuildContext context, {
  required SavedConnection connection,
  required Set<String> existing,
  HermesDesktopBotCreationGateway? gateway,
  Future<List<ModelProvider>> Function(String profile)? modelOptionsLoader,
  String? initialCloneFrom,
  VoidCallback? onLegacyCreate,
}) => Navigator.of(context).push<String>(
  MaterialPageRoute(
    fullscreenDialog: true,
    builder: (_) => BotCreateScreen(
      connection: connection,
      existing: existing,
      gateway: gateway,
      modelOptionsLoader: modelOptionsLoader,
      initialCloneFrom: initialCloneFrom,
      onLegacyCreate: onLegacyCreate,
    ),
  ),
);

/// Delete from Profiles or Bot Mode. Typed name, principal refused, export
/// kept, then DELETE. A failed or no-op export does not delete.
Future<bool> deleteProfileWithBackup(
  BuildContext context, {
  required SavedConnection connection,
  required ConnectionManager connManager,
  required String profile,
  bool isPrincipal = false,
  BotRosterRegistry? rosterRegistry,
  Future<void> Function(String name)? deleteRemote,
  Future<void> Function(String name)? exportRemote,
}) async {
  final name = profile.trim();
  if (connection.readOnly || name.isEmpty) return false;
  final str = Strings.of(context);
  final notice = AppFeedback.of(context);
  final lock = context.findAncestorStateOfType<HermesAppState>()?.appLock;
  if (lock != null && lock.enabled) {
    final ok = await LockScreen.verify(
      context,
      lock,
      reason: str.prfDeleteVerifyReason,
    );
    if (!ok || !context.mounted) return false;
  }
  final removed = await showHermesDialogRoute<bool>(
    context: context,
    builder: (ctx) => ProfileDeleteDialog(
      name: name,
      isPrincipal: isPrincipal || name == 'default',
      export: () async {
        if (exportRemote != null) {
          await exportRemote(name);
          return;
        }
        final client = DashboardClient.lazy(connection);
        try {
          await ProfileTransferService(
            client: client,
            readOnly: connection.readOnly,
          ).exportProfile(name, share: keepProfileArchive);
        } finally {
          client.close();
        }
      },
      delete: () async {
        if (deleteRemote != null) {
          await deleteRemote(name);
          return;
        }
        final client = DashboardClient.lazy(connection);
        try {
          await client.deleteProfile(name);
        } finally {
          client.close();
        }
      },
    ),
  );
  if (removed != true || !context.mounted) return false;
  (rosterRegistry ?? BotRosterRegistry.shared).profileDeleted(
    connection.id,
    name,
  );
  final scope = ActiveProfileScope.of(connManager, connection.id);
  if (scope.owner == name) await scope.switchTo('');
  notice.notify(FeedbackKind.routine, str.prfDeleted(name));
  return true;
}
