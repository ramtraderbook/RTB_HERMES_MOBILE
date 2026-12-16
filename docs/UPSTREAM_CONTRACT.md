# Contract with upstream (Hermes Agent / Nous Research)

Console is a **client** of a third-party, self-hosted agent (Hermes, by Nous
Research). It therefore inevitably follows Hermes: if Nous changes its API,
ports or protocol, the app must be updated. This document lists **exactly what
depends on upstream and where to change it**, so that maintenance is a one-line
change and not a treasure hunt.

Design principle: **fail soft, never crash.** Every dependency on upstream
degrades to an honest state ("not available", "needs X") instead of crashing. A
feature is shown only when the connected server offers what it needs; Console
does not invent endpoints. The adaptation and its limits are described in
[`ARCHITECTURE.md`](ARCHITECTURE.md).

Sources of truth for the contract (do not invent endpoints): Hermes Agent's own
source and the behaviour of a live Hermes server. Console talks to the Dashboard
of Hermes itself and to nothing else; the Mobile Bridge was retired in 1.2.15
(section 4) and the app never connects directly to the Gateway (section 3).

---

## Audio and video attachments

Hermes 1.0.4 accepts supported audio and video through `media.attach_bytes` on a resumed session. The method queues media for the next prompt; its returned path is not a generic file reference. A missing method is reported as unsupported and never downgraded to `file.attach`. A single media file may be at most 64 MiB; otherwise the 24 MiB batch limit applies.

## 1. Ports and endpoints

| What | Default | Where in the code |
|---|---|---|
| Gateway (API server, Bearer `API_SERVER_KEY`) | `:8642` | Not used by the app (section 3); the port field of `SavedConnection` only remains for older saved connections, and since 1.3.0 holds the Dashboard port |
| Dashboard / admin API | `:9119` | `SavedConnection` (`dashboardPort`) |

If Hermes changes a default port, update the constants in `SavedConnection` and
the connection screen (`instance_edit_screen.dart`). The setup helper
([xP3ta/hermes-setup](https://github.com/xP3ta/hermes-setup)) uses the same
defaults and lets them be moved. The official command that opens the Dashboard
to the network is `hermes dashboard --host 0.0.0.0`; on a non-loopback bind
Hermes always requires a Dashboard sign-in.

## 2. Dashboard (what the app uses)

`ConnectionManager` and the typed clients around it. Authentication, in the order
the app prefers: a password login (`POST /auth/password-login`) whose cookie
session authenticates the API and mints one-use WebSocket tickets
(`/api/auth/ws-ticket`), a session token scraped from the Dashboard HTML
(`window.__HERMES_SESSION_TOKEN__`) and sent as `X-Hermes-Session-Token`, or
Basic Auth, according to what the server really accepts. Since Hermes 1.0.4 the
Dashboard and Webapp HTML no longer embed `window.__HERMES_SESSION_TOKEN__` (the
server hands it to a browser only through a one-use launch link). The app treats
a missing page token as unavailable rather than an error: it keeps no failed
state and adds no retry or scrape loop, continues with password/cookie and
ws-ticket, and keeps scraping for older servers that still publish the token.

On the gateway Webapp, `POST /auth/password-login` accepts JSON
`{"provider":"basic","username":…, "password":…}` (`next` is optional).
A successful password login sets `hermes_session_at`, `hermes_session_rt` (if
issued), `hermes_session_provider`, and, behind the sign-in gate,
`hermes_webapp_signin`. Webapp cookie names append `_` plus the first 16 hex
characters of SHA-256 of the gateway's absolute home path, if present. HTTPS
uses `__Host-` at the root and `__Secure-` under a proxy path prefix. The app
keeps the original wire names in the session for that base URL; it never uses
the browser session's access cookie as a bearer token. A gated Webapp requires
its binding cookie with the access or refresh cookie. Cookie writes, including
`POST /api/auth/ws-ticket`, must come from the Webapp's own origin. The ticket
carries the sign-in generation and is consumed once by `/api/ws?ticket=…`.
The standalone Dashboard retains its unsuffixed names and existing headers.

Migration uses `GET /api/auth/me` with the candidate client's credentials before
saving the new URL; public `/api/status` is only a reachability signal. A local
Webapp in private-launch mode refuses ordinary password-cookie sign-in. That
403 is distinct from a wrong password, a network failure, or another response.
A rejected verification leaves the previous URL active.

- **Chat and live state:** the WebSocket `/api/ws` carrying JSON-RPC 2.0, the
  same channel Hermes Desktop uses (`TuiGatewayClient`, sessions, history,
  approvals, profiles, rooms, Kanban and voice methods). Unknown
  methods degrade silently. In Hermes 1.0 standalone gateway mode (the default
  when `dashboard.sessions` is unset), the Dashboard relays this socket to the
  server-side gateway. Close 4513 means the gateway was unavailable and nothing
  ran; 4514 means the gateway connection was lost. Console reconnects with its
  usual backoff and reconciles state after reconnecting.
- **REST endpoints used:** `/api/status`, `/api/profiles` (and `/{name}/soul`),
  `/api/sessions`, `/api/model/info|options|set`, `/api/cron/jobs`, `/api/logs`,
  `/api/config`, `/api/env`, `/api/mcp/servers`, `/api/plugins` and the voice
  endpoints under `/api/audio/*` (including `voice-live` for GPT-Live). Most are
  scoped by profile with `?profile=`.
- If an endpoint changes shape or name, it is centralised in
  `connection_manager.dart` (look for `apiGet`/`apiPost`) and in the typed
  clients of `lib/core/services/`.

Hermes 1.0.4 voice settings use the non-secret `GET /api/config` and
`GET /api/config/schema` fields. Published options take precedence over the
legacy static lists; DeepInfra TTS and Gemini STT are offered when advertised.
Changes are explicit profile-scoped `PUT /api/config` patches. The app does not
select providers on load or add provider credentials for these options. Voice-live status modes
other than chained and GPT-Live are unsupported; when reported, the app does
not start a chained conversation in their place. Each entry waits up to 1.5
seconds for fresh status; a failed, missing or timed-out response uses the last
known mode. Without a cached mode, an older server without the status route
retains the existing chained behavior.

Hermes 1.0 routine inbox uses `inbox.list` (`profile`, optional `limit` 1–200;
result `items` and `unread_count`) and `inbox.read` (`profile`, `session_id`,
`read: true`; result `session_id`, `unread`). Items contain job and session
IDs, job name, delivery epoch seconds, preview, unread and running. Hermes does
not advertise an inbox-specific capability: Console probes the list and caches
method-not-found per connection, falling back to the existing recent job results
on older or legacy servers. Read state belongs to the server. Inbox sessions are
read-only in mobile; no prompt is submitted or continuation attempted.

Hermes 1.0.4 Kanban attribution: the kanban plugin's Dashboard routes
attribute comments, attachments and new tasks to the verified login
(`_dashboard_author`; loopback/deployment-token callers keep the
client-supplied name, else the host user). Console therefore sends no local
author of its own (no `author` on comments/specify/decompose, no
`uploaded_by` on uploads) and displays the author the server returns: the
comment `author`, the task's `created_by` (new in Hermes 1.0.4) and the
attachment's `uploaded_by`. Servers without `created_by`/`uploaded_by` show
no author line, as before.

Hermes 1.0.4 `GET /api/profiles` also answers `unfinished_deletes`: rows
`{name, path, message}` for profile deletes that did not finish, where
`message` is the server's finish-or-keep remedy text
(`profiles.py::_unfinished_delete_rows`). Console parses the listing with
`AgentProfileListing` (`agent_profile.dart`), keeps those names out of the
active roster (`getProfiles()` never returns them) and shows the remedy text
in a dismissible notice on the profiles screen. Servers without the field
answer exactly as before; a malformed row is dropped, never fatal.

Hermes 1.0.4 cron run verdicts: `GET /api/cron/jobs/:id/runs` session rows
carry `execution_outcome: {status, delivery_outcome?}` when an exact
execution id matches a terminal ledger attempt
(`cron.py::_with_execution_outcomes`), and ledger attempt rows carry `status`
+ `delivery_outcome` (also what the job list's `latest_execution` carries).
Console parses both with `CronRunOutcome` (`cron_runs_client.dart`) and shows
`delivered` / `delivery failed` / `unconfirmed` when the server reports a
`delivery_outcome`, in Recent results and in the routine notification body
(`cronRichSpec`). Without those fields (older servers) both surfaces keep
their previous copy and the runs payload shape is tolerated as-is.

Hermes 1.0.4 per-provider usage in the model picker: `model.options` accepts
`picker_usage: true` (REST twin `GET /api/model/options?picker_usage=true`),
which returns only the on-demand providers' usage rows and builds no catalog.
Console reads it once when the model sheet opens (gateway socket when warm,
otherwise REST; no polling, dropped when the sheet closes) and merges the
rows into the sheet's existing providers by slug, id/provider or alias; an
older server's error or missing field leaves the sheet unchanged. The additive
`usage` fields `on_demand`, `unavailable`, `model_shares` (`{model_id, percent}`),
`display_mode` (`low_only` | `persistent`), `precision`, `warn_used_percent`,
`danger_used_percent`, `show_unavailable` and `summary_label` are parsed by
`ProviderUsage`/`ModelProvider` (`provider_usage.dart`, `model_provider.dart`).
The sheet renders a compact bar/percent next to each provider with the label,
threshold colours, low-only hiding and unavailable policy, a share hint on
model rows when `model_shares` exists, and a spoken label for every indicator.
Legacy usage rows without those display fields keep today's sheet.

Hermes 1.0 gateway session authority keeps one `subscriptions` map per
connection (`gateway/session_controls.py::AuthorityConnection`). `session.resume`
with `{session_id, source: desktop, profile?, omit_messages?}` is what attaches
(subscribes) the session on that socket; `session.create` ends by resuming the
new session too. The map is lost when the socket closes or the session is
detached, so a reconnected client must resume again before any session-scoped
mutation. Attachment staging (`image.attach_bytes`, `gateway/session_images.py`)
refuses an unsubscribed session with JSON-RPC `4001 permission_denied` and
`error.data` `{reason: permission_denied, field: subscription, detail: resume
required}` (`gateway/session_contract.py::SUBSCRIPTION_REQUIRED`); `file.attach`
(used for non-image files, including pasted-text `.txt` attachments) is guarded
the same way. `TuiGatewayClient.attachImageBytes`/`attachFileBytes` therefore
ensure the session is resumed on the current socket generation (with its
profile) before attaching, and on that refusal resume once and retry the attach
once; the prompt is never duplicated. Non-authority (legacy) servers keep their
existing attach path unchanged.

Cron trigger replies may be a direct job object (Hermes 1.0) or an older
`{ok: true, message: ...}` acknowledgement. For the latter the app retains the
previous job until it is refreshed. Hermes 1.0 retires the in-tree MCP
catalog: an empty catalog is shown as unavailable, while older catalog rows
remain installable. MCP OAuth encodes the complete server name, including any
slashes. Session list requests do not send conditional headers; an unexpected
304 reuses a previously validated page only for the same query. Transcript
responses may add `has_more`, `next_cursor`, preview fields and projected
`display_content`; the existing offset-based reader tolerates these additions
and does not use cursor pagination.

Hermes GenUI boards require the server plugin `hermes-genui` and its Dashboard
route. The plugin is not installed on our Hermes server, and the app does not
currently support boards; this feature is deferred. Installing the plugin is a
server change and is out of scope.

The main model is **not isolated per profile**: `POST /api/model/set?profile=X`
changes the model of the running gateway (there is a single gateway). The app
asks for confirmation first. That is Hermes' semantics, not an app bug.

## 3. Gateway (retired from the app)

The app no longer calls the Gateway REST API or connects directly to its socket.
The Dashboard may relay to the gateway on the server; setting
`dashboard.sessions: legacy` on the server rolls back to its in-process session
dispatcher. Chat, history, approvals and
every other read go through the Dashboard, for every profile: a named profile
is selected with `?profile=`, never with the Gateway's `/p/<profile>/` prefix
(a Dashboard-only connection has no Gateway behind that address; the
Dashboard answers it with its web app, not with a session).

Every `ApiClient` built in `lib` carries its Dashboard
(`test/u6_gateway_retirement/ids_and_constructors_test.dart`). What is left of
the Gateway REST code are the branches of an `ApiClient` built *without* one,
which only tests do:

- two liveness lines (`/health`), marked `// U6b`;
- ten session, message and profile lines (`profileEndpoint`, `p/<profile>/`,
  URLs joined to the Gateway `baseUrl`), marked `// U6c`.

`test/u6_gateway_retirement/gateway_gate_test.dart` pins both lists: a new
`v1/...` or `/health` call, or a new URL built on the Gateway origin, outside
them fails CI. The origin pattern covers `$baseUrl/`, `${baseUrl}/`,
`${x.baseUrl}/`, `gatewayUrl`, `p/$x` in either quote style, string
concatenation and `Uri.parse(baseUrl).resolve/replace`, with one control
sample per form; the few lines whose `baseUrl` is another server (the
Dashboard's cron page, LiteRT, the native OAuth refresh, Kokoro) are pinned
one by one. The same file checks behaviour as well: an `ApiClient` for a
Dashboard-only connection sends no Gateway-shaped request (outside `/api/`, or
an API-key bearer without a Dashboard session) for sessions, messages,
deletes or liveness, default or named profile. No `API_SERVER_KEY` is asked for when
adding a connection.

## 4. Mobile Bridge (retired in 1.2.15)

The app no longer talks to the Mobile Bridge (`:9131`). Skills, SOUL, memory,
cron and Dashboard access go through Hermes' own Gateway and Dashboard. The app
has no bridge client, provisioning or update, and no request goes to `/bridge/*`
(guarded by retirement tests).

What remains of an earlier install:

- On the phone, the Keystore secrets `bridge_url_<id>` / `bridge_token_<id>` and
  the `bridge_auto_update` preference are deleted on the first launch after
  updating (`LegacyBridgeRetirement`), after probing each instance's Dashboard
  once.
- On the server, the bridge service keeps running until its owner stops it: the
  Linux user unit `hermes-bridge.service`, the macOS LaunchAgent
  `dev.xpetalab.hermes-console.bridge`, or the Windows tasks
  `HermesConsole-MobileBridge` and `HermesConsole-Restart-MobileBridge`. The
  app shows how to remove it (the setup helper's `--retire-bridge` /
  `-RetireBridge` line); it does not remove it itself.

The Dashboard should run as a **service** (systemd user unit, LaunchAgent or
Scheduled Task), not as a manual process, or `hermes update` will take it down.
Hermes ships no service for the Dashboard itself; the published setup command
(`hermes-dashboard-setup`) creates one (systemd user unit, launchd job or
Scheduled Task).

## 5. Setup helper

The app ships no setup scripts. `HermesSetupCommands`
(`lib/core/services/hermes_setup_commands.dart`) holds the helper's four lines
per system (set up, show the code again, a new Dashboard sign-in, retire the
bridge); a test pins them so the app and the helper cannot drift apart. If the
helper's URL or arguments change, change them there. The pairing link
(`hermes://pair`) is the format of the older helper: it carries the address and
a key and, when known, the Dashboard sign-in (`dash_user`, `dash_pass`); the app
shows what a link sets up before saving anything. The Dashboard-only flow needs
no helper and no link: see [server configuration](CONFIGURATION.md).

## 6. On-device neural voice (TTS, models from GitHub releases)

The voice that reads replies can be neural and fully on-device (no cloud, no key)
through `sherpa_onnx` and a Piper/VITS model downloaded at runtime.
`sherpa_onnx` 2.x is held back because it removed the eSpeak phonemizer
required by these Piper voices.

| What | Value | Where |
|---|---|---|
| Voice catalogue | id/url/dirName/onnxFile | `kNeuralVoices` in `tts_model_manager.dart` |
| Model source | the sherpa-onnx `tts-models` release (`.tar.bz2`) | `_ttsRelease` |
| Synthesis engine | `OnDeviceNeuralTtsEngine` | `tts_engine.dart` |

Each voice is one `.tar.bz2` with `<voice>.onnx`, `tokens.txt` and
`espeak-ng-data/`. It is downloaded with progress to disk and extracted in an
isolate. **Fail soft:** if the chosen voice is not downloaded, the app falls back
to the system voice (`DeviceTtsEngine`). To add a voice, add an entry to
`kNeuralVoices` and check that the URL exists in the release and that
`dirName`/`onnxFile` match the archive. The native libraries come from the
plugin and add roughly 30 MB per ABI, so publish as an AAB / split-per-ABI APKs,
never a universal APK.

---

## Checklist: "Hermes changed something, what do I touch?"

- A Dashboard endpoint -> `connection_manager.dart` and the typed client that
  uses it.
- A JSON-RPC method of `/api/ws` -> `tui_gateway_client.dart`.
- A port -> `SavedConnection` and `instance_edit_screen.dart` (9119 Dashboard;
  8642 is the retired Gateway).
- The helper's lines -> `hermes_setup_commands.dart` (and its test).
- The shape of a payload -> the matching `*.fromJson` (parse defensively).
