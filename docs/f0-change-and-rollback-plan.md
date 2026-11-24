# Change and rollback plan

Planning only: no batch is authorized. Use small, backed-up, traceable changes approved by the owner. No VPS reboot or RTB-Flow/RTB-MT5 stop. Avoid trading windows and the Wed/Fri 09:10 RTB-Flow cron, which reads 127.0.0.1:8000 (prior Worker memory; verify live).

## C0 — read-only diagnostics
With approval identify the 9120 launcher and configuration owner (gateway Webapp or standalone dashboard), inspect its bind, sign-in and firewall; scheduler result 75; pending entry metadata without processing; existing Engram /health instance_id without opening its historical DB; Gentle Shell wrapper downstream transport; and `tailscale serve --help` for version-specific route removal syntax. Record sanitized findings and existing routes. No reset.

## A — toolchain
Recommend an off-VPS build machine. If explicitly approved on the VPS, isolate all environment changes to user/script scope, preferably process-only; never use setx or machine PATH changes. Export HKCU and HKLM Environment registry settings securely before changes for rollback; do not change machine settings. Establish an owner-approved disk free-space floor before installation/build and stop before crossing it. Cap Gradle heap and use `--no-daemon` and `--max-workers`; build outside trading windows. Capture before/after `where.exe hermes python` and RTB process checks, run PROD-01, and restore only settings actually changed if necessary. Installation paths, caps and floor require approval.

## B — private Console repository
Create only after approval from Console history at 8f87e2c2ef02ac642d6b650545a720dba8a03730, retain upstream remote and verify private visibility and ancestry. Preserve Console LICENSE, NOTICE, LICENSES, REUSE.toml, ASSET_PROVENANCE.md and THIRD_PARTY_NOTICES.md verbatim; keep RTB additions separately in `docs/THIRD_PARTY_NOTICES_RTB.md`, never replace inherited notices. Verify provenance and build. Repository name remains an owner decision.

## C — private access
After C0 and backup, set the matching `webapp.public_url` (gateway Webapp) or `dashboard.public_url` (standalone dashboard) to the approved Tailscale Serve HTTPS URL BEFORE moving the listener to loopback; alternatively block non-loopback 9120. Add only the approved Serve route. Preserve application authentication; Tailscale alone is not auth. Verify CON-02 (unauthenticated and cleartext rejected), TLS, authenticated writes with matching origin, no parallel direct listener and no Funnel. Nous Cloud: disabled in F1 (D-04); owner may re-enable later by explicit decision. Set Dashboard URL explicitly: Console `lib/core/models/connection.dart:471` defaults to port 8642, which must not be opened for Console. Rollback removes only the added route using exact syntax established in C0, never `tailscale serve reset`; restore the prior bind and only touched configuration and verify prior routes and PROD-01.

Single elevated Administrator runs all services: profile separation is not OS isolation. Restricted bots must deny terminal, broad filesystem, config mutation and raw MCP by default; do not copy default MCP servers or credentials to new bots. Disable sensitive access if real isolation cannot be guaranteed; evaluate a separate service account.

## D — backup and rollback
Before persistent changes inventory and back up profiles and config under `%LOCALAPPDATA%\hermes`, native MEMORY.md and USER.md, sessions/state.db, cron, Kanban and encrypted credentials as opaque files, never printing them. Use SQLite online backup API or VACUUM INTO for live SQLite/WAL state; never raw-copy a live DB/WAL as a consistent backup. Back up future Engram RTB with a supported consistent method; never touch historical Engram. Protect private backups, record hashes, versions, timestamps and retention, and validate restore outside live paths. Never upload backups to GitHub, cloud or Engram.

Distinguish code from data rollback: disable the feature flag/plugin first, restore only compatible touched configuration, then reinstall the previous signed APK if needed; retain its SHA-256. Keep Engram RTB and outbox, reconcile operations and verify store identity before reactivation. Never restore an entire old directory over recent data. Irreversible migrations require quantified potential loss and owner authorization.

## PROD-01 pre/post checklist
Check gateway heartbeat; Telegram default and <profile-4>; Discord default; RTB-Flow :8000 and scheduled cron; RTB-MT5 terminal64.exe; Engram :7437; Dashboard access. Compare with baseline without trading. Stop on unexpected changes.

## Later lifecycle
F5+ bridge rollback: disable plugin first, retain Engram RTB and outbox, reconcile and verify identity before reactivation; exact commands await implementation and verification. §19.3 upgrade lifecycle: review releases/advisories, matrix and diffs; controlled versions, tests, APK, backup and approval for server changes, health validation and change record. Never upgrade Console, Hermes, Engram and Gentle Shell simultaneously; retain previous signed APK and hash. OS/version-specific runbook commands remain unverified.

## Owner decisions required
- Repository name: spec `RTB-Hermes-Mobile` versus prior owner choice `RTB_HERMES_MOBILE`; confirm.
- ApplicationId proposal `com.rtb.hermes.mobile`; confirm.
- Hermes General profile: is default intended?
- May the development toolchain be installed on production host?
- Which Android device is authorized for verification?
- Who holds signing keys and recovery copies?
- Review 9120 exposure and authentication; select authorized private access.
- Determine meaning of Dashboard task last result 75 and unknown pending entry before intervening.
