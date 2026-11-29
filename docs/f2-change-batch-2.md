# F2 production change batch 2 — launch guard and full backup

Status: **executed 2026-11-25 (UTC 12:02)** after one owner approval ("Aprobar y ejecutar ahora"). Interactive-logon decision: keep it and document it.

## Execution record

- `tool/rtb/hermes_backup.py f2b` → `%USERPROFILE%\.rtb-backups\hermes-f2b-20261125T120205Z\`: 507 files, 23 SQLite databases (online backup API), 4 credential files excluded by name, `SHA256SUMS.json` + `META.json`. Off-path drill: 0 hash mismatches, 0 `integrity_check` failures; drill tree deleted. Backup root DACL: protected, one FullControl rule for the owner.
- `tool/rtb/f2b_install_guard.py <backup>`: launcher copied with its SHA-256 into `<backup>\dashboard-service\`; checks `guard_installed`, `vbs_has_guard`, `vbs_no_ip_wait`, `vbs_dashboard_cmd_unchanged`, `guard_dry_run_ok` all true. Rollback: `f2b_install_guard.py <backup> --rollback`.
- After: `f2_dashboard_serve.py --check` unchanged (loopback only, HTTPS 401, gateway PID unchanged, Telegram/Discord connected, Engram 200). No process restarted.
- Not exercised live: the guard's refusal path (it removes the Serve route); covered by unit tests.

Source: Judgment Day F2 (grok S2/W3; agy C-01, W-01, S-01). Batch 1 is `docs/f2-change-batch.md`.

## Why

At Hermes 8545feeb a Dashboard bound to `127.0.0.1` requires sign-in only while `dashboard.public_url` resolves to a non-loopback host. If that key were removed, the next real start (reboot, logon, task restart) would serve the Dashboard **without sign-in**, and Tailscale Serve, whose route lives in `tailscaled`, would publish it to the tailnet. The current launcher does not check this.

## Changes

1. **Full §19 backup before editing** (`%USERPROFILE%\.rtb-backups\hermes-<label>-<UTC>\`, owner-only DACL asserted):
   - `config.yaml`, the launcher `.vbs`, every `profiles\*\config.yaml`;
   - sessions, native memory, cron and Kanban stores: SQLite files copied with the SQLite online backup API (`sqlite3 .backup`), never a raw copy of a live DB; other files copied and hashed;
   - `SHA256SUMS.json`, Hermes version (`8545feeb`), timestamp and retention (keep the last 3 F2 backups).
   - Encrypted credentials are **not** copied by the agent; the owner backs them up.
   - Off-path restore drill: restore into a fresh temporary directory created with `mkdtemp`, re-hash, open each SQLite copy read-only with `PRAGMA integrity_check`, then delete the drill tree. The live path is never written by the drill.
2. **Guard** `tool/rtb/dashboard_guard.py` copied to `%LOCALAPPDATA%\hermes\dashboard-service\rtb_dashboard_guard.py`. It resolves the public URL with Hermes's own `resolve_public_url`, refuses when it is missing, not HTTPS, loopback, or when `HERMES_DESKTOP=1`; on refusal it attempts to remove the Serve route and exits 3; inspect the reported result and recovery command if removal fails. It never prints the URL.
3. **Launcher** `.vbs`: before the `dashboard` command, run the guard with the venv Python (`sh.Run(guard, 0, True)`); if it returns non-zero, `WScript.Quit` with that code without starting the Dashboard. The dashboard command line itself is unchanged.
4. **Launcher: drop the Tailscale-IP wait** (agy W-01). The `.vbs` still waits up to 10 minutes for the old Tailscale IPv4 and exits 2 if it changes, although the Dashboard now binds `127.0.0.1`. The wait loop is removed; the guard is the only precondition.
5. **No restart.** The running Dashboard keeps its loaded gate; the guard takes effect at the next real start. Optional, only if the owner wants proof now: one controlled restart of the Dashboard alone (gateway untouched) using `f2_dashboard_serve.py`'s restart routine.

## Verification

- Guard unit tests: `python -m unittest tool/rtb/test_dashboard_guard.py` (6 cases: ok, missing, http, loopback, desktop exemption, no URL in output).
- Live dry check (read-only, already run once): with the venv and `HERMES_HOME`, `evaluate(resolve_public_url(), env)` returns `(True, 'ok')`.
- After the edit: `.vbs` hash differs from the backup only by the guard block; `f2_dashboard_serve.py --check` unchanged (loopback, 200/401/403, cleartext and invalid TLS refused, gateway PID, Telegram/Discord, RTB tasks, Engram).
- Restore drill passes (hashes and `integrity_check`).

## Rollback

Copy the `.vbs` back from the backup and delete `rtb_dashboard_guard.py`; verify the launcher hash against `VBS_SHA256.json`. No service is restarted, so nothing else changes.

## Owner decision (not in this batch)

- The task `Hermes_Dashboard_Tailscale` runs with `LogonType=Interactive`: after an unattended reboot the Dashboard does not start until an interactive logon, while Serve already answers (502). Owner decision 2026-11-25: **keep it**. Options were: keep it (document it), or move the task to run whether logged on or not (needs the account credential stored by Windows). This is a security trade-off for the owner.

## Client note (F3)

At 8545feeb the server disables WebSocket pings on a loopback bind (`hermes_cli/web_server.py:1060,1077-1078`). Behind Serve the Android client must run its own WS liveness timeout for CON-03.

## Owner-only follow-up (not in this batch)

- Tailscale: restrict access to this node to your own device or user in the admin console (ACL/grants). Do not commit node names.
- Phone: CON-01, CON-03 (Tailscale drop, network change, reconnect), CON-04 (logout and revoke), CON-05 (APK destinations and permissions).
