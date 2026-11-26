# F5 production change batch — Engram RTB + rtb_memory_bridge

Status: **draft, awaiting one owner approval.** Nothing here has been applied. Design: `docs/f5-memory-bridge.md`. Code: `bridge/rtb_memory_bridge/` (43 tests on a temporary Engram).

## What changes on this host

1. **Engram RTB (new, isolated).** A second process of the installed official Engram 3.7.2 with:
   - data directory `%LOCALAPPDATA%\rtb-engram\data` (new, empty; never `%USERPROFILE%\.engram`);
   - loopback port `7447` (the historical store stays on `7437`, untouched);
   - `ENGRAM_HTTP_TOKEN` = a random token stored owner-only in `%USERPROFILE%\.rtb-secrets\rtb-engram.token` (never in the repo, never printed);
   - a scheduled task `RTB_Engram` (at logon, like the existing services) running `engram serve 7447` with that environment.
   The historical Engram, its data, its port and Gentle Shell/Codex/Claude integrations are not touched (spec 886).
2. **Bridge install.** Copy `bridge/rtb_memory_bridge/` to `%LOCALAPPDATA%\hermes\plugins\rtb_memory_bridge\` and write its config `%LOCALAPPDATA%\rtb-engram\bridge.json` (store URL `http://127.0.0.1:7447`, `token_env` `RTB_ENGRAM_TOKEN`, one entry per enabled profile with its Hermes home key, read/write domains and publication mode, `owner.dashboard_users`).
3. **Enable per profile.** Add `rtb_memory_bridge` to `plugins.enabled` in the config of the profiles the owner selects (no change to their `memory.provider`; native memories stay on). The environment variables `RTB_MEMORY_BRIDGE_CONFIG` and `RTB_ENGRAM_TOKEN` are set only for the Hermes gateway/dashboard processes (their launchers), not machine-wide.
4. **Restart.** The Hermes gateway and Dashboard must restart to load the plugin: Telegram/Discord disconnect for a few seconds. Done outside trading windows, gateway PID and platforms checked before/after (PROD-01).

## Before (§19)

- Full Hermes backup with `tool/rtb/hermes_backup.py f5` + restore drill (as in batch F2-2).
- Copies of each profile config and launcher edited, with SHA-256.

## Verification after

- `GET http://127.0.0.1:7447/health` = 200 with an `instance_id` (recorded as `store_id` in bridge.json after first start); `7437` still answers its historical health.
- `GET /api/plugins/rtb_memory_bridge/status` through the Dashboard (authenticated) = available.
- A test publication from one enabled profile in an allowed domain is delivered once; a denied domain is refused; a secret is rejected.
- Gateway: same platforms connected; RTB-Flow/RTB-MT5 unchanged (PROD-01 checks of `tool/rtb/f2_dashboard_serve.py --check`).

## Rollback

Disable the plugin on the profiles (restore their config copies), stop and delete the `RTB_Engram` task, restart gateway/Dashboard. Engram RTB data may be kept or deleted by the owner. The historical store is never involved.

## Owner decisions needed

1. Which profiles get the bridge, their read/write domains and publication mode (`explicit` default, `review` for bots that must not publish directly).
2. Your Dashboard session user id for `owner.dashboard_users` (read from your logged-in session after the batch; until set, owner mutations stay refused).
3. When to run it (gateway restart window).
