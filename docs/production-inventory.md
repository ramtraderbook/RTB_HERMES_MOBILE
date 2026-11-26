# Production inventory

> **F0 snapshot (2026-11-24).** Sections below describe the host before F2; current Dashboard exposure is in the change log at the end.

Read-only snapshot collected 2026-11-24; not a health guarantee. Evidence: F0 production process, scheduler, configuration and socket observations; source contracts cited below. No production commands were run for this document.

## Host and services (§3.2.1)
Windows Server 2022 Standard x64 build 20348.1249, native deployment, no WSL distro. All services share one elevated Administrator account: profiles do not provide OS isolation. i5-13500 (14 cores/20 threads), ~62% sampled CPU; 63.79 GiB RAM, 24.47 GiB free; 476 GiB disk, 96.7 GiB free. Hermes launcher `%LOCALAPPDATA%\hermes\bin\hermes.exe`, home `%LOCALAPPDATA%\hermes`; v0.23.4-298 at 8545feeb1a53fc73375dfa98cf65cafadba66bf0, dated 2026-11-24. Gateway and Dashboard use Python 3.14.9, Dashboard chain also 3.11.16. Task Scheduler: Hermes_Gateway Ready/0, Hermes_Dashboard_Tailscale Ready/75; no Windows service.

## Interfaces and workload (§3.2.2–3)
Gateway default profile has two loopback ephemeral listeners, protocols untested. Dashboard process chain owns non-loopback 9120; 9119 and 8642 closed. Prior Worker memory places 9120 on the Tailscale interface; verify live. Installed `gateway/webapp_listener.py` at 8545feeb specifies 9120. Loopback binds are local-only unless gateway Webapp `webapp.public_url` engages sign-in behind a proxy; standalone dashboard `dashboard.public_url` does not apply to the Webapp listener. A specific Tailscale bind also gets a loopback companion behind the same sign-in. Actual auth and companion socket remain unverified. Console requires Dashboard REST and `/api/ws`, not optional API server 8642.

Six profiles: default plus five named. Telegram connected on default and <profile-4>; Discord on default. <profile-4> has a stale standalone gateway state file. Session store reported OK; zero active agents/work items; default cron 10 jobs, 6 enabled, 0 due. Pending messages empty; pending directory has one unknown entry. Bot relay code, Kanban state and approval configuration exist; queues and policies uninspected. Five MCP servers in default, none in named profiles; no hooks. Native and user-profile memory enabled in default; no external provider in any profile. Per-channel behavior and named-profile native settings unverified.

RTB-Flow keepalive task Ready/0; Nautilus full-suite task Disabled; RTB-MT5 includes terminal64.exe. Prior Worker memory (project rtb-flow-v1.0, observation 15428) records a Wed/Fri 09:10 RTB-Flow cron reading RTB-Flow Data on 127.0.0.1:8000; production dependency, live behavior unverified.

## Network and memory (§3.2.4–6)
Tailscale 1.104.6: node online, one Android peer online, MagicDNS enabled, one certificate domain advertised, no routes, Serve or Funnel configuration. ACL/grants and certificate issuance unverified.

Engram `%LOCALAPPDATA%\engram\bin\engram.exe` 3.7.2 runs one loopback :7437 serve and three MCP processes; `%USERPROFILE%\go\bin\engram.exe` is main-11521f4. ENGRAM_DATA_DIR, ENGRAM_URL and ENGRAM_BIN unset: default `%USERPROFILE%\.engram\engram.db` 507,809,792 B (~484 MiB), WAL 144,937,512 B (~138 MiB). Live instance/store identity and project unverified; proposed project rtb-hermes-mobile requires confirmation. Never open historical DB with another binary. Codex `%USERPROFILE%\.codex\config.toml` and Claude `%USERPROFILE%\.claude\mcp\engram.json` spawn stdio MCP; Gentle Shell `%USERPROFILE%\.gentle-shell\agent\mcp.json` spawns Node stdio wrapper; downstream transport unknown. No official Hermes–Engram provider found in audited source.

## Toolchain (§3.2.7)
Flutter, Dart, Gradle, Android SDK, adb and JDK absent. Dart SDK ^3.12.0 (pubspec.yaml:7); CI Flutter 3.47.1 (.github/workflows/build-apk.yml:59, pr-quality.yml:33); no Flutter minimum declared in pubspec; Android SDK 24–36; Java 17. Android device readiness unverified.

## Health baseline
Observed: fresh gateway heartbeat, Telegram and Discord connected as above, RTB processes present, Engram server process and Dashboard listener present. Presence is not functional health. UNVERIFIED: message delivery, RTB-Flow data/cron, RTB-MT5 trading health, Dashboard authentication and Engram store identity.

## Unverified / open
Investigate task result 75 and pending entry without processing it; check listener bind, firewall and sign-in, Tailscale ACL and certificate, service health, approval policies, memory behavior, wrapper transport and Engram /health instance_id. Do not print secrets or open historical storage.

## Commands deliberately not run and why
Hermes CLI version/help/status/profile/memory can write logs, repair launchers or update caches. No update, setup, migration, restart or Tailscale Serve reset in read-only F0. Historical database was not opened. Earlier `engram serve --help` exited 1 without an observed process start.

## Change log

- 2026-11-25 F2 batch 2: backup `%USERPROFILE%\.rtb-backups\hermes-f2b-20261125T120205Z` contained 507 files and 23 SQLite databases; four credential files were excluded and the restore drill passed. The Dashboard guard was installed under `%LOCALAPPDATA%\hermes\dashboard-service`, and the Tailscale-IP wait was removed without a restart. The owner decided to retain Interactive logon; unattended reboot still requires an interactive logon before Dashboard starts.

- 2026-11-25 F2: standalone Dashboard moved from `<tailscale-ip>:9120` (HTTP) to `127.0.0.1:9120` behind Tailscale Serve HTTPS (`https://<host>.<tailnet>.ts.net`, tailnet only) with `dashboard.public_url` keeping the sign-in gate; gateway untouched. Details and rollback: `docs/f2-change-batch.md`.

- 2026-11-26 F5 batch: isolated Engram RTB on 127.0.0.1:7447 (task RTB_Engram, data %LOCALAPPDATA%\rtb-engram\data) and plugin rtb_memory_bridge enabled on the default profile only; gateway and Dashboard restarted; historical Engram 7437 untouched. Details: docs/f5-change-batch.md.
