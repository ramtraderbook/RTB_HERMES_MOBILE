import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../design/hermes_design.dart';
import '../models/cron_job.dart';

/// Asks before pausing or resuming a routine (master spec §14.1: pause, edit
/// and delete with confirmation). Names the routine and its owner bot.
Future<bool> confirmPauseResume(BuildContext context, CronJob job) async {
  final s = Strings.of(context);
  final pausing = !job.isPaused;
  final owner = job.targetProfile ?? job.profile;
  final yes = await showHermesDialog<bool>(
    context: context,
    surfaceKey: const ValueKey('cron-pause-confirm-dialog'),
    title: pausing ? s.rtbCronPauseTitle(job.title) : s.rtbCronResumeTitle(job.title),
    message: owner.isEmpty ? null : s.rtbCronOwnerLine(owner),
    actions: [
      HermesDialogAction(label: s.botCancel, value: false, style: HermesDialogActionStyle.cancel),
      HermesDialogAction(
        key: const ValueKey('cron-pause-confirm'),
        label: pausing ? s.crnPause : s.crnResume,
        value: true,
      ),
    ],
  );
  return yes == true;
}
