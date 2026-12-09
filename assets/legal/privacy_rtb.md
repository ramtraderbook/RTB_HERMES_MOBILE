# RTB Hermes Mobile privacy policy

RTB Hermes Mobile connects to a self-hosted Hermes server you configure, including over your tailnet or local network. Your messages and chosen attachments go to that server; its operator controls its configuration and retention, including any model, search or tool providers it uses.

## Data on your device

Connection settings, drafts, notification state and downloaded voice models are stored on your device. Credentials are stored in Android Keystore-backed secure storage. You can remove local data through available app controls, Android storage settings or uninstalling the app. Server data is controlled by its operator; supported conversation deletion requests are sent to that server.

The app has no developer-operated account, analytics, advertising or telemetry. The developer does not receive conversations, credentials or crash reports.

## Voice and permissions

Microphone use starts when you choose dictation or conversation. On-device voice engines process audio locally; Android system recognition may use its configured provider, and a chosen remote engine sends audio or text to that server or provider. GPT-Live, when enabled by the server and selected, connects audio to its voice provider. Continuing voice outside the app requires a separate choice and a persistent notification.

The camera is used when you scan a QR code or choose to capture a photo. QR scanning is on-device. Photos and documents you choose are sent to your configured server when you send them.

## Notifications and network

Notifications are generated locally, without Firebase, FCM or a push relay. Background listening is optional and off by default. A user-started turn can use a foreground service and a bounded completion check; these do not run under App Lock. Delivery depends on connectivity and Android background restrictions.

Optional features can contact external services: selected cloud speech providers, consented rich embeds, pages you open, and model downloads from GitHub or Hugging Face. Downloads do not contain conversation content, attachments or credentials. Websites and providers process data under their own terms. Skills searches go to your Hermes server, which consults its configured sources.

The app supports HTTPS and warns about unencrypted connections. Android cloud backup is disabled.
