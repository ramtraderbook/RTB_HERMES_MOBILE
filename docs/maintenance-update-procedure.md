# Maintenance and update procedure (single path)

One procedure for every update of the app, Hermes, Engram or the RTB plugins. Never upgrade Console,
Hermes, Engram and Gentle Shell at the same time: one component per change, the others pinned.

1. **Check releases and advisories** for the one component you are updating (upstream release notes and
   security advisories; for Flutter packages, `flutter pub outdated`).
2. **Compare with the matrix** (`docs/compatibility-matrix.md`): which rows the update touches.
3. **Read the changelog and diff** of the new version against the pinned one; note any API, config or
   schema change that RTB code relies on (Dashboard routes, plugin hooks, cron and Kanban fields).
4. **Update in a branch**, one component, with a Conventional Commit.
5. **Run the local gate** in a clean worktree, at low priority. Create it with
   `git worktree add --detach .toolchain/wt-<label> <commit>`, then run
   `cmd //c "start /belownormal /wait /b bash tool/rtb/local-gate.sh <label>"`
   from the detached worktree (about 3 h). If the worktree has no local Flutter installation,
   the gate uses the installed toolchain from the main checkout of the same clone; no script edits are needed.
   Evidence stays in the worktree. Check the final `GATE PASS` line and that Flutter tests ran;
   only failures listed in `tool/rtb/known-windows-failures.txt` are tolerated. The gate also scans history.
6. **Build the APK** (release, signed with the external key) and record its SHA-256; keep the previous
   APK and hash.
7. **If the server changes:** take a backup (`python tool/rtb/hermes_backup.py <label>`), write a change
   batch (`docs/fN-change-batch.md` style: what, verification, rollback), get the owner's approval,
   apply, restart only the affected component.
8. **Validate health** (`python tool/rtb/f2_dashboard_serve.py --check`; Telegram, Discord, Dashboard,
   Engram, RTB-Flow) and the feature that changed.
9. **Record** the decision and evidence (ADR under `docs/architecture-decisions/`, the change batch
   record, the matrix row).

This can be delegated to an agent; the owner keeps the approval steps (5 is automatic, 7 needs a yes).
