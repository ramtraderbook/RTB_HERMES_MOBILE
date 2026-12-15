# RTB Hermes Mobile 2.0.2

Adaptation to Hermes 1.0.4.

- Dashboard HTML auth without a session token: the client no longer depends on
  an embedded token and falls back to password, cookie or WebSocket ticket.
- Unsaved-reply notice: when the server reports the reply was not saved, the app
  says so and keeps the text locally instead of promising history recovery.
- Cron delivery verdicts: recent results and notifications distinguish finished
  runs from failed or unconfirmed deliveries; delivery failures always alert.
- Unfinished profile deletes are hidden from the active profile list with a
  recovery notice.
- Model catalog refresh on the server `model_catalog.changed` event.
- Kanban cards display the author attributed by the server.

Legacy servers keep their existing behavior.
