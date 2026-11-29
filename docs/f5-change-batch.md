# F5 production change batch — Engram RTB + rtb_memory_bridge

Status: **executed 2026-11-26 (~10:30 UTC)** after one owner approval ("Aprobar y ejecutar ahora"), scope reduced by the owner to the **default profile (Hermes General) only**.

## Execution record

- Backup `%USERPROFILE%\.rtb-backups\hermes-f5-20261126T102942Z\`: 514 files, 24 SQLite, credentials excluded and listed; off-path drill 0 mismatches / 0 integrity failures.
- Engram RTB: data `%LOCALAPPDATA%\rtb-engram\data`, port 7447, token in `%USERPROFILE%\.rtb-secrets\rtb-engram.token` (owner-only DACL verified), hidden launcher `%LOCALAPPDATA%\rtb-engram\RTB_Engram.vbs`, scheduled task `RTB_Engram` (at logon, IgnoreNew, restart on failure). `/health` 200 v3.7.2; historical 7437 still 200.
- Bridge: plugin copied to `%LOCALAPPDATA%\hermes\plugins\rtb_memory_bridge\` (no tests); config `%LOCALAPPDATA%\rtb-engram\bridge.json` (token_file, store_id = RTB instance_id, profiles `general` -> default home key, read `*`, write `general`, `explicit`; `owner` read `*`; `owner.dashboard_users` empty -> owner mutations refused until set). No launcher edits and no machine-wide variables (token_file + default config path).
- Default profile `config.yaml`: `plugins.enabled` += `rtb_memory_bridge` (orca-status kept; memory.provider unchanged, native memories on).
- Gateway restarted (task Hermes_Gateway): new PID, Telegram and Discord connected after 10 s. Dashboard restarted with the F2 routine: loopback, HTTPS 401, plugin route `/api/plugins/rtb_memory_bridge/status` 401 without auth (mounted per log).
- Smoke test of the installed plugin against Engram RTB: publish queued -> delivered once -> found by search; secret rejected; domain `mercados` denied for `general`; status available, outbox empty.
- 2026-11-26 redeploy after Judgment Day F5 round 1 (commits 84acd34..1892a52): previous plugin copied to the F5 backup (`plugin-before-jd-r1`), files replaced, gateway restarted (Telegram/Discord back in 10 s), Dashboard restarted (loopback, HTTPS 401). Smoke 2: publish delivered once, search hit, get by string id ok, forged source stored only as claimed_source, status reconciled (2 published, 0 pending). Operational state now in `bridge-state.sqlite`.
- 2026-11-26 second redeploy after the escalated round-2 fixes (4390e90, 56950a8): plugin copied to `plugin-before-escalated` in the F5 backup, gateway back in 10 s (Telegram/Discord connected), Dashboard loopback/401. Smoke 3: publish delivered (3 published), search hit, oversized content rejected (no exception), invalid id denied.
- 2026-11-26 redeploy after the F8 fault-fixture fixes (1d8b0d4): see docs/f6-change-batch.md (same backup and restart); smoke 4 publish delivered, oversized content rejected.
- 2026-11-26 redeploy after the F8 final audit fixes: see docs/f6-change-batch.md (same backup and restart); smoke 5 publish delivered, published payloads cleared, store id bound.
- Pending: owner's Dashboard session user id for `owner.dashboard_users`; other profiles not enabled (owner decision).

## What changes on this host

1. **Engram RTB (new, isolated).** A second process of the installed official Engram 3.7.2 with:
   - data directory `%LOCALAPPDATA%\rtb-engram\data` (new, empty; never `%USERPROFILE%\.engram`);
   - loopback port `7447` (the historical store stays on `7437`, untouched);
   - `ENGRAM_HTTP_TOKEN` = a random token stored owner-only in `%USERPROFILE%\.rtb-secrets\rtb-engram.token` (never in the repo, never printed);
   - a scheduled task `RTB_Engram` (at logon, like the existing services) running `engram serve 7447` with that environment.
   The historical Engram, its data, its port and Gentle Shell/Codex/Claude integrations are not touched (spec 886).
2. **Bridge install.** Copy `bridge/rtb_memory_bridge/` to `%LOCALAPPDATA%\hermes\plugins\rtb_memory_bridge\` and write its config `%LOCALAPPDATA%\rtb-engram\bridge.json` (store URL `http://127.0.0.1:7447`, `token_file` pointing to the owner-only token, required `store_id` = the RTB instance_id, one entry per enabled profile with its Hermes home key, read/write domains and publication mode, `owner.dashboard_users`).
3. **Enable per profile.** Add `rtb_memory_bridge` to `plugins.enabled` in the config of the profiles the owner selects (no change to their `memory.provider`; native memories stay on). No launcher edits and no environment variables: the bridge reads `%LOCALAPPDATA%\rtb-engram\bridge.json` and the token file by default.
4. **Restart.** The Hermes gateway and Dashboard must restart to load the plugin: Telegram/Discord disconnect for a few seconds. Done outside trading windows, gateway PID and platforms checked before/after (PROD-01).

## Before (§19)

- Full Hermes backup with `tool/rtb/hermes_backup.py f5` + restore drill (as in batch F2-2).
- Copies of each profile config and launcher edited, with SHA-256.

## Verification after

- `GET http://127.0.0.1:7447/health` = 200 with an `instance_id` (pinned as the required `store_id` in bridge.json at provisioning); `7437` still answers its historical health.
- `GET /api/plugins/rtb_memory_bridge/status` through the Dashboard (authenticated) = available.
- A test publication from one enabled profile in an allowed domain is delivered once; a denied domain is refused; a secret is rejected.
- Gateway: same platforms connected; RTB-Flow/RTB-MT5 unchanged (PROD-01 checks of `tool/rtb/f2_dashboard_serve.py --check`).

## Rollback

Disable the plugin on the profiles (restore their config copies), stop and delete the `RTB_Engram` task, restart gateway/Dashboard. Engram RTB data may be kept or deleted by the owner. The historical store is never involved.

## Owner decisions needed

1. Which profiles get the bridge, their read/write domains and publication mode (`explicit` default, `review` for bots that must not publish directly).
2. Your Dashboard session user id for `owner.dashboard_users` (read from your logged-in session after the batch; until set, owner mutations stay refused).
3. When to run it (gateway restart window).
