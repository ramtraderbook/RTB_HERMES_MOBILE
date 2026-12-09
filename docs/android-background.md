# Android background behavior

Routines and agent runs execute on the VPS, not on Android, so backgrounding, closing or force-stopping the app does not itself stop server work. Results depend on the VPS and its persistence remaining available. Reconnect to retrieve server-side results; live-device recovery is pending the owner's phone test.

The minimum guarantee is that results persist on the VPS and are visible on reopening: every routine run is stored by Hermes cron (run history read by `CronRepository.listRuns` and the cross-profile job list by `CronRepository.listJobsForScope`, `lib/core/services/cron_repository.dart`) and delivered to its session or channel; the **Recent results** inbox (`lib/core/screens/recent_results_screen.dart`, F7 T7) lists the latest runs of every routine across profiles, newest first. `lib/core/screens/activity_screen.dart` is the Dashboard log viewer, not this inbox.

## Same-second routine runs

Legacy Hermes can overwrite one output when two attempts of the same job finish in the same second. The app cannot recover overwritten content or reliably associate timestamp-only rows with an attempt. A notification preview is withheld when another history row shares the output's second; this does not repair the server history. Durable attempt IDs and timestamps in output filenames, persisted across retries and returned with history rows, still require server-side implementation. The isolated contract model under `tool/rtb/run02/` demonstrates that naming scheme; it is not integrated into Hermes. The installed Hermes is unchanged.

## Notifications

Local notifications depend on the app receiving events (`lib/core/services/notifications/notification_service.dart`); the optional foreground listener uses `flutter_foreground_task` (`lib/core/services/notifications/background_listener.dart`). Neither promises instant delivery after force-stop, under manufacturer battery restrictions, or while Tailscale is disconnected. No push relay is enabled by default. Telegram can remain an alert channel if the owner configures it separately.

The listener retains legacy Cron discovery as the authority. When it observes a new terminal execution, it also checks the profile's Inbox for additional unread runs, using a bounded 200-item window and retrying unresolved statuses before a neutral notification. A full window is not backfilled. The supplement needs an available listener gateway; it does not replace legacy discovery or guarantee catch-up after force-stop.

The owner can grant Android notification permission and, if appropriate, exempt the app from battery optimization. These settings can help but do not override force-stop or guarantee delivery. Enable a foreground service only by choice; Android may require a persistent notification. Check the device manufacturer's background settings too.
