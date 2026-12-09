# F5 — RTB memory bridge (design)

Status: implemented and deployed on the default profile (2026-11-26); see "State after Judgment Day F5 round 1" and docs/f5-change-batch.md.

## Components

1. **Engram RTB** — the official Engram binary (v3.7.2, already installed for the historical store) started as a **separate process** with its own environment:
   - `ENGRAM_DATA_DIR` = a new directory used only by RTB (never the historical `%USERPROFILE%\.engram`);
   - `ENGRAM_PORT` = a dedicated loopback port (not 7437, which is the historical store);
   - `ENGRAM_HTTP_TOKEN` = a random Bearer token, stored owner-only, never in the repo.
   No fork, no second engine (spec 449, 59/61). The historical store is never opened, migrated or targeted (153, 691, 885–886). Engram Cloud stays off and nothing is copied or synced from the historical store (693).
2. **`rtb_memory_bridge`** — a standalone Hermes plugin (`plugin.yaml` + `register(ctx)`), enabled per profile through `plugins.enabled`, registering its own toolset with `ctx.register_tool` (Hermes 8545feeb: `hermes_cli/plugins_context.py:272–305`). It does **not** replace a profile's existing `memory.provider` (892) and does not publish from `sync_turn` / `on_memory_write` hooks (one publication path, no double publication).
3. **Bridge state store** — a small SQLite file owned by the bridge for ACL, outbox, idempotency IDs and audit only (541); it never stores copies of all observations.
4. **App** — the "Memoria unificada" screen talks to the bridge surface exposed through Hermes (557), never to raw Engram (511).

## Behaviour

- **Fail closed (504):** the bridge refuses to start or to serve tools unless it has an explicit RTB endpoint and token and the store identity matches.
- **Store identity (673, 885):** the store identity is Engram's `/health` `instance_id`, pinned as the required `store_id` in bridge.json at provisioning; every connect re-checks it and a mismatch or an unpinned config blocks all calls and the outbox. There is never a fallback to another store.
- **ACL (596, 667, 899):** each profile has `read_domains`, `write_domains` and a publication mode (`off` | `explicit` | `review`), configured by the owner in bridge config, never inferred from Git directories. The router checks profile identity from Hermes's session context for every call; the model may suggest sources, the router decides. Raw Engram tools are never exposed to bots.
- **Publication filter (479):** before an outbox write the content is checked against secrets (tokens, keys, passwords, auth material), private markers, size limits and trivial content; rejected items are reported to the caller, not published.
- **Outbox (673, 883):** durable entries with an idempotency key, exponential backoff, size limits, visible status (pending / failed / published) and reconciliation after recovery. New bridge publications first use the queued key as Engram’s `operation_id`; only a typed observation conflict permits a versioned, framed hash of the key and exact content including provenance. The client derives a deterministic session ID from the chosen operation ID. Before downgrade, drain and reconcile the outbox: a conflicting first key belongs to another payload, so an older bridge fails closed rather than replaying the distinct provenance. The queued key and topic remain unchanged, so different provenance can update the same topic while exact retries reuse the operation ID. An exact retry returns the original observation without creating a second observation or an extra revision. Publication attempts made by an older unkeyed bridge are not retroactively covered by Engram’s operation ledger; check ambiguous items before rollout.
- **Owner queue scope:** dashboard status retains the legacy owner-only `outbox` and adds `outbox_all` and `outbox_by_profile`, including profiles with stored entries that are no longer configured. Non-owner status stays profile-scoped.
- **Failure history:** each outbox entry retains its last five delivery failures, including attempt number, UTC timestamp, exception class and a maximum 200-character sanitized message. Messages retain only a small diagnostic vocabulary and redact other text to avoid persisting credentials; this can obscure useful detail. Success clears the current error but not this history. Existing databases gain the history column additively on startup; earlier failures cannot be reconstructed. Profile status includes only that profile's history; owner dashboard status includes all profiles.
- **Provenance (873, 677):** each observation records profile, session, time, domain and a reference to the original Hermes conversation; the original history stays in Hermes. Corrections, disputes, archive and deletion requests are recorded as audited operations with an authorized actor; destructive actions need confirmation (557).
- **Unavailable store (673):** tools return "memoria compartida temporalmente no disponible"; writes go to the outbox.

## Engram 3.7.2 HTTP contract (probed on a temporary instance)

`GET /health` (returns `instance_id`, used as the store identity), `POST /sessions`, `POST /observations` (upsert by `topic_key`), `GET /observations/{id}`, `GET /search?q=&project=`, `GET /observations/recent?project=`, `GET /context?project=`.

**Risk:** `ENGRAM_HTTP_TOKEN` protects only deletes, export and import; writes (`POST /observations`) are accepted without the token. Engram RTB therefore listens on loopback only, and the bridge is its only writer by convention and configuration; local processes run under the single owner account (spec §5.3 isolation limit). Bots never get raw Engram tools (511).

## Testing (827)

All bridge tests run against a **temporary Engram**: a fresh temp data directory, a free loopback port and a random token, started and stopped by the test harness. No real or private data in fixtures. The historical store and port 7437 are never touched by tests.

## State after Judgment Day F5 round 1 (K1-K12)

- One shared operational database `bridge-state.sqlite` next to `bridge.json` (WAL, busy timeout): outbox for all profiles (atomic 60 s leases, quota excludes published rows), lifecycle state of observations (archived, disputed, corrected, deletion_requested) and an audit table written in the same transaction.
- `store_id` is required; the bridge never accepts an unpinned store. Store URL only `http://127.0.0.1:<port>`; the token comes from an owner-only file (`token_file`) or an environment variable.
- Provenance is one JSON line (`rtb-provenance:`); the model's source is a filtered `claimed_source` (secret filter, 256 bytes).
- Dashboard routes require the session user to be listed in `owner.dashboard_users` (403 otherwise); the service cache retries failures and reloads a changed config.
- Status and search reconcile pending items after the store comes back.

## Production (separate, owner-approved batch: `docs/f5-change-batch.md`)

- Choose the Engram RTB data directory, port and token location; create the service the same way as existing services; §19 backup first; rollback = stop the RTB Engram service and disable the plugin on the profiles (historical store untouched).
- Enable the plugin on the profiles the owner selects, with their domains and publication modes.

## Open decisions for the owner (at batch time)

1. Data directory and port for Engram RTB.
2. Which profiles get the bridge, their read/write domains and publication mode (default `explicit`).
3. Whether Hermes General may read every domain (default: yes, read-only) and whether any bot may publish without review.
