# Network destination verification

The machine-readable policy is `tool/rtb/apk-destinations-policy.json`, read by
`tool/rtb/apk_destinations.py`; no wildcard matches are permitted. Each entry
requires a category, justification and source path. The lists below summarize
existing source-backed literals; they do not grant permission to follow redirects
or enable optional features.

Classification rule: a host is inert when the app's own `lib/`,
`android/app/src/`, and non-third-party `assets/` sources do not build or
request its URL, and its searchable package and engine occurrences are only
comments, documentation, licenses, attribution, error/help strings,
namespaces, or test fixtures. Record one representative source path. A host
used in a runtime request by a package or bundled script remains suspicious
and unclassified, unless the application explicitly overrides that default
with local assets and enforces a network-denying CSP. The local
`appassets.androidplatform.net` WebViewAssetLoader host is classified automatic
but is served from app assets, not the network.

<!-- allowlist:start -->
- github.com | Model and voice downloads: lib/core/services/voice/tts_model_manager.dart and lib/core/services/litert_engine.dart.
- huggingface.co | Model catalog and downloads: lib/core/services/huggingface_client.dart.
<!-- allowlist:end -->

### User-initiated or optional

<!-- user-initiated:start -->
- petdex.dev | External gallery link: lib/core/companion/companion_links.dart.
- assets.petdex.dev | Optional Petdex downloads, disabled in RTB: lib/core/companion/data/petdex_remote_service.dart.
- hermes.xpetalab.dev | External About links: lib/core/screens/about_screen.dart.
- x.com | About social link opened externally on tap: lib/core/screens/about_screen.dart:263.
- hermes-agent.nousresearch.com | External documentation link: lib/core/widgets/dashboard_password_help.dart.
- api.elevenlabs.io | Optional cloud TTS: lib/core/services/voice/tts_engine.dart.
- portal.nousresearch.com | Optional onboarding link: lib/core/screens/onboarding/manual_connect_page.dart.
- www.youtube-nocookie.com | Consented embeds: lib/core/widgets/chat/embeds/embed_detector.dart.
- player.vimeo.com | Consented embeds: lib/core/widgets/chat/embeds/embed_detector.dart.
- www.instagram.com | Consented embeds: lib/core/widgets/chat/embeds/embed_detector.dart.
- assets.pinterest.com | Consented embeds: lib/core/widgets/chat/embeds/embed_detector.dart.
- www.tiktok.com | Consented embeds: lib/core/widgets/chat/embeds/embed_detector.dart.
- platform.twitter.com | Consented embeds: lib/core/widgets/chat/embeds/embed_detector.dart.
- open.spotify.com | Consented embeds: lib/core/widgets/chat/embeds/embed_detector.dart.
- www.openstreetmap.org | Consented embeds: lib/core/widgets/chat/embeds/embed_detector.dart.
- www.google.com | Consented embeds: lib/core/widgets/chat/embeds/embed_detector.dart.
<!-- user-initiated:end -->

The owner's tailnet Dashboard hostname is configured at runtime, not embedded in
the APK. Supply its exact hostname with `--dashboard`; never commit it or a
capture. Other app features can contain or access additional endpoints (for
example embedded media, optional cloud TTS, Petdex, and user-entered links).
An unexpected result requires investigation, not automatic permission.

### Automatic

The automatic list above includes model and voice download destinations. The
Dashboard host is configured at runtime by `lib/core/services/connection_manager.dart`
and may be supplied exactly with `--dashboard`; it is not embedded in the APK.

## Static inventory

Run `python tool/rtb/apk_destinations.py static path/to/candidate.apk`.
The tool searches dex, compiled resources, assets, res entries and native
libraries for ASCII and UTF-16LE HTTP(S) or WS(S) URL literals with DNS-shaped
public suffixes (not a public-suffix-list validation). It prints deduplicated
hosts as automatic, user-initiated, inert, or unclassified. Inert literals are
accepted only with recorded source evidence and are not permitted dynamically.
Unclassified hosts fail
the gate; classify them only with source evidence. Exit 2 indicates errors or
no URL coverage. Entries are streamed with a 128 MiB per-entry limit and a
120-second overall scan budget; truncation or a time limit fails the scan.
When `assets/flutter_assets/kernel_blob.bin` is present, the scanner skips it
and the two Flutter snapshot data files as debug-only, reporting each skip on
stderr. Debug detection uses the kernel blob presence only; the manifest's
debuggable flag is not inspected. A debuggable APK without a kernel blob is
scanned without these exclusions. This debug inventory excludes those artifacts
and is not equivalent to scanning a release APK.
Release examples classified inert include the provider, MCP, vault, connection,
Mattermost and Matrix form hints; the policy records their source locations.
These hints are not automatically requested. A user can still explicitly enter
an address shown in a hint.

A literal is not proof of a connection: examples, package names, namespaces and
third-party strings can cause findings. Conversely this heuristic cannot prove
absence of dynamically constructed, encoded, compressed, or IP-only endpoints.
Review findings and record limitations; do not treat a static pass as live proof.

## Owner live capture (CON-05)

On the phone, install the signed candidate and use PCAPdroid restricted to the
candidate app, without TLS decryption or payload capture. Capture a bounded test
covering Dashboard connection and the intended model/voice download workflows;
record candidate identity, time, exercised features and capture coverage. Export
only a host list locally after inspecting the export; remove paths, queries,
credentials, payloads, and other apps' data. Do not upload raw captures. Where
DNS is encrypted, cached or IP-only, host attribution may be incomplete: note
that and investigate unresolved connections separately; an empty or incomplete
capture is not a pass. Convert the reviewed list to a UTF-8 JSON array of host
strings (`["github.com"]`) or CSV with exactly a `host` header and one hostname
per row. Keep this sensitive file outside the repository. Run:

`python tool/rtb/apk_destinations.py dynamic path/to/hosts.json --dashboard YOUR_DASHBOARD_HOST`

Exit 0 means the supplied nonempty list matched exactly; exit 1 lists unexpected
hosts, and exit 2 means invalid input. Review redirects and unresolved IPs before
claiming coverage. Delete private capture material according to owner policy.

## Invalid TLS phone check (CON-02)

The owner uses a controlled test Dashboard endpoint with an expired, untrusted or
hostname-mismatched certificate, keeping the production endpoint untouched.
On the signed candidate, attempt HTTPS connection to that endpoint and record
candidate identity, certificate fault and the visible result without credentials.
PASS requires the app to refuse the connection, show an error or remain offline,
not offer a bypass, and not transmit authenticated requests or silently fall
back to cleartext. Confirm the normal valid-certificate endpoint still connects.
Any bypass, successful authenticated request, downgrade, or inability to observe
the result is not PASS. The owner performs and records this phone check; this
procedure is not evidence that it has already passed.
