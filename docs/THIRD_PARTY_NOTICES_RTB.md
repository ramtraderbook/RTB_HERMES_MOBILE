# RTB Hermes Mobile additions

RTB Hermes Mobile is GPL-3.0-only, © 2026 RTB (ramtraderbook), derived from Hermes Console.

F1 must preserve Console's `LICENSE`, `NOTICE`, `LICENSES/`, `REUSE.toml`, `ASSET_PROVENANCE.md` and `THIRD_PARTY_NOTICES.md` verbatim, never overwritten. This draft is an additive appendix to the inherited notices, not a replacement; integrate it without overwriting the upstream file.

Console copyright © 2026 XPeta Lab. Its inherited notice preserves MIT attribution to rusty4444/hermes-android contributors, base commit 5f9baafe349f960817041a44ce8d80b87fbb9f2d. The original repository URL, https://github.com/rusty4444/hermes-android, now redirects to https://github.com/rusty4444/ares. Preserve the complete upstream notice and license texts. Mermaid is MIT, model-viewer Apache-2.0; webview_flutter BSD-3-Clause. noVNC is MPL-2.0, except pako MIT and DES LicenseRef-noVNC-DES.

## Neural R branding

The Neural R mark and its launcher, splash, and store derivatives are © 2026
RTB (ramtraderbook), GPL-3.0-only. See `ASSET_PROVENANCE.md` for source and
hashes. The inherited Console artwork and its notices remain in the repository.

## rusty4444/ares

Portions adapted from [rusty4444/ares](https://github.com/rusty4444/ares),
MIT, copyright © 2026 Sam Russell and contributors:

- Collapsible `<details>` rendering (`rich_blocks` `_details`, commit `43eae859`)
  in `lib/core/widgets/chat/chat_markdown_body.dart`.
- Live agent status halo and state precedence concept (commit `ec646910`) in
  `lib/core/bots/agent_live_status.dart` and `living_bot_face.dart`.
- Context meter layout (commits `8b67fd1e`, `3dd1ae15`, `015de388`) in
  `lib/core/widgets/session_context_usage.dart` and `console_composer.dart`.

```text
MIT License

Copyright (c) 2026 Sam Russell and contributors

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

## REUSE annotations

The authoritative complete path-to-SPDX and copyright mapping is Console's preserved `REUSE.toml` at 8f87e2c2ef02ac642d6b650545a720dba8a03730; overrides take precedence.

| Paths | SPDX | Copyright |
|---|---|---|
| project source, docs, tests and build paths including `lib/**`, `docs/**`, `android/app/**`, `*.md` | GPL-3.0-only | 2026 XPeta Lab |
| `THIRD_PARTY_NOTICES.md` | GPL-3.0-only AND MIT | XPeta Lab; rusty4444 and hermes-android contributors |
| `android/gradle/wrapper/**`, `android/gradlew*` | Apache-2.0 | 2015 original authors |
| `assets/fonts/**` | OFL-1.1 | respective font authors |
| `assets/fonts/HermesSymbols*.ttf`, `assets/fonts/MaterialSymbols-LICENSE.txt` | Apache-2.0 | Google LLC |
| `assets/viewers/mermaid.min.js`, `assets/viewers/mermaid-LICENSE.txt` | MIT | Knut Sveidqvist and Mermaid contributors |
| model-viewer, Draco and Basis files in `assets/viewers/` | Apache-2.0 | Google and model-viewer contributors; Draco Authors; Binomial and Basis contributors respectively |
| `assets/mascot/*.webp` | CC0-1.0 | XPeta Lab |
| `assets/mascot/LICENSES.md` | GPL-3.0-only | XPeta Lab |
| `test/fixtures/contract/{gateway-contract.openrpc.json,hosted-rooms.json}` | MIT | 2025 Nous Research |
| `lib/core/widgets/provider_logo_glyphs.dart` | CC0-1.0 | Simple Icons contributors |
| `assets/companions/**` | CC0-1.0 | XPeta Lab |
| `assets/novnc/core/*.js`, `core/decoders/**`, `core/input/**`, `core/util/**`, listed crypto files and MPL license files | MPL-2.0 | noVNC Authors |
| `assets/novnc/core/crypto/des.js` | LicenseRef-noVNC-DES | AT&T Laboratories Cambridge; Widget Workshop; Jef Poskanzer |
| `assets/novnc/vendor/pako/**` | MIT | Vitaly Puzrin |
| `assets/novnc/bridge.html`, `null-origin-socket.js`, `ws-relay.html` | GPL-3.0-only | XPeta Lab |
| `lib/core/browser/hermes_preview_engine.g.dart` | MIT | 2025 Nous Research |
| `lib/core/browser/agent_preview_act.dart` | GPL-3.0-only AND MIT | XPeta Lab; Nous Research |
| `lib/core/widgets/provider_logo_glyphs_lobehub.dart` | MIT | 2023 LobeHub |
| `lib/core/widgets/link_brand_glyphs.dart` | CC0-1.0 AND MIT | Simple Icons contributors; Nous Research |
| `docs/badges/google-play-*.png` | LicenseRef-Google-Play-Badge | Google LLC |
| `docs/badges/obtainium.png` | GPL-3.0-only | Obtainium contributors |
| `assets/chat_icons/*.webp` | MIT | Generative Icons (LottieFiles); frame strips XPeta Lab |
| `assets/chat_icons/LICENSE.txt`, `SOURCES.json`, `atlas.json` | GPL-3.0-only | XPeta Lab |

Other reference repositories in the upstream inventory are ideas only. Before distribution record copied paths, revisions, licenses, attribution and modifications; verify all obligations and dependency notices.
