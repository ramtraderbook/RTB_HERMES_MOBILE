import '../design/tokens.dart' show HermesSpace;

import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../models/cron_job.dart';
import '../services/cron_repository.dart';

/// Every routine across all profiles, read from the VPS (cron jobs persist
/// their last run there). This is the "visible on reopen" guarantee: nothing
/// here depends on a notification having been delivered.
Future<List<CronJob>> loadAllJobs(CronRepository repo) async =>
    (await repo.listJobsForScope(CronProfileScope.all)).jobs;

/// Parses a cron run time as the server reports it: ISO-8601 text, or epoch
/// seconds/milliseconds. Returns null when it is absent or unreadable; a
/// time is never invented.
DateTime? cronRunTime(Object? raw) {
  if (raw == null) return null;
  if (raw is num) {
    // 0, negatives, NaN/Infinity and out-of-range values are not a run time.
    if (!raw.isFinite || raw <= 0) return null;
    final ms = raw > 1e12 ? raw : raw * 1000;
    if (ms > 8640000000000000) return null;
    return DateTime.fromMillisecondsSinceEpoch(ms.toInt(), isUtc: true);
  }
  final text = raw.toString().trim();
  if (text.isEmpty) return null;
  final number = num.tryParse(text);
  if (number != null) return cronRunTime(number);
  return DateTime.tryParse(text);
}

enum RunOutcome { ok, failed, other }

/// Only an explicit ok/success is a success. error, failed, failure and
/// delivery_failed are failures; cancelled, missed, empty or unknown statuses
/// are neither (shown as "other"), so nothing is labelled succeeded by default.
RunOutcome runOutcome(CronJob job) {
  final status = job.lastStatus.trim().toLowerCase();
  if (status == 'ok' || status == 'success' || status == 'succeeded' || status == 'completed') {
    return RunOutcome.ok;
  }
  if (status == 'error' || status == 'failed' || status == 'failure' || status == 'delivery_failed') {
    return RunOutcome.failed;
  }
  if (status.isEmpty && (job.lastError?.isNotEmpty ?? false)) return RunOutcome.failed;
  return RunOutcome.other;
}

class RecentResultsScreen extends StatefulWidget {
  const RecentResultsScreen({super.key, required this.loadJobs, required this.onOpenJob});

  final Future<List<CronJob>> Function() loadJobs;
  final void Function(CronJob) onOpenJob;

  @override
  State<RecentResultsScreen> createState() => _RecentResultsScreenState();
}

class _RecentResultsScreenState extends State<RecentResultsScreen> {
  late Future<List<(CronJob, DateTime)>> _runs = _load();

  Future<List<(CronJob, DateTime)>> _load() async {
    final jobs = await widget.loadJobs();
    final runs = [
      for (final job in jobs)
        if (cronRunTime(job.lastRunAt) case final at?) (job, at),
    ]..sort((a, b) => b.$2.compareTo(a.$2));
    return runs;
  }

  Future<void> _reload() async {
    final next = _load();
    setState(() {
      _runs = next;
    });
    try {
      await next;
    } catch (_) {
      // The FutureBuilder shows the error state.
    }
  }

  String _when(BuildContext context, DateTime at) {
    final local = at.toLocal();
    final l = MaterialLocalizations.of(context);
    return '${l.formatShortDate(local)} ${l.formatTimeOfDay(TimeOfDay.fromDateTime(local), alwaysUse24HourFormat: true)} ${local.timeZoneName}';
  }

  @override
  Widget build(BuildContext context) {
    final s = Strings.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(s.rtbRecentTitle)),
      body: FutureBuilder<List<(CronJob, DateTime)>>(
        future: _runs,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return Center(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Text(s.rtbRecentLoadError),
                TextButton(onPressed: _reload, child: Text(s.commonRetry)),
              ]),
            );
          }
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          final runs = snapshot.data!;
          return RefreshIndicator(
            onRefresh: _reload,
            child: runs.isEmpty
                ? ListView(children: [Padding(padding: const EdgeInsets.all(HermesSpace.x6), child: Text(s.rtbRecentEmpty, key: const ValueKey('recent-empty')))])
                : ListView.builder(
                    itemCount: runs.length,
                    itemBuilder: (context, i) {
                      final (job, at) = runs[i];
                      final outcome = runOutcome(job);
                      final owner = job.targetProfile ?? job.profile;
                      return ListTile(
                        key: ValueKey('recent-${job.id}'),
                        leading: Icon(
                            switch (outcome) {
                              RunOutcome.ok => Icons.check_circle_outline,
                              RunOutcome.failed => Icons.error_outline,
                              RunOutcome.other => Icons.remove_circle_outline,
                            },
                            color: outcome == RunOutcome.failed ? Theme.of(context).colorScheme.error : null,
                            semanticLabel: switch (outcome) {
                              RunOutcome.ok => s.rtbRecentOk,
                              RunOutcome.failed => s.rtbRecentFailed,
                              RunOutcome.other => job.lastStatus.isEmpty ? s.rtbRecentOther : job.lastStatus,
                            }),
                        title: Text(job.title),
                        subtitle: Text([if (owner.isNotEmpty) owner, _when(context, at)].join(' · ')),
                        onTap: () => widget.onOpenJob(job),
                      );
                    },
                  ),
          );
        },
      ),
    );
  }
}
