# F2 production change batch — private HTTPS Dashboard via Tailscale Serve

Status: **executed 2026-11-25 (UTC 03:45)** after a single owner approval ("Aprobar y ejecutar ahora"). The batch's own checks passed. Spec coverage is partial: CON-02 covers unauthenticated and cleartext rejection only (no invalid-TLS probe yet); PROD-01 covered the gateway, Telegram, Discord and Engram but not RTB-Flow or a stable RTB-MT5 process; CON-01 and CON-03..05 need the owner's phone. See "Open follow-ups".
Scope: the standalone Hermes Dashboard only. The Hermes gateway (Telegram, Discord, cron, sessions) is **not** restarted or reconfigured.

## Current state (C0 diagnostics, read-only)

- TCP 9120 is owned by a standalone `hermes dashboard --host <tailscale-ip> --port 9120 --no-open`, launched by the scheduled task `Hermes_Dashboard_Tailscale` through `%LOCALAPPDATA%\hermes\dashboard-service\Hermes_Dashboard_Tailscale.vbs` (line 35). No loopback listener on 9120.
- Base config `%LOCALAPPDATA%\hermes\config.yaml`: `dashboard:` block present, basic-auth password configured; no `dashboard.public_url`; no `webapp:` block. The gateway uses the base config.
- Auth today (unauthenticated probes on `http://<tailscale-ip>:9120`): `/api/profiles`, `/api/sessions`, `/api/config` → 401; `/api/ws` upgrade → 403; `/api/status`, `/api/health` → 200 (public by design).
- Tailscale: no Serve routes; tailnet HTTPS certificates available (`CertDomains` present).
- Task last result 75 = transient "port in use" from a relaunch while the listener was already up; harmless.
- Source (hermes-agent@8545feeb): a loopback-bound standalone Dashboard keeps its sign-in gate only when `dashboard.public_url` is a valid non-loopback HTTP(S) URL; the setting is read at startup; `webapp.public_url` does not apply to this listener; loopback proxy peers get no auth exemption.

## Target state

`https://<host>.<tailnet>.ts.net` (Tailscale Serve, TLS) → `http://127.0.0.1:9120` (standalone Dashboard, loopback only, sign-in gate on). The direct cleartext listener on the Tailscale address disappears.

## Batch

0. **Pre-checks (read-only):** record gateway PID + heartbeat, Telegram/Discord state from `gateway_state.json`, RTB-Flow/RTB-MT5 processes, Engram `/health`, and the 401/403 baseline above.
1. **Backup (owner-only folder outside the repo, never uploaded):** copy `config.yaml`, `Hermes_Dashboard_Tailscale.vbs` and every `profiles\*\config.yaml` to `%USERPROFILE%\.rtb-backups\f2-<UTC timestamp>\`, with a SHA-256 manifest. These are the only files the batch edits.
2. **Config:** add under the existing `dashboard:` key in `config.yaml`: `public_url: "https://<host>.<tailnet>.ts.net"` (no other key changes).
3. **Launcher:** in the `.vbs` line 35 change `--host <tailscale-ip>` to `--host 127.0.0.1` (port 9120 unchanged).
4. **Restart the Dashboard only:** stop the standalone Dashboard process (identified by its `dashboard --host ... --port 9120` command line, never the gateway PID) and start the scheduled task `Hermes_Dashboard_Tailscale`.
5. **Tailscale Serve:** `tailscale serve --bg --https=443 --set-path=/ http://127.0.0.1:9120`.

## Verification (must all pass, else roll back)

- 9120 listens only on `127.0.0.1`; `http://<tailscale-ip>:9120` is refused (CON-02 cleartext).
- Through `https://<host>.<tailnet>.ts.net`: `/api/profiles`, `/api/sessions`, `/api/config` → 401 and `/api/ws` → 403 without credentials (CON-02); `/api/status` → 200; valid TLS.
- Gateway PID unchanged and heartbeat fresh; Telegram/Discord still connected; RTB-Flow/RTB-MT5 processes present; Engram `/health` 200 (PROD-01).

## Rollback (route-scoped, no reset)

1. `tailscale serve --bg --https=443 --set-path=/ off`
2. Restore `config.yaml` and the `.vbs` from the backup (verify SHA-256).
3. Stop the standalone Dashboard and start `Hermes_Dashboard_Tailscale` again; confirm `<tailscale-ip>:9120` answers as before and the gateway PID is unchanged.

## Impact

- The Dashboard is unavailable for a few seconds during step 4. The gateway, Telegram, cron and RTB services are not touched.
- Any browser or client using `http://<tailscale-ip>:9120` must switch to `https://<host>.<tailnet>.ts.net`.
- The phone needs Tailscale connected (Serve is tailnet-only; Funnel stays off).

## Execution record

- **Run 1** (backup `%USERPROFILE%\.rtb-backups\f2-20261125T034355Z`): 8/9 checks passed; the RTB process check failed because `terminal64` (RTB-MT5 runs) starts and exits every 10-30 s on its own (Security log exit events continued after the batch). The script **rolled back automatically** and the rollback was verified (old bind back, gateway unchanged, Serve empty, files restored by SHA-256).
- **Run 2** (backup `%USERPROFILE%\.rtb-backups\f2-20261125T034529Z`, 7 files + `SHA256SUMS.json`; the owner-only ACL silently failed during the run and was fixed and verified afterwards (protected DACL, single FullControl rule for the owner)): all checks passed —
  - 9120 listens only on `127.0.0.1`; `http://<tailscale-ip>:9120` refused (no response);
  - `https://<host>.<tailnet>.ts.net`: `/api/status` 200; `/api/profiles`, `/api/sessions`, `/api/config` 401; `/api/ws` 403 without credentials (CON-02);
  - gateway PID unchanged, Telegram and Discord `connected`; Engram `/health` 200 (PROD-01);
  - only the dashboard process tree was stopped (old chain gone, new launcher + interpreter + listener running).
- Tailscale Serve: one route `https://<host>.<tailnet>.ts.net (tailnet only) / -> http://127.0.0.1:9120`; Funnel off.
- Lesson: compare only long-lived services in PROD-01; `terminal64` is cyclic and must be reported, not compared.

## Open follow-ups (Judgment Day F2)

- Done (script, not re-run against production; grok W1/W2/W4/W5/S1, agy C-02/C-03/W-02/W-03/S-02): any failure after the backup rolls back; an applied or half-applied state aborts with exit 3 and points to `--check` (read-only) or `--rollback <backup dir>` (verified: Serve route removed, files match the manifest, old bind back, gateway unchanged); non-zero `icacls`/Serve `off`/`taskkill`/task start fail the run; the backup folder is asserted owner-only; the 9120 owner is never skipped; an invalid-TLS probe must fail closed; writes are atomic (temp + replace) and the edited YAML is parsed before it is written; the backup folder is made owner-only before any copy; the launcher task is stopped before a restart so `IgnoreNew` cannot drop the start; the post checks assert a single tailnet-only route (no Funnel) and a gateway heartbeat no older than 180 s; printed paths are redacted; PROD-01 compares the RTB scheduled-task states and the RTB-Flow Data listener, keeps `terminal64` informational, and fails on missing platform states.
- Launcher guard (production change, needs approval): refuse to start the loopback dashboard unless `dashboard.public_url` is a non-loopback HTTPS URL, and remove the Serve route on refusal, so a lost key can never publish an ungated dashboard.
- §19 full backup (sessions, native memory, cron, Kanban; SQLite-consistent copies) with an off-path restore drill before the next production edit. Encrypted credentials are backed up by the owner, never by an agent.
- CON-01/03/04/05 on the owner's device; invalid-TLS probe for CON-02; Tailscale grant limited to the owner's device (recorded without node names).
- Not yet recorded: Windows Firewall rules for 9120 (now loopback-only) and the Tailscale grants; both go into the inventory once read.
