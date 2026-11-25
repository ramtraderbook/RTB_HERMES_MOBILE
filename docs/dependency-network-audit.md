# Dependency and network audit

Baseline: Console 8f87e2c2ef02ac642d6b650545a720dba8a03730, Hermes 8545feeb1a53fc73375dfa98cf65cafadba66bf0, Engram v3.7.2 (c6ba9e3c0e98ffa0d5591481d8670a575e7b70b0). This is source inventory, not a traffic capture or release approval. Dispositions are planned: keep, strip, opt-in with explicit consent, or P2 (defer and review). Versions below are from the pinned Console pubspec.lock.

## Executed RTB disposition and transport policy

F1 disabled Nous onboarding and remote Petdex, stripped LiteRT local chat and disabled the assistant services. RTB uses applicationId `com.rtb.hermes.mobile` and external `RTB_KEY_PROPERTIES` signing. HTTPS and WSS are required except that HTTP is allowed only for `127.0.0.1` or `localhost` SSH tunnels; the release network security configuration enforces the same cleartext boundary. The inventory below records baseline dispositions, not a claim that all P2 reviews are complete.

## Android identity and manifest

Evidence: android/app/build.gradle.kts and android/app/src/main/AndroidManifest.xml. Baseline application ID dev.xpetalab.hermesconsole (replaced for RTB as noted above); namespace com.hermesagent.hermes_android; QA suffix .qa; release requires key.properties; minSdk 24, target 36, Java 17.

| Surface | Disposition |
|---|---|
| INTERNET, ACCESS_NETWORK_STATE | keep for configured Dashboard |
| USE_BIOMETRIC | opt-in with explicit consent |
| RECORD_AUDIO, MODIFY_AUDIO_SETTINGS | opt-in with explicit consent for voice |
| CHANGE_NETWORK_STATE, CAMERA | P2: justify or strip |
| POST_NOTIFICATIONS, POST_PROMOTED_NOTIFICATIONS | opt-in with explicit consent; review promoted notifications in P2 |
| FOREGROUND_SERVICE: dataSync, remoteMessaging, microphone, mediaPlayback | keep only justified types; microphone/media use opt-in with explicit consent; review remoteMessaging in P2 |
| RECEIVE_BOOT_COMPLETED and HermesAutomationRebootReceiver | P2: justify automation and exported boundary or strip |
| WRITE_EXTERNAL_STORAGE maxSdk 28 | P2: verify necessity or strip |
| READ_PHONE_STATE, READ_EXTERNAL_STORAGE | strip (manifest tools:node="remove") |
| Exported components and hermes://pair, hermes://plugin, hermes://skill deep links | keep only with validated input and authorization; P2 exported-component review |
| HermesVoiceInteractionService, HermesVoiceInteractionSessionService | opt-in with explicit consent; P2 exported and permission-boundary review |
| HermesAssistantRecognitionService | AndroidManifest.xml:163-165: exported=true without android:permission; F1 must guard or remove |
| HermesNewChatTileService, HermesVoiceChatTileService, HermesCameraChatTileService | exported with BIND_QUICK_SETTINGS_TILE; review exposure |
| VIBRATE | review necessity |
| allowBackup=false, usesCleartextTraffic=false | keep |

## High-surface dependencies

Evidence: pubspec.yaml:43,51,81,83,94,102-103,107 and assets/novnc/. Locked versions: webview_flutter 4.14.1; webview_flutter_android 4.14.1; flutter_webrtc 1.6.2+hotfix.3; whisper_ggml_plus 1.5.2; sherpa_onnx 1.13.2; dartssh2 2.18.0; url_launcher 6.3.2; home_widget 0.9.3; flutter_local_notifications 18.0.1; flutter_foreground_task 9.2.2; flutter_secure_storage 10.3.1.

Native dependencies (android/app/build.gradle.kts:114-124): desugar_jdk_libs 2.1.4, glance-appwidget 1.1.1, core-ktx 1.17.0, work-runtime-ktx 2.11.2, webkit 1.15.0; JitPack audioswitch is transitive.

| Dependency or asset | Disposition |
|---|---|
| webview_flutter, webview_flutter_android | P2: restrict navigation and assess necessity |
| flutter_webrtc | opt-in with explicit consent for external live voice |
| whisper_ggml_plus, sherpa_onnx | opt-in with explicit consent for voice and model downloads |
| dartssh2 | opt-in with explicit consent; optional admin SSH off by default |
| url_launcher | keep with explicit user action and scheme validation |
| home_widget | P2: review data exposure or strip |
| assets/novnc | P2: review remote desktop surface or strip |

## Network destinations

Source references indicate possible destinations, not proof of observed traffic. No secrets, addresses or hostnames are recorded.

### Dialed by code

| Destination | Evidence / disposition |
|---|---|
| Configured Dashboard | connection_manager.dart; HTTPS/WSS, with HTTP restricted to loopback tunnels |
| ElevenLabs | lib/core/services/voice/tts_engine.dart around 1236; opt-in with explicit consent |
| Petdex | https://assets.petdex.dev; lib/core/companion/data/petdex_remote_service.dart:67,88,140 fetchManifest/downloadPetZip, called by lib/core/screens/companion/petdex_gallery_screen.dart:115,155; strip in F1, P2 opt-in with consent. assets/companions/README.md:32 is outdated |
| OlliteRT | lib/core/services/litert_engine.dart:30: GitHub releases and loopback 127.0.0.1:8000 probing, colliding with RTB-Flow Data on this host; strip with LiteRT |
| Hugging Face | lib/core/services/huggingface_client.dart:87; opt-in with consent |
| Sherpa GitHub releases | lib/core/services/voice/stt_sherpa.dart:97 and lib/core/services/voice/tts_model_manager.dart:58; opt-in with consent |
| OpenAI-compatible TTS | api.openai.com/v1; lib/core/services/voice/tts_engine.dart:1438; opt-in with consent |

### URL only

| Destination | Evidence / disposition |
|---|---|
| Upstream site, Play and release links | lib/core/screens/about_screen.dart:28-29 includes hermes.xpetalab.dev; user-directed links, keep only with explicit user action |
| Nous portal | lib/core/screens/onboarding/manual_connect_page.dart:247, lib/core/services/server_warmup.dart:43; disabled in F1 (D-04: never a mandatory path); owner may re-enable later by explicit decision |

No Firebase, crash reporting or analytics found in the audited source inventory; verify dependency graph and actual traffic in F1.

## Version compatibility and contract plan

Console E2E pin in tool/e2e/hermes_pin (c8173e03…) differs from production Hermes 8545feeb. F1 must verify the dependency graph and add contract tests against recorded 8545feeb fixtures, including authentication, gateway, profiles and session schemas. F2 must run authorized live checks CON-01..05, CHAT-01..05 and BOT-01 against the production baseline without unsafe mutation. F5 must define and test the bridge against the Engram v3.7.2 contract, with identity, isolation and safe read-only historical access verified before enabling recall. Code compatibility is not live verification.
