# F6 production change batch: orchestration policy

Status: **approved by the owner as written (2026-11-26)**; applied only after the F6 Judgment Day fixes.

Spec: `odd/tasks/f6-orchestration.md` (T3, D2/D3). Host: this VPS, Hermes native 8545feeb.

## What changes

1. **§19 backup** with `tool/rtb/hermes_backup.py` (label `hermes-f6-<UTC>`), restore drill included.
2. **Policy plugin install, per profile.** Copy `bridge/rtb_orchestration_policy/` (without `tests/`)
   into the `plugins\rtb_orchestration_policy\` folder of every profile in the map: `%LOCALAPPDATA%\hermes\` for
   `default` and `%LOCALAPPDATA%\hermes\profiles\<name>\` for the others. Hermes discovers runtime plugins
   only in `get_hermes_home()/plugins` (hermes_cli/plugins_discovery.py), so a profile without its own
   copy would run unpoliced. Each copy is swapped in by rename, with the old copy restored on failure.
3. **Policy config** `%LOCALAPPDATA%\rtb-engram\orchestration.json` (owner-only ACL), one entry per
   enabled profile with its Hermes home key (`hermes_constants.hermes_home_key()` of that profile's
   home, captured by the install script, never typed by hand).
4. **Enable** `rtb_orchestration_policy` in `plugins.enabled` of every profile in the delegation map
   (a profile without the plugin is not policed, so all of them get it).
5. **Kanban concurrency:** set `kanban.max_in_progress_per_profile` to 4 in the default profile config
   (an existing different value is overwritten; the original is in the backup).
6. **Restart** the gateway (`Hermes_Gateway` task) and the Dashboard, then smoke test.

No migrations, no `hermes update`, no Tailscale change, no change to memory, Engram or RTB-Flow/MT5.

## Proposed delegation map (owner decision)

| Caller | May delegate to | max_active |
| --- | --- | --- |
| `default` (Hermes General) | `*` | 4 |
| `rtb-orquestador` | `rtb-worker`, `rtb-revisor`, `rtbanalysis` | 3 |
| `rtb-worker` | nobody | 2 |
| `rtb-revisor` | nobody | 2 |
| `rtbanalysis` | nobody | 2 |
| `rtbtrading` | nobody | 1 |

`global_max_active`: 8. No hop limit in the policy: the hook cannot see chain depth, and Hermes' native 4-hop guard covers `message_agent` only (Kanban hand-offs are bounded by the quotas).
Only Hermes General can hand work to `rtbtrading`. `max_active` is the cap on active cards
**assigned to** that profile; `null` means no limit and `0` blocks it.

## Verification

- Each of the six profiles has `plugins\rtb_orchestration_policy\__init__.py`; the gateway log shows the
  plugin loaded for each profile that runs.

- The gateway is alive, and Telegram and Discord are connected. Dashboard: loopback listener, HTTPS 401.
- Policy smoke test, run through the plugin's `register()` with the installed config:
  - `rtb-worker` → `rtbtrading` via `message_agent`: blocked with "not authorized to delegate to rtbtrading".
  - `default` → `rtb-worker`: allowed.
  - A fan-out that includes one forbidden target: blocked.
  - Kanban counts are read (no "quota unavailable").
- The gateway log shows the plugin loaded and has no tracebacks.

## Limits of the policy

- It polices the delegation tools (`message_agent`, `delegate_task`, `kanban_create`,
  `kanban_unblock`, `kanban_request_review`). A profile that also holds unrestricted `terminal` or
  `execute_code` could still run the `hermes` CLI against another profile out of band; restricted
  profiles should not hold those toolsets.
- `kanban assign`/`reassign` are CLI-only (no model tool) and remain an owner path.
- A card in review occupies no quota, so `kanban_request_review` checks the delegation map only.

## Rollback

1. Remove `rtb_orchestration_policy` from `plugins.enabled` in each profile and restore the
   `kanban.max_in_progress_per_profile` value from the backup.
2. Delete `plugins\rtb_orchestration_policy\` from every profile (the installer's `--rollback` does both steps). Keep `orchestration.json`
   for audit.
3. Restart the gateway and Dashboard and check that the listeners and platforms are back.

## Record

- 2026-11-26 executed after Judgment Day round 2 (escalated fixes R1-R7, commits up to d67bd53).
  Backup `hermes-f6-20261126T132345Z` (514 files, 24 SQLite, restore drill 0 mismatches, credentials excluded).
  Plugin installed in all six profiles; orchestration.json written (6 profiles); six configs updated
  (originals in the backup's f6-configs). Gateway restarted (PID 513348) in 5 s with Telegram and Discord
  connected; Dashboard loopback/401; RTB-Flow :8000 still listening; no gateway errors after restart; the
  gateway log shows the plugin's capability check.
  Policy smoke through each installed copy: rtb-worker -> rtbtrading blocked; rtb-worker -> default
  (kanban_create) blocked; Hermes General -> rtb-worker and the fan-out rtb-worker, rtb-revisor allowed
  (real Kanban counts read); rtb-orquestador -> rtbtrading blocked, fan-out including rtbtrading blocked,
  -> rtb-worker allowed; web_search untouched.
- 2026-11-26 redeploy after the F8 fault-fixture fixes (1d8b0d4): backup hermes-f8-plugins-20261126T135851Z (521 files, 27 SQLite, drill 0 mismatches); memory bridge and the policy plugin in all six profiles swapped in; gateway PID 352560 back in 10 s (Telegram/Discord connected), Dashboard loopback; smoke 4: worker->rtbtrading blocked, General->rtb-worker allowed, publish delivered (4 published, 0 pending), oversized content rejected; no gateway errors.
- 2026-11-26 redeploy after the F8 final audit fixes (up to 21cc7f3): backup hermes-f8-audit-20261126T145154Z (522 files, 27 SQLite, drill 0 mismatches); installer run as sync (6 profiles found, existing orchestration.json kept, configs unchanged); memory bridge swapped in (state migrated: published payloads cleared, store id bound); gateway PID 400660 back in 10 s (Telegram/Discord connected), Engram RTB health 200 on 7447, Dashboard loopback; smoke 5: worker->rtbtrading and implicit review blocked, General->rtb-worker allowed, publish delivered, bot status scoped; no gateway errors.
