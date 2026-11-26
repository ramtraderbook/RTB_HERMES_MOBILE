# RTB Hermes Mobile — acceptance report

Master spec §18.2–§18.4. Status of every acceptance row with its evidence. Statuses:
**PASS** (automated test and/or live server smoke observed), **PARTIAL** (server/code side proven, phone
or live part pending), **BLOCKED** (waits on an owner action: phone test, signing key, Dashboard user id,
Tailscale ACL), **NOT VERIFIED** (no evidence yet). Nothing here is claimed from a build or a single demo.

Environment: production VPS (Windows Server 2022), Hermes 8545feeb, app branch `f7-routines-parity`
(F0–F7 + F8 work), local gate `tool/rtb/local-gate.sh` (GitHub Actions disabled by the owner).

## Owner actions still required

1. Create the signing key (`tool\rtb\create-signing-key.ps1`) → signed release APK + SHA-256 (F1-T5).
2. Phone acceptance on your Android with the debug APK (rows marked BLOCKED below).
3. Your Dashboard session user id into `owner.dashboard_users` of `bridge.json` (Shared memory owner routes).
4. Tailscale ACL limiting the Dashboard to your device (admin console).
5. Merge the phase branches after the final gate.

## Functional (§18.2)

| ID | Status | Evidence |
| --- | --- | --- |
| CON-01 | BLOCKED | Server side: Tailscale Serve HTTPS → Dashboard 127.0.0.1:9120 (F2, `docs/f2-change-batch*.md`); phone connection pending. |
| CON-02 | PARTIAL | Unauthenticated requests to admin and bridge routes return 401 on loopback and over the tailnet (F8 T1 log); app refuses HTTP except to 127.0.0.1/localhost (`TransportPrivacy`, release network config). Invalid-TLS case on the phone pending. |
| CON-03 | BLOCKED | Reconnection/reconcile code and tests from upstream + F4; live network switch pending. |
| CON-04 | BLOCKED | Revocation path documented (`docs/operations-runbook.md`); live check pending. |
| CON-05 | PARTIAL | Manifest permissions listed and release network config verified (F8 T1); no telemetry/relay dependencies in `pubspec.lock` (218 pub.dev + 5 SDK). Live capture pending the signed APK. |
| BOT-01..07 | BLOCKED | F3 implementation and tests (`test/f3/**`); phone test T9 pending. BOT-07 roster of 500 covered by tests. |
| CHAT-01..06 | BLOCKED | Upstream + F4 tests (`test/f4/**`); phone test pending. |
| ORCH-01 | PARTIAL | `message_agent` targets resolved like Hermes (F6 P1); live mention from the phone pending. |
| ORCH-02 | PARTIAL | Native rooms unchanged (upstream); phone pending. |
| ORCH-03 | PARTIAL | Logical teams with no member cap (30-member tests), coordinator, quotas enforced server-side (F6); phone pending. |
| ORCH-04 | PARTIAL | Team rows show status, block reason, latest summary, failed attempts; Kanban dependencies/retries are Hermes-native. |
| ORCH-05 | PASS | Live smoke through the installed plugin: rtb-worker → rtbtrading and rtb-orquestador → rtbtrading refused by the server; fan-out with one forbidden target refused (`docs/f6-change-batch.md` record). |
| RUN-01 | PARTIAL | Create/pause/resume/delete through Hermes cron per owner profile; per-routine timezone; no duplicate on retried create (`test/f7/**`); live run pending. |
| RUN-02 | PARTIAL | Results persist on the VPS; Recent results inbox reads all profiles on reopen; notification silence never drops a notice (`test/f7/**`). Background behaviour on the phone pending. |
| UX-01 | BLOCKED | F4 a11y/back work; system Back (G2) and TalkBack need the phone. |
| UX-02 | PARTIAL | Safe viewers, attachment limits and blocklist, downloads with progress/cancel (F7 T4 evidence); phone pending. |
| PROD-01 | PASS | Before/after health on every batch (F2, F5, F6, F8): gateway alive, Telegram and Discord connected, Dashboard loopback/401, RTB-Flow :8000 listening, no new gateway errors. |
| PROD-02 | PASS | Rollbacks scripted and tested (`f6_install_policy.py --rollback` byte-identical configs, F5/F2 rollback steps); plugins can be disabled without stopping Hermes. |

## Memory (§18.3)

| ID | Status | Evidence |
| --- | --- | --- |
| MEM-01 | PASS | Native memory untouched (`memory.provider` unchanged); bridge publishes only by profile policy; tests in `bridge/rtb_memory_bridge/tests`. |
| MEM-02 | PASS | Live smokes 1–4: publish delivered with provenance (`docs/f5-change-batch.md`). |
| MEM-03 | PARTIAL | Search from the bridge works live; from Telegram and the phone pending. |
| MEM-04 | PARTIAL | Domain ACL tests; live cross-profile read pending more enabled profiles (only default is enabled by owner decision). |
| MEM-05 | PASS | Idempotent outbox keys and dedupe tests. |
| MEM-06, MEM-07, MEM-17, MEM-23 | PARTIAL | Lifecycle/supersede/conflict handled by Engram topic keys and bridge lifecycle table (tests); live owner flows pending the Dashboard user id. |
| MEM-08 | PASS | Outbox leases and SQLite transactions; concurrency tests. |
| MEM-09 | PASS | Denied domains return no previews/counts (router and service tests). |
| MEM-10 | PARTIAL | Engram RTB loopback-only (unreachable from the tailnet, F8 T1); writes are not token-protected, so bots with terminal/execute_code on the VPS could reach 127.0.0.1:7447 — recorded as an accepted risk; restricted profiles must not hold those toolsets (runbook). |
| MEM-11, MEM-24 | PASS | Publication filter rejects secrets/private markers; content treated as data (filter tests; F7 safety rule for routines). |
| MEM-12, MEM-13 | PASS | Store timeout/5xx keep items queued and publish once; disk-full rejected without escaping (F8 T2 fixtures). |
| MEM-14 | PASS | Required pinned `store_id`; mismatch blocks everything; never falls back to the historical store. |
| MEM-15 | PASS (disabled) | Historical Engram (7437) is never opened; capability marked disabled, not approved. |
| MEM-16 | PARTIAL | Rename/archive preserve profile data (F3); bridge provenance by home key; live pending. |
| MEM-18, MEM-22 | PARTIAL | Bridge reports "unavailable"/pending honestly (client shows server message verbatim); live chat phrasing pending. |
| MEM-19 | NOT VERIFIED | No 10k-observation load test yet. |
| MEM-20 | PARTIAL | Engram, history and outbox survive gateway restarts (observed on every redeploy); phone-side pending. |
| MEM-21 | PASS | Plugin added alongside native memory; no provider overwritten. |

## Security and maintenance (§18.4)

| Item | Status | Evidence |
| --- | --- | --- |
| Negative auth/ACL | PASS | 401 without session on all probed admin/bridge routes; 403 for non-owner users (tests). |
| Host/data separation | PASS | Engram RTB 7447 and Dashboard 9120 loopback-only; historical Engram untouched. |
| App data/backup | PASS | `allowBackup` disabled in the manifest. |
| Secrets in repo/history | PASS | History scan (no Docker) in the gate; 75 historical hits reviewed as fixtures. |
| Supply chain | PASS | Locked deps from pub.dev; SBOM step in the gate. |
| Signed update | BLOCKED | Signing key pending. |
| Fault simulation | PASS | F8 T2 fixtures (two real defects found and fixed). |
| Offline restore | PASS | Every backup runs a restore drill into a temporary folder (0 mismatches). |
| Health/regression with Telegram and RTB services | PASS | See PROD-01. |

## Known accepted risks

- Engram RTB writes rely on loopback isolation (no write token in Engram).
- Notification timing on the phone depends on Android/vendor limits; results are always recoverable.
- Delegation policy covers model tools; CLI reassignment stays an owner path.

## Final gate and audit

To be filled by F8 T6 (final local gate on the release commit) and T7 (final audit by the default judges).
