# MEM-13 bridge rollout — applied and verified

The owner authorized this batch after the full gate passed at `bd9067a`. It installed only the Shared Memory bridge runtime code verified at `0414bfa` (identical in `bd9067a`). It did not deploy an APK, change the Dashboard owner grant, restart Engram, or change Tailscale, orchestration policy, Hermes core, RTB-Flow, or RTB-MT5.

`job-140` completed successfully. The owner-provided backup `hermes-f8-mem13-20261127T182410Z` covered 526 files and 27 SQLite databases; its offline drill reported zero hash mismatches and zero integrity failures. Verified copies of the two original modules are in its `plugin-before-mem13` subdirectory. The preflight and post-stop queue each showed five published entries and no leases, pending entries, or failures.

Post-change health reported Gateway PID `89440`, Telegram and Discord connected, Dashboard bound to loopback with unauthenticated HTTPS returning `401`, and Engram RTB health returning `200`. The owner published the approved synthetic note in `general` and found it once (ID 7). The read-only queue check confirmed one published receipt for ID 7, six published entries total and zero leases, pending entries or failures. No other note was modified or deleted by the owner. Lost acknowledgement and restart testing were kept in the isolated environment. This is not release approval.

## Before changing production

- Confirm the exact candidate, the completed full-gate result, and the documented compatibility of the pinned Engram RTB instance with keyed observation saves. Do not contact historical Engram on port 7437.
- Record baseline health for Hermes gateway, Telegram/Discord, Dashboard loopback and unauthenticated HTTPS response, and Engram RTB on port 7447. Record queue counts without logging payloads, session data, or configuration contents. **Stop if an existing publication is pending, failed, or in flight.** The old bridge's ambiguous unkeyed writes do not retroactively get a receipt. Review-held entries must remain untouched.
- Take the §19 backup with the documented backup command in [the operations runbook](operations-runbook.md#backups-and-restore). Verify its manifest and offline drill. Retain a private copy of the currently installed bridge module files and verify their hashes for file-level rollback. No state or configuration overwrite is part of this deployment.

## Change only the bridge

- Replace only the runtime modules `engram_client.py` and `service.py` from the verified commit. Keep existing config, installation location, permissions, and `bridge-state.sqlite`. Do not copy tests or the entire working tree into production.
- Reload the two consumers of the plugin, the Hermes gateway and Dashboard, using the established RTB procedure. Confirm the same services and routes are healthy again; stop on a regression. Do not use an unapproved stop, restart, or upgrade of other services.
- Use one owner-approved synthetic publication in `general`. Verify it is searchable once and the queue reaches a published state. Verify unauthenticated bridge requests still return `401`. Do not deliberately drop acknowledgements or kill a process on production; that behavior is covered by isolated tests. Leave the synthetic record alone unless separately authorized to change it.

## Rollback boundary

If a check fails, do not overwrite the database or replay ambiguous entries from an older bridge. If no publication is pending, failed, or in flight, restore only the saved bridge module files, verify their hashes, reload the same consumers, and repeat the baseline health checks. If there is an unresolved publication, stop the rollout and reconcile it under the current supported bridge before a downgrade. Distinct provenance may legitimately use a different key; an older bridge may reject it rather than apply it twice. If the queue cannot be reconciled safely, preserve it and escalate; a full-store restore is a separate decision.

Reference: [F5 deployment history](f5-change-batch.md), [bridge replay contract](f5-memory-bridge.md), [release acceptance](acceptance-report.md).
