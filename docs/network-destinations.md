# Network destination verification

The exact host policy below is read by `tool/rtb/apk_destinations.py`; no wildcard
matches are permitted. These hosts are derived from `lib/core/services/voice/`
and `lib/core/services/huggingface_client.dart`. Redirect destinations must be
investigated independently; an unlisted redirect is not automatically trusted.

<!-- allowlist:start -->
- github.com | Sherpa voice model releases.
- huggingface.co | Model catalog and downloads.
<!-- allowlist:end -->

The owner's tailnet Dashboard hostname is configured at runtime, not embedded in
the APK. Supply its exact hostname with `--dashboard`; never commit it or a
capture. Other app features can contain or access additional endpoints (for
example embedded media, optional cloud TTS, Petdex, and user-entered links).
An unexpected result requires investigation, not automatic permission.

## Static inventory

Run `python tool/rtb/apk_destinations.py static path/to/candidate.apk`.
The tool searches dex, compiled resources, assets, res entries and native
libraries for hostname-shaped ASCII and UTF-16LE literals. It prints every
matched hostname and exits 1 if any is outside the policy, 2 on errors or scan
limits. Entries over 128 MiB or selected entries over 512 MiB total fail closed.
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
