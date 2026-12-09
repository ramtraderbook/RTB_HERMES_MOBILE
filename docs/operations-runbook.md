# RTB Hermes Mobile — operations runbook

For the owner (or a delegated agent) on the production host: Windows Server 2022 VPS, Hermes native at
`%LOCALAPPDATA%\hermes` (agent checkout `hermes-agent`, version 8545feeb). This file has no tokens or
credentials; secret files are referenced only by their location.

Daily use needs no terminal: everything below is for setup, recovery and maintenance.

## Components and who owns them

| Component | Where | Started by | Owner |
| --- | --- | --- | --- |
| Hermes gateway (Telegram, Discord, agents) | `%LOCALAPPDATA%\hermes` | Scheduled task `Hermes_Gateway` | upstream Hermes |
| Hermes Dashboard (phone API) | 127.0.0.1:9120 behind Tailscale Serve HTTPS | launcher + `rtb_dashboard_guard.py` (F2) | upstream Hermes, RTB guard |
| Engram RTB (collective memory store) | 127.0.0.1:7447, data `%LOCALAPPDATA%\rtb-engram\data` | Scheduled task `RTB_Engram` | RTB |
| Memory bridge plugin | `%LOCALAPPDATA%\hermes\plugins\rtb_memory_bridge` (default profile) | gateway + Dashboard | RTB (F5) |
| Orchestration policy plugin | `plugins\rtb_orchestration_policy` in every profile home | gateway | RTB (F6) |
| Historical Engram | `%USERPROFILE%\.engram`, port 7437 | its own setup | not touched by RTB |
| RTB-Flow / RTB-MT5 | port 8000 and trading terminals | their own tasks | not touched by RTB |

Upstream links: Hermes (installed checkout `%LOCALAPPDATA%\hermes\hermes-agent`), Console (fork origin
xP3ta/hermes-console), Engram (official binary used by `RTB_Engram`).

## Health check

From the repository root (`C:\Users\Administrator\Desktop\RTB_HERMES_MOBILE`):

```bash
python tool/rtb/f2_dashboard_serve.py --check
```

It prints JSON with the gateway PID and whether it is alive, each platform's state (Telegram and
Discord should be `connected`), the Dashboard listeners (`loopback` only), the HTTPS probe (`401`
without a session is correct) and Engram RTB health on 127.0.0.1:7447 (`200`; the historical store on
7437 is never contacted). RTB-Flow is healthy when port 8000 is
listening: `netstat -ano | grep ":8000 .*LISTEN"`.

## Start or stop only RTB components

- Engram RTB: `powershell -NoProfile -Command "Stop-ScheduledTask RTB_Engram"` /
  `"Start-ScheduledTask RTB_Engram"`. The bridge queues writes while it is down (outbox) and
  publishes them when it is back.
- Restart the gateway (needed after plugin or config changes): find the PID with the health check,
  kill that process tree (`taskkill //PID <pid> //T //F`), then
  `powershell -NoProfile -Command "Start-ScheduledTask -TaskName 'Hermes_Gateway'"`; wait until the
  health check shows Telegram and Discord connected (usually 5–10 s).
- Restart the Dashboard: from `tool/rtb`,
  `python -c "import f2_dashboard_serve as f; f.restart_dashboard(); print(f.wait_listen('127.0.0.1'))"`.
- Never run `hermes update`, migrations or `tailscale serve reset` as part of RTB operations.

## Disabling or enabling an RTB plugin

This is **not hot**: plugins load when the gateway and Dashboard start. Changing
`plugins.enabled` requires restarting both consumers. Telegram and Discord normally reconnect in
about 5–10 seconds. While the relay is interrupted, the APK can show gateway unavailable (close
4513: nothing ran) or gateway connection lost (4514); it retries with backoff and reconciles state
after reconnecting. A Dashboard restart can also temporarily make the server unreachable.

1. Record baseline health with `python tool/rtb/f2_dashboard_serve.py --check`. Take and verify a
   backup and its offline drill as described in [Backups and restore](#backups-and-restore). For
   bridge changes, follow the queue safety checks in [MEM-13 rollout](f8-mem13-rollout.md#before-changing-production):
   stop if publication is pending, failed or in flight; leave review-held entries untouched.
2. In each affected profile home's `config.yaml`, remove the selected plugin name from
   `plugins.enabled` to disable it, or add it to enable it, preserving the other entries. The default
   home is `%LOCALAPPDATA%\hermes`; named homes are `%LOCALAPPDATA%\hermes\profiles\<name>`.
   Use `rtb_memory_bridge` for shared memory and `rtb_orchestration_policy` for delegation policy.
   Enabling requires the corresponding plugin copy in that home's `plugins` directory. A profile
   without the policy plugin is not policed; do not disable it without accepting that impact.
3. Restart the gateway via scheduled task `Hermes_Gateway`, then the Dashboard via
   `Hermes_Dashboard_Tailscale`, using the established commands in
   [Start or stop only RTB components](#start-or-stop-only-rtb-components). The Dashboard helper
   stops and starts its scheduled task. Wait for Telegram and Discord to reconnect.
4. Run `python tool/rtb/f2_dashboard_serve.py --check` again: confirm gateway alive, both platforms
   connected, Dashboard loopback and HTTPS 401, and Engram RTB healthy. For an enabled bridge,
   check `agent.log` for `Mounted plugin API routes: /api/plugins/rtb_memory_bridge/`; for enabled
   policy, check the gateway log for the plugin loaded for each profile that runs. Check for plugin
   errors; a disabled plugin should not be expected to provide its routes or policy.

**Rollback:** restore the previous enabled-list membership from the backup without overwriting
unrelated later config edits, restart both consumers and repeat the health and log checks. For an
F6 installation rollback, `python tool/rtb/f6_install_policy.py --rollback <backup dir>` requires
that installer's `f6-configs` backup; it removes policy plugin copies and F6 keys, restores the
original default Kanban cap, saves pre-rollback configs and keeps `orchestration.json`. Restart both
consumers and recheck. For bridge module rollback, follow the queue reconciliation and saved-file
boundaries in [MEM-13 rollback](f8-mem13-rollout.md#rollback-boundary); never overwrite the bridge
database or replay ambiguous entries from an older bridge.

## Phone setup and revocation

- Install or update the APK: download the signed APK from your private release, check its SHA-256
  against the release notes, then install it (Android asks to allow installs from that source).
  Updating keeps the app data; the signing key must be the same one.
- Register the server: in the app, Connect → Dashboard address = the `dashboard.public_url`
  (`https://<host>.<tailnet>.ts.net`), sign in with the Dashboard owner account.
- If a saved Dashboard address uses HTTP, add a new connection with the approved HTTPS endpoint,
  sign in again, then remove the old connection. Update separately configured provider URLs to HTTPS.
  A LAN or tailnet IP is not a cleartext exception; only `localhost` and `127.0.0.1` on the phone
  are. If certificate validation fails,
  repair the certificate or hostname; do not switch to HTTP.
- Revoke a phone: remove the device in the Tailscale admin console (it loses network access at once)
  and sign out its Dashboard session; change the Dashboard password if the phone was lost.

## Bots, permissions and memory

- Create bots in the app (Bots → New): a fresh profile with no copied memory, credentials or skills.
- Delegation permissions: `%LOCALAPPDATA%\rtb-engram\orchestration.json` (who may delegate to whom,
  `max_active` per profile, `global_max_active`; `null` = no limit, `0` = blocked). The plugin reloads
  it on the next delegation call.
- **After creating a bot, run the policy sync** so the new profile is policed (it gets the plugin and a
  default-deny entry: it may delegate to nobody until you allow it; Hermes General's `*` covers it):
  take a backup, then `python tool/rtb/f6_install_policy.py --apply <backup dir>` with the Hermes venv
  Python, and restart the gateway. The sync keeps your existing `orchestration.json` entries (a copy is
  saved once as `orchestration.json.before` in the backup). Until the sync runs, a new bot is not policed.
- Shared-memory permissions: `%LOCALAPPDATA%\rtb-engram\bridge.json` (profiles, read/write domains,
  publication mode, `owner.dashboard_users`). Restart the gateway and Dashboard after editing it.
- Diagnose publication failures: inspect the authenticated owner Dashboard bridge status response's
  `failure_history` list. Each entry identifies the profile, queue key and current state and contains
  up to five failures with UTC time, attempt, class and sanitized message. History remains after a
  successful retry; older failures from before this feature are not available. Profile tool status
  shows only that profile's history.
- Recover memory: the app's Shared memory screen searches the collective store; native memories stay
  in each profile. A full restore comes from a backup (below).
- Review tasks: Bots → Teams for logical teams, the Kanban board for task state, Routines → Recent
  results for the last run of every routine.

## Backups and restore

```bash
python tool/rtb/hermes_backup.py <label>
```

Creates `%USERPROFILE%\.rtb-backups\hermes-<label>-<UTC>` (owner-only ACL): every Hermes profile, SQLite
through the online backup API (WAL-safe), Engram RTB under `extra/rtb-engram`, SHA-256 manifest, tool
and Hermes versions. `.env`, `auth.json` and token files are excluded and listed by path only; each
profile's `config.yaml` IS included (it can hold provider settings), so treat backups as secret. It then runs an offline restore
drill into a temporary folder (never the live path) and keeps the newest 10 backups (`--keep N`).
Restoring is a manual, owner-approved step: stop the affected component, copy back only the needed
files from the backup, restart and run the health check. Never overwrite the whole installation with an
old backup. Retention never deletes a backup that also holds an installer's rollback payload
(`f6-configs`, `dashboard-service`, `plugin-before-*`).

## Restore drill

Run `python tool/rtb/hermes_backup.py --restore-drill <backup-dir> <empty-target-dir>` to restore
into a disposable directory. Use `--home <path>` if the live Hermes home differs from the default.
The target must be empty and must not overlap the live home, the default Hermes home, or the backup.
The command verifies file sizes and hashes against the captured live-source manifest and runs SQLite
integrity checks; JSON reports `PASS` (exit 0) or `FAIL` (exit 1). SQLite hashes describe the
WAL-consistent backup API snapshot, not the raw live database file. The target remains for inspection;
remove it after the drill using your normal approved cleanup procedure. Older backups without a
live-source manifest cannot pass this drill. Credentials remain excluded, and the manifest is not a
signature: protect the backup and manifest from tampering.

## Rollback of RTB changes

- F6 policy: `python tool/rtb/f6_install_policy.py --rollback <backup dir>` (removes only the F6 keys
  from the current profile configs — later edits are kept, a pre-rollback copy is saved — and removes
  the plugin copies; keeps `orchestration.json`), then restart the gateway.
- F5 bridge: remove `rtb_memory_bridge` from `plugins.enabled` in the default profile, unregister the
  `RTB_Engram` task if wanted (its data stays), restart the gateway and Dashboard.
- F2 exposure: `tailscale serve --bg --https=443 --set-path=/ off`, or
  `python tool/rtb/f2_dashboard_serve.py --rollback <dir>`; guard: `python tool/rtb/f2b_install_guard.py <backup> --rollback`.
- App: reinstall the previous signed APK (keep its file and SHA-256).

## Network errors

- The app says the server is unreachable: check that Tailscale is connected on the phone and the VPS
  (`tailscale status`), then the health check. HTTP is only allowed to 127.0.0.1/localhost; any other
  address must be HTTPS.
- 401 in the app: the Dashboard session expired; sign in again.
- 403 on Shared memory: the Dashboard user is not in `owner.dashboard_users` of `bridge.json`.

## Renew credentials

Credentials live only in their files (never in this repository, chat or memory): Hermes provider keys
in each profile's `.env`/`auth.json`, the Engram RTB token in `%USERPROFILE%\.rtb-secrets\rtb-engram.token`
(referenced by `bridge.json`), the APK signing key outside the checkout (`tool\rtb\create-signing-key.ps1`).
Rotate a key in its file, restart the component that reads it, and run the health check.
