# RTB Hermes Mobile — user guide

Your Android client for your own Hermes server. Everything runs on the VPS; the phone shows, asks and
approves. It works over your private Tailscale network only.

## First connection

1. Install Tailscale on the phone and sign in to your tailnet.
2. Install the RTB Hermes Mobile APK (check its SHA-256 against the release notes).
3. Open the app → Connect → enter the Dashboard address (`https://<host>.<tailnet>.ts.net`) → sign in with
   your Dashboard account. Plain HTTP to another address is refused on purpose.

## Bots

- **Bots** lists every Hermes profile; Hermes General is the main one.
- **New bot** creates a fresh profile: its own personality, memory and chat, with no copied memory,
  credentials or skills unless you opt in under Advanced.
- Rename shows what changes first. Archive hides a bot on this phone only. Delete asks you to export
  first and to type the bot's name.
- A bot's profile shows its effective capabilities and its Shared memory settings.

## Chat

Text, attachments (images up to 25 MiB, other files up to 8 MiB, executables refused), voice dictation,
stop, approvals. Long answers, tables, code and generated files open in safe viewers; saving a file asks
where to store it.

## Teams and delegation

- **Bots → Teams**: group any number of bots into a logical team (stored on this phone only), with a
  coordinator (Hermes General by default). A team shows its members, their Kanban tasks (status, block
  reason, latest summary, failed attempts) and opens each member's chat.
- Native rooms hold 2–6 bots; larger teams coordinate through Hermes General and Kanban.
- Who may delegate to whom is enforced by the server: a bot that tries to hand work to a bot it is not
  allowed to gets a refusal, whatever the app shows.

## Routines

- **Routines** (Hermes cron): create, edit, pause, resume and delete. Each routine has its own timezone
  (empty = the server's; America/Guayaquil is one tap away).
- Retrying a create after a network error does not create a duplicate.
- The editor reminds you that routines only report (shopping never buys, trading never opens or closes
  positions) and that web and mail content is data, not orders; the safety rule is added to the prompt.
- **Recent results** (inbox icon) lists the last run of every routine across bots, newest first —
  everything that finished while the phone was closed is there when you reopen the app.

## Notifications

- Settings → Notifications: alerts per event type, background listening, battery exemption.
- **Silence**: mute specific bots and set quiet hours (crossing midnight is fine; equal start and end means
  all day). Silenced notices arrive without sound or vibration and stay in the inbox. Failures and
  approval requests always alert.
- Lock screen shows only the app name by default; message content stays hidden.
- Android cannot guarantee instant notices after a force-stop, under aggressive battery saving or with
  Tailscale disconnected; the result is always on the server and in Recent results.

## Shared memory

Bots publish to collective memory according to their profile settings. In the bot profile, open
**Advanced → Bot card → Shared memory**. Enter the search text and domain (for example, `general`),
then tap **Search** or submit from the search field using the keyboard. Open a result to see where it
came from. The owner can archive a note or request deletion with confirmation. Native per-bot
memories stay with each bot.

## When something fails

- "Server unreachable": check Tailscale on the phone, then ask the owner/agent to run the health check
  (`docs/operations-runbook.md`).
- Signed out (401): sign in again.
- Shared memory says "not allowed" (403): your Dashboard user is not registered as the memory owner.
