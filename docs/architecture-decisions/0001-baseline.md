# ADR 0001: Baseline

Status: accepted for F1 (owner decisions 2026-11-24); live behavior still pending F2 validation.

Owner decisions: private repository name `RTB_HERMES_MOBILE`; Android applicationId `com.rtb.hermes.mobile`; Hermes General = existing profile `default` (no new orchestrator profile); APK builds on this production host under the Batch A guardrails (script-scoped environment, no machine PATH changes, Gradle limits, builds outside trading windows, before/after binary-resolution checks).

## Context and pins

F0 is read-only; source compatibility is not live verification. Console is pinned at 8f87e2c2ef02ac642d6b650545a720dba8a03730, installed Hermes at 8545feeb1a53fc73375dfa98cf65cafadba66bf0, Engram RTB at v3.7.2 / c6ba9e3c0e98ffa0d5591481d8670a575e7b70b0.

## Decisions

Use Dashboard REST and /api/ws, not API server 8642; do not upgrade Hermes. Build an out-of-tree memory provider using pip entry point group `hermes_agent.memory_providers`, no core patch. Project-local discovery requires `HERMES_ENABLE_PROJECT_PLUGINS=1` (tests/plugins/memory/test_discovery_sources.py:88-104). One external provider per profile; no existing Engram provider. RTB Engram uses its own ENGRAM_DATA_DIR and loopback 127.0.0.1 only, never %USERPROFILE%\.engram. Choose HTTP or stdio MCP only after version-matched authentication testing. At v3.7.2 `ENGRAM_HTTP_TOKEN` gates GET /compatibility, DELETE sessions/observations/prompts by id, GET /export, POST /import, runtime-contract wrapped routes (POST /observations/consolidate, POST /conflicts/judge-many, POST /sessions/{id}/finalize) and rescue; search, observation read/create/PATCH, context and health remain open. Session-owned token mode (DOCS.md:245) gates the whole handler; bridge enforces ACL and fails closed on instance-identity mismatch. Historical recall remains disabled until identity, read-only compatibility and non-interference are verified. Never open historical DB with another binary.

Large teams use Kanban. Spec §5.3 isolation is limited: one elevated Administrator runs Hermes, Dashboard, Engram, RTB-Flow and RTB-MT5. Deny restricted bots terminal, filesystem, configuration-mutation tools and raw MCP by default; never copy default profile MCP servers or credentials. Evaluate a separate service account.

## Console hardening ledger

| Surface and evidence | Disposition |
|---|---|
| Server update apply `connection_manager.dart:4208`, `actions.py:247`; `official_dashboard_command.dart:15` displays/copies `hermes dashboard --host 0.0.0.0` guidance; the app binds nothing | Strip update/apply and replace the guidance; no new public bind |
| LiteRT/OlliteRT `litert_engine.dart` probes 127.0.0.1:8000, the RTB-Flow Data port on this host | Strip local chat in F1 |
| Nous onboarding `manual_connect_page.dart:247`, `server_warmup.dart:43` | disabled in F1 (D-04); owner may re-enable later by explicit decision |
| ElevenLabs/OpenAI TTS, Hugging Face/Sherpa downloads, flutter_webrtc GPT-Live | Opt-in with informed consent, network and credential review |
| noVNC `assets/novnc`, webview_flutter viewer | P2; isolate and review permissions and network |
| deep links hermes://pair, plugin, skill | Decide with validation and explicit confirmation |
| HermesVoiceInteractionService, home_widget, HermesAutomationRebootReceiver / RECEIVE_BOOT_COMPLETED | Decide; disable until justified and permission-reviewed |
| Petdex dialed by code (assets.petdex.dev) | Strip in F1, P2 opt-in |
| HermesAssistantRecognitionService exported without permission | Guard or remove in F1 |
| Kanban `kanban_client.dart:819-823` | Fix and regression-test before use |

Minimal patches: remove unsafe update and local model paths, constrain onboarding/deep links and privilege surfaces, fix Kanban; record each patch against Console pin. No production changes in F0.

### Executed F1 dispositions

Executed in F1 (commits on main via PR #1) and hardened by the final F0–F2 Judgment Day:

- Server update apply: disabled by policy (`lib/rtb/rtb_policy.dart`, `rtbAllowServerUpdateApply = false`); remote installers removed; the Dashboard guidance is local `hermes dashboard` behind private HTTPS (Tailscale Serve).
- Nous onboarding/cloud: disabled; Nous hosts are refused before any request or credential.
- Petdex remote: disabled; LiteRT local chat: stripped; assistant services: disabled and their settings group hidden.
- Kanban: the events URI derives from `DashboardClient.baseUrl` and keeps a saved path prefix (regression-tested).
- Transport: HTTPS/WSS only; HTTP only to 127.0.0.1/localhost (SSH tunnels), enforced where addresses are entered and by the release network security config.
- Signing: external-only (`RTB_KEY_PROPERTIES`, keystore outside the checkout).

Items in the table above that are not listed here are not represented as completed.

## F0 risks

| Risk | Severity / gate | Mitigation |
|---|---|---|
| Single elevated Administrator | Critical / restricted bots | deny capabilities, evaluate separate account |
| Dashboard 9120 non-loopback | High / connection | loopback-or-block precondition + public_url + CON-02; auth alone never justifies keeping the direct bind |
| Historical WAL ~145 MB | High / historical recall | no DB inspection or migration; backup and controlled verification |
| Dual Engram binaries, shared DB compatibility unproven | High / deployment | isolate data directory and pin binary |
| Dashboard task result 75 | Medium / task integration | reproduce and resolve before relying on results |
| Stale <profile-4> state file | Medium / profile integration | validate identity and state before use |
| Console E2E pin c8173e03 vs installed 8545feeb | High / integration | version-matched contract and live E2E tests |
| ~62% CPU and toolchain on production host | High / build | resource budget and isolated build environment |

## Consequences and alternatives

Contract, auth, reconnect, ACL and privacy tests gate production. Separate stores require backup and operations. Rejected: extra 8642 listener, Hermes upgrade, core patch, historical direct SQLite or shared database, second backend/memory engine, unsupported enlarged native rooms. ApplicationId `com.rtb.hermes.mobile` was decided by the owner and adopted for RTB.
