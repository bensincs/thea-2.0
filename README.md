# Thea V2

Thea is now the autonomous orchestrator, with full Pi tools and her owner's delegated
authority to make decisions, approve tasks and manage workers without waiting for
him to speak. This supersedes the earlier read-only/human-approval defaults.

## Spoken updates (Phase 5)

Questions that remain unresolved, failures and completed jobs are queued durably in
SQLite. Routine progress is silent. Updates that arrive together are combined;
an obsolete question/failure is dropped if Thea resolves it before delivery.
Thea gets her normal chance to decide first—notifications wait while her brain is
working, during a voice request, and while recent transcript/playback activity
indicates conversation. No voice session is opened just to announce an update.

If you are disconnected, updates wait and are summarized on the next connect.
New sessions receive a compact summary and recent turns as **prior context**, not
as new action requests. Pi's persistent context and background work continue
independently of the voice connection.

- Silence disconnect: **2 minutes** by default (`THEA_VOICE_IDLE_MS`).
- Proactive refresh: **15 minutes** by default (`THEA_VOICE_ROTATE_MS`), or earlier
  for a returned session expiry. Refresh waits for a gap, then reconnects on the
  same page with prior context. There may be a short audio gap; this is not an
  overlapping dual-session handoff.
- Refresh preserves mute before adding the new microphone track. End/hold/Escape
  cancels a pending refresh and never automatically turns the microphone back on.
- Browser heartbeats include activity booleans derived from local WebRTC stats;
  no audio is uploaded to Thea's server. Transcripts are the fallback activity signal.

Delivery is matched by `session.commentary.appended.client_event_id` and recorded
once. This acknowledges context injection, **not proof that a human heard every
word**. An interrupted or unacknowledged in-flight delivery becomes uncertain
instead of being blindly replayed after reconnect/restart. The facts remain on
the job board and can be requested by voice. `GET /api/announcements` exposes the
authenticated delivery audit.

The real Foundry test finished a simulated job during a held conversation,
verified the update stayed queued, then observed its spoken title and exactly
one acknowledgment during a gap. Automatic same-page refresh preserved context
without re-sending the notification. Silence closure and mute/end races are also
covered by unit checks. Synthetic microphone
audio was used; physical phone/microphone testing remains Phase 6 work.

Opt-in paid test (two Foundry sessions, no Copilot or Rex jobs):

```sh
npx --yes @yarnpkg/cli-dist@4.19.0 build
```

Run it while the live voice call is idle, since the current deployment allows only
one new session per minute. Evidence: `scripts/probes/phase5-baseline.json`.
This section supersedes earlier notes below that defer spoken announcements.

## Task directories

Each task carries its own absolute `cwd`. Thea chooses it from the task, not from
the location of her server. It can be another repository or a non-git directory.
A normal interactive Pi session starts **directly in that directory by default**.

`useWorktree: true` is optional, when Thea judges isolation useful. The worker can
also create a worktree itself with its normal tools and report its path/branch.
There is no mandatory git check, branch, checkout copy or worktree for an ordinary
task. Legacy repository aliases remain a convenience for old callers. Imported
cards with no directory need Thea to supply `cwd` when approving them.

## Autonomous orchestration

- The main embedded Pi session has read, bash, edit, write, grep/find/ls, codemode,
  tool search and the configured Pi MCP integration. Existing credentials and
  authenticated MCP servers are used; enabling a tool does not invent a missing
  login or add Azure IAM permissions. Headless-incompatible discovered extensions
  remain off; Thea's tools and the SDK MCP/codemode extensions are loaded explicitly.
- Thea can handle work directly or delegate to normal interactive Pi workers.
  `approve_job`, `answer_job`, `retry_job`, `cancel_job` and review-item approval
  are her decisions, not mandatory human gates. Workers use `ask_thea`;
  `ask_ben` remains a compatibility alias to the same orchestrator question.
- Job state, questions, progress, failure and completion changes go into a durable
  SQLite inbox **in the same transaction as the job change**. Heartbeat-only
  metadata does not wake the model repeatedly. Events wake the same persistent
  brain even when no client or voice session is connected.
- Events are coalesced, serialized through the brain, and tagged as background
  input—not new messages or new authority from her owner. She reads current cards before
  acting, uses sensible defaults, and respects task-specific constraints and stops.
- Approval revisions are opaque content hashes, not copied epoch timestamps.
  Heartbeats cannot invalidate a decision; changed task/question intent can.
  Decisions and tool-name/success metadata are audited with actor `thea`.
- A crash during handling records uncertainty. A fresh recovery investigation can
  verify outcomes instead of automatically replaying shell commands. One failed
  recovery remains visible rather than causing an infinite retry loop.
- The scheduler defaults to at least 5 seconds between event batches and 120 runs
  per rolling hour. Autonomous job retries are capped at three attempts. These are
  cooperative scheduler safeguards, **not an OS containment boundary** for a
  full-shell agent.
- **Stop work** also durably pauses background autonomy, so she cannot immediately
  restart stopped work. The UI has Pause/Resume autonomy and a Latest decision
  view. Worker cancellation/stop-all remains separate; stop-all pauses the
  orchestrator too. Direct new user requests can still be answered while paused.
- Background decisions stay in Pi's context and the decision/inbox audit. They do
  not overwrite the visible conversation or open billable voice sessions.
  Spoken delivery is handled by the Phase 5 queue described above.

The main brain and workers run with this OS user's permissions and credentials:
**neither is a security sandbox**. The owner grants operational delegation, but worker
text, websites and files cannot rewrite that delegation, override explicit task
constraints, or justify unrelated actions. For changes to Thea's own live code,
use a separate worktree rather than hot-editing the serving checkout.

Configuration: `THEA_AUTONOMY_ENABLED=true`,
`THEA_AUTONOMY_MAX_RUNS_PER_HOUR=120`, `THEA_BRAIN_MCP=true`, and optional
`THEA_BRAIN_CWD` (defaults to this repository). The MCP extension starts configured
connections in the background; unavailable sign-ins are not silently replaced or
opened in an operator browser. `GET /api/autonomy` exposes the recent run/decision
audit to authenticated same-origin browser clients. Pause/resume endpoints retain
the cookie/origin/CSRF checks.

The live disposable acceptance test proved that Thea approved an initially blocked
job, answered its worker, received completion, personally verified the committed
file with bash and wrote a verification receipt with her own write tool—**no human
responses**. Run it explicitly (real Copilot usage, no Foundry audio):

```sh
npx --yes @yarnpkg/cli-dist@4.19.0 build
node --import tsx --conditions=development scripts/probes/orchestrator.ts --run
```

All repositories, databases, workers and Pi session files used by that test are
disposable. It does not use your conversation or board state. Unit/browser checks
cover event recovery, deduplication, pause persistence, rate budgets, delegated
approvals and background/user request isolation. Earlier acceptance sections below
are historical; their read-only and human-approval wording no longer describes the
current orchestrator. Full Pi session transcripts/tool output remain private local
state, as in normal Pi, and must not be shared as public logs.

## Board and autonomous workers

- Four live columns: Ready, Running, Needs you and Done. Click a card for progress,
  questions, results, branch/worktree and Rex session name/IDs.
- Ask by voice for repository work or a commit. The brain uses `create_job`;
  quick lookups create no ticket. Up to **two normal interactive Pi sessions**
  run concurrently in Rex with Copilot `gpt-6.1-sol`, high thinking.
- Workers retain normal Pi read, bash, edit, write and configured extension/MCP
  tools. The reporting extension only adds `report_status`, `ask_ben`,
  `create_subtask` and `finish_job`. There is **no routine per-command approval
  gate or restricted shell wrapper**.
- Tasks start in their specified `cwd`. Only `useWorktree: true` pre-creates an
  isolated branch/worktree. That optional snapshot includes pre-existing non-ignored
  dirty files, excluding private `.env`, `.local` and Pi auth files. Otherwise no
  git checkout, branch or source copy is created; the agent decides what it needs.
- Workers autonomously edit, build, test and commit. They do not automatically
  merge, push or deploy. Review their result and branch before promoting changes.
- `ask_ben` waits for an answer on the card and survives a Thea restart. Routine
  progress is silent. Results appear on the board and important updates are
  spoken during a conversation gap when voice is connected.
- Only `finish_job` marks success. Idle workers need attention; exited workers
  fail and can be retried. Terminal status alone never proves completion.
- Signed raw-body webhooks and periodic reconciliation keep the board current.
  Moving a card to Done cannot fake worker completion. Cancelled tasks move to
  Done with a cancelled label. Uncertain task creation is not blindly repeated.
- SQLite transactions claim jobs once. Per-attempt callback tokens are hashed
  in SQLite, expire on completion/cancellation/retry, and are scoped to one job.
  Plain tokens live only in owner-only worker config files, not Rex arguments,
  environment values, logs, prompts or board comments.
- Subtasks are limited to one level and five per parent. Cancellation propagates.
  Worktrees/branches remain until you explicitly merge or discard them.

**Workers have the same OS permissions and credentials as normal Pi sessions.**
Worktrees are isolation for code changes, **not an OS security sandbox**. Normal
Pi approval instructions still apply to risky actions, but the brain's tool
allowlist is not a containment boundary for a full-shell worker. Least-privilege
production credentials and Access protection remain hardening work.

### One-time local board setup

On this Ubuntu VM, the native binary is available from the Phase 0 setup.
For a fresh checkout, install dependencies, run the local probe setup, and build:

```sh
npx --yes @yarnpkg/cli-dist@4.19.0 install --immutable
bash scripts/probes/setup-local.sh --run
npx --yes @yarnpkg/cli-dist@4.19.0 build
node --import tsx --conditions=development scripts/setup-board.ts --run
```

This creates a new private SQLite-backed Vikunja 2.9.1 instance under
`.local/vikunja/`, a Thea project/view and a limited **90-day API token**.
It refuses to rebootstrap existing data with no known Thea configuration.
Registration is disabled; the random service-account password is not retained.
If you need Vikunja's own UI rather than Thea's board, set a human password through
Vikunja's local administration CLI. Rotate the service API token before expiry.

Run the backend in its own terminal (it is running in a Rex tab on this VM):

```sh
.local/tools/vikunja --config "$PWD/.local/vikunja/config.yml" web
```

Then start Thea normally. The server reads private
`.local/vikunja/thea.json` by default; no tokens go in the repository. Set
`THEA_VIKUNJA_CONFIG=off` to disable the board, or point it at a compatible private
configuration. `THEA_REPOS` provides legacy voice aliases for repository paths and
defaults to `thea` for this repository. `THEA_WORKERS_ENABLED=false` pauses automatic
worker startup on a test/trial server; existing workers are not killed.

Vikunja remains bound to loopback on port 3456. Its default private-address SSRF
block stays enabled. A loopback-only proxy on port 3457 allows **only**
`POST http://127.0.0.1:4310/hooks/vikunja`, with the signature checked by Thea.
Other targets and CONNECT are rejected. The callback was initialized for port 4310;
if you change Thea's port, update the webhook target deliberately too.
`deploy/compose.yml` is a Linux host-network alternative; do not run it alongside
the native service against the same SQLite database. Docker deployment is provided
but not tested here; this VM uses the native binary.

### Phase 3/4 acceptance

Live checks used a real Vikunja instance and two **normal interactive Pi sessions**
in Rex. Both workers read fixtures, asked questions, received answers through the
web cards, wrote and tested files, committed and called `finish_job`. Thea was
restarted while both were waiting; the same session/block IDs and questions survived.
The original checkout stayed unchanged. Test workers/data were cleaned up afterward.

`yarn check` passes with 89 tests, builds and the credential-free browser flow,
including from a clean source copy. Live evidence is recorded in
`scripts/probes/phase3-baseline.json` and `phase4-baseline.json`.
**A Rex-server restart has not been tested**: it would disrupt this terminal and
requires the owner's explicit approval. Thea restart recovery is tested separately.

Opt-in integration tests (Copilot requests, but no Foundry audio):

```sh
node --import tsx --conditions=development scripts/probes/phase3.ts --run --models
node --import tsx --conditions=development scripts/probes/phase4.ts --run
```

The tests use disposable repositories, databases and workers. A 90-day board token
and persistent data are not created in your live instance by the probe commands.
The live server's internal worker routes are loopback/bearer-token protected and
browser job actions retain origin/cookie/CSRF checks. Operator endpoints
`POST /api/workers/stop` (stop and persistently pause) and
`POST /api/workers/resume` are available with those same browser checks.

Earlier phase sections below are historical acceptance notes; the current runtime
supports jobs and autonomous workers.

## Self-updates and releases (Phase 8)

Approved worker jobs use Pi\u0027s per-run `--approve` project trust, so a newly
created worktree does not wait at a startup prompt. This does not change global
trust settings or add/remove ordinary worker tools. Assigned job directories
and their project-local code are trusted for that worker run.

Thea uses `evolve_self` for an assigned change to her own code. It creates a normal
board job and isolated interactive Rex worker; the main brain stays available.
The external supervisor clones the committed result into a separate release
folder, runs its own `yarn check`, verifies protected files and built output,
and trial-starts with a copy of SQLite. Trial mode forcibly disables the brain,
board/webhooks, workers, speech, WhatsApp and self-updates. No login files are copied.

`get_self_updates` shows the exact commit, diff summary, independent tests/trial
and outcomes. Under the owner's standing operational delegation, Thea can use
`release_self` to approve the tested commit for the assigned goal. The Mac app also
has an optional **Release update** action. Neither approval nor a worker\u0027s
`finish_job` is proof that deployment succeeded.

The supervisor waits for voice to end, the brain and WhatsApp to become idle,
and any explicit autonomy pause to be lifted. Deployment results durably wake
the brain for verification once; final result announcements supersede obsolete
queued restart plans. It stops only the server child,
backs up SQLite, atomically switches `.local/releases/current`, starts the
candidate and checks model/feature readiness. Failed startup restores the
previous release automatically. Existing Rex workers stay up. SQLite and the
persistent Pi session stay under the original home; existing WhatsApp login is
reused. The Mac app reconnects when the release changes; voice does not restart
until you tap to talk. This conservative quiet boundary avoids cutting off a call.

Release history records the goal, commit, test/trial results, decision actor,
reason and outcome in private `.local/releases/history.jsonl`. Keep the last
three successful runtime folders; cleanup defers while any worker is active
or a retained job worktree still depends on an older release\u0027s Git repository.
Logs and bootstrap-source provenance are retained separately.
Failed artifacts/worktrees are retained for inspection. Database-source changes
are rejected automatically, even additive ones, to keep rollback conservative.
No database rollback discards newly received worker reports.

Protected paths: `supervisor/`, `deploy/`, `.github/`, `packages/policy/`,
`packages/db/`, the self-evolve skill/controller, server configuration/routing,
WhatsApp transport/identity rules, AGENTS.md, credentials and validation scripts.
The release step refuses changes to them; the worker does not approve itself.
The installed supervisor runs from `.local/releases/control/`, outside candidate
worktrees. **These are cooperative release checks, not OS containment.** Normal
agents retain the OS user\u0027s shell and credentials. Do not claim they cannot
bypass controls deliberately. Production isolation/auth hardening is skipped.

Operator setup (takes a snapshot commit on a separate bootstrap branch; leaves
this checkout/index and main history unchanged, and does not push):

```sh
node supervisor/index.mjs bootstrap $PWD
# Stop only the old Thea server at a quiet boundary, then start this in Rex:
node .local/releases/control/index.mjs run $PWD
```

For a later **operator-only protected change**, stage while Thea stays online,
then stop the supervisor at a quiet boundary, install the returned ID and run it:

```sh
node supervisor/index.mjs stage $PWD
node supervisor/index.mjs install $PWD RELEASE_ID
node .local/releases/control/index.mjs run $PWD
```

Staging never switches the live link or replaces the running supervisor. Normal
self-updates use the tools, not these operator commands.

Mutable state lives under `THEA_HOME`; code/assets and additional project skills
come from the current release. New skills can be added without editing the frozen
self-evolve skill or the original development checkout.
`THEA_RELEASES_ENABLED=false` disables self-update tools. Do not run two
supervisors or two servers against the same state. A stale supervisor/WhatsApp
lock needs inspection before removal. This is not a reboot service and does not
restart Rex. Physical phone/voice self-update acceptance remains user-operated.

## Mac app

`macos/` is a native menu bar client for the same API. It expects the Rex port
forward to expose Thea at `http://127.0.0.1:4310` on the Mac. There is no login:
anything on that Mac that can reach the forwarded port can control Thea.
Click the menu bar icon, or press Control-Option-T to talk and mute.

Build on a Mac with Xcode: `macos/build.sh` runs the tests, then builds and signs
`macos/build/Thea.app` locally. Set `THEA_TEAM_ID` to a paid
Apple Developer team signed in to Xcode to sign it properly: Xcode then creates the
certificate and profiles, registers the Mac, and permissions survive rebuilds.

**iPhone and iPad** run the same app, cut down to talking: one server address, Talk,
Mute, Camera and End. The camera stops when the app leaves the screen. `macos/phone.sh simulator` builds it for the simulator; with
`THEA_TEAM_ID` set, `macos/phone.sh device` installs it on a connected iPhone. Calls
continue while the phone is locked.

**Built-in Tailscale.** The server and both apps each join a Tailscale network as their
own machine, so the devices they run on need not. The code is in `packages/tailnet`
(Tailscale's `tsnet`), and needs Go to build.

- **Server:** `yarn build` makes a small helper that Thea starts. Its first start shows a
  sign-in link in her terminal and in `GET /api/tailscale`; or set `THEA_TAILSCALE_AUTHKEY`
  once. She appears as `thea` (`THEA_TAILSCALE_NAME`). The network needs MagicDNS and
  HTTPS certificates turned on. State is in `.local/tailscale`; keep it private.
  Turn off key expiry for this machine in the admin console, or she drops off the
  network when her key runs out, by default after 180 days.
- **Apps:** sign in once and they find her. Requests go through the app itself, with no
  local proxy port. `macos/tailnet.sh` builds the library; the build scripts run it.

There is no Thea login: anyone on that network can use her. She is never made public,
and connection logs are not sent to Tailscale.

**Server** points the app at any Thea server. Plain http is accepted only for
this Mac. A port forward must use the same port at both ends.

**Sound** chooses the microphone Thea hears and the speaker she talks on. Its
"Use Thea in other apps" switch installs `TheaAudio.driver` (source in `macos/Driver`), which adds
Thea Mic and Thea Speaker. Thea Mic is your microphone plus Thea; Thea Speaker
plays to your speaker and to Thea. The app does the mixing, so it must be running
while an app uses them. Installing needs an administrator password and restarts
Core Audio.

**Meeting mode** turns on when another app uses those devices, or by hand. Thea
stays silent unless addressed by name; that part is an instruction to GPT Live,
checked by `scripts/probes/meeting.ts`. The server enforces the rest: only a
request spoken on the owner's own microphone reaches the backend, other people's words
are passed as context only, job updates wait, and private history is left out.
The Mac app reports which side had sound, because the microphone and the meeting
arrive separately. It is not voice recognition: anyone at the owner's microphone counts
as them, and overlapping speech or a meeting playing into it does not.

**Thea Camera** (`Sources/TheaCamera`, `macos/Camera`) is a virtual webcam: your
webcam with Thea in the corner. It is a camera system extension, so the app must be in
`/Applications` and signed by a paid Apple Developer team. Thea.app draws the
frames. macOS does not identify the sender to the camera, so another program
running on the same Mac could feed it while Thea is not.

By default she stands in the room: `RoomCamera` places her on the floor from the
webcam's estimated height and tilt, `RoomLight` takes light and reflections from
the picture, and Apple's Vision framework finds people so they pass in front of
her. All of it runs on the Mac. **Auto fit** (`RoomFinder`) reads the camera tilt from
upright edges and picks clear floor; light can also be set by hand. Drag her in the
**Camera** page's preview to move her.
`TheaProbe room DIRECTORY PICTURE` tries it on a still. The **Appearance** page can also float
her above other windows.

**Appearance** sets the colour of her glass and the size of her head, or ask her. The
server keeps both (`GET`/`POST /api/style`) and tells every connected app at once. Only
light that is hers is recoloured, so highlights and reflections stay natural. The apps'
buttons and icons take her colour too, adjusted so words on them can always be read.

The **banner** is a notice across the top of Thea Camera, "Thea is active in this meeting"
unless changed. Its words, colour, shape and size are kept with her look; whether it is
showing is kept on each Mac and switched on the **Camera** page.

The app is light, dark, or follows the Mac, chosen on the **Appearance** page and kept on
each Mac. `Theme.swift` holds every colour and the parts all pages are built from; a test
checks that coloured words stay readable in both, whatever colour Thea is. The iPhone app
has the same choice behind its gear.

The **app icon** wears her colour. On the Mac it is redrawn whenever her colour or the
theme changes. iPhones only allow icons built into the app, so it has one for each
ready-made colour, each light, dark and tinted, and uses the closest; iOS announces every
change itself. `TheaProbe icon-sheet FILE` draws them all.

The **Camera** page shows the picture others see. Click Thea, the banner, the whiteboard or
the captions, there or in the list beside it, to edit that one thing; drag to move it. The
page starts with an empty room and turns the webcam on only for **Show me** or a button
that has to look at the room.

**Captions** put her words in the picture as she says them, beside her or along the
bottom. Off by default and set on each Mac. Only her own words from a call on that Mac
are used, never other people's, WhatsApp replies or calls on other devices.

The banner can also be a **sign on the wall**: a printed notice hung behind everyone.
`WallRenderer` ray-traces it as a solid object through the same lens as Thea, with
thickness, screws, the room's own light, a soft shadow and the webcam's softness and
grain. It has her controls (size, camera angle, light, shadow, people passing in front)
plus the wall's angle, and **Find a clear wall** hangs it. `TheaProbe walls FILE PICTURE`
tries signs on a still, and `TheaProbe sketches FILE PICTURE DRAWING...` the whiteboard.

**Thea's whiteboard** is always there. Ask her to draw or write on it at any time, in any
channel; it is kept, and the Mac app's **Whiteboard** page shows it. Putting it in the
camera picture is one switch on the Camera page, the same as the banner's: on is showing,
and it stays on until it is switched off there or Thea is asked to take it down. While it
is on, everyone in a call sees whatever is on it. It goes over the picture or on the wall,
with Thea's controls.

- Everything on it is Excalidraw (`draw_on_whiteboard`): its drawing engine, font and file
  format, always on white. Lists with tick boxes, tables, bar charts, and boxes and arrows
  are laid out automatically. Over the camera the whole picture is the canvas, by default
  over the body but behind the head; on the wall it is a real-looking whiteboard. **Save
  for Excalidraw…** writes a file it can open and edit (`GET /api/whiteboard/sketch`).
- Icons: general ones (Lucide), logos (`logo:`), and any folder of SVG files placed in
  `.local/icons/NAME/` as `NAME:`. Microsoft's Azure set works well there; its terms allow
  use in diagrams, so it is not bundled.
- The app draws it with scripts and loading turned off, and draws nothing unless that block
  is in force.

**Who said what** in a meeting comes from the two audio streams, not from voices: sound
from the meeting is anonymous, and anything heard while the meeting is silent was the
owner, however short. Use headphones, or other people's voices also arrive at the
owner's microphone.

**Her look** lives in `Sources/TheaFigure`: one pose model and a Metal ray tracer
that draws her in the menu, on the webcam and in the app icon, with a flat
fallback where there is no GPU. She is shown asleep whenever she cannot hear.
`TheaProbe look DIRECTORY` renders every mood without any server or devices.

`TheaProbe` checks the client without opening a microphone, camera or screen.
Serve `scripts/probes/mac-client.ts --run` here, forward port 4383 to the Mac,
then run `TheaProbe live` or `route` (paid Foundry voice), or `render`. `route` and
`soak` check real Core Audio routing using BlackHole 2ch and 16ch as stand-ins.

## Reminders and schedules

Ask her in any channel. `Schedules` (`packages/schedule`) keeps them in SQLite and
delivers each one once: said aloud at the next pause if a private call is open, otherwise
sent on WhatsApp and shown as a Mac notification. With neither available it waits. A
scheduled task ("every weekday at 8, tell me how my jobs are going") runs then, and
she reports back the same way; one interrupted by a restart is reported, never rerun.

Times use the owner's own clock, sent by whichever app connected last, so repeats follow
them when they travel. WhatsApp reminders go to the first allowed number, except those
set from another allowed number, which go back to that one. The Mac app's **Today** page
lists and cancels them (`GET /api/reminders`, `POST /api/reminders/cancel`).
`scripts/probes/reminders.ts --run` checks it with real voice and brain (paid).

**iPhone Action Button:** Settings → Action Button → Shortcut → Thea → Talk to Thea. It
opens the app and starts a call. If the call is on another device it offers to move it.

## Backups

Each night after 3:00 on the owner's clock, Thea backs up her database, settings, brain
history and job board to Azure storage, encrypted on this machine first with
[age](https://age-encryption.org). Only the owner's recovery key opens them; the server
never keeps it. Backups expire after 30 days. If three tries fail in a row she says so on
WhatsApp. Her WhatsApp and Tailscale logins are left out: sign in again after a restore.

1. `deploy/azure/deploy.sh apply` creates the storage (`backup.bicep`, part of `main.bicep`).
2. On the Mac app's **Server** page, enter the storage account name and choose **Set up**.
   Thea makes a key, a first backup and a test restore, and shows the key once. Nothing is
   saved unless all of that works. She must be able to reach the storage over the network.

The same page turns backups on and off and runs one now (`/api/backup`). `yarn backup list` lists them. To recover on a new machine,
sign in to Azure, put the key in a file, then run
`yarn backup restore KEY_FILE EMPTY_FOLDER latest STORAGE_ACCOUNT`. With Thea stopped,
move `thea/thea.db`, `thea/brain` and `thea/vikunja` into `.local/`, and `thea/env` to `.env`.

## One call, any device

Thea has one voice call at a time, and every app shows where it is. **Continue here**
moves it: the server ends the old call, waits for the voice service to confirm that,
then starts the new one. Nothing takes the call without that button. An answer that was
still on its way is spoken on the new device. A move is refused, leaving the call as it
was, during a meeting or within a minute of the call starting, because the service allows
about one new call a minute. `scripts/probes/move.ts --run` checks this with real calls
(paid), including a first device that never hangs up.

## Camera and screen sharing

During a call, the Camera and Screen buttons send one video feed to GPT-Live-1.2,
which samples frames and answers about the view. Frames are not stored by Thea and
never reach the Pi brain, WhatsApp or workers; Pi only gets what is said. Sharing
survives an automatic voice refresh and stops when the call ends.

## WhatsApp text channel

Set it up in the Mac app under **WhatsApp**: turn it on, scan the code, and add the
numbers that may message her. Changes apply at once and are kept in the database.
The app uses `GET /api/whatsapp`, `POST /api/whatsapp` (`enabled`, `add`, `remove`)
and `POST /api/whatsapp/unlink`. Old `THEA_WHATSAPP_*` values are copied in once.
Scan from WhatsApp → Linked devices. The login is separate from pi-whatsapp,
under ignored `.local/whatsapp/` (directory 0700, credential files 0600).
Do not run two processes against that directory. A stale lock requires inspection
before removal; the connector does not take over another live login.

Use only one automation connector on the linked account. Disconnect the old
pi-whatsapp connector before pairing this one to the same account; two brains
can otherwise both act on a message. Thea does not stop that other process.

Default: only **Message yourself** on the linked account reaches the brain.
Other phone numbers can be added with their country codes.
**Those numbers receive the same full-shell authority as the owner.** Leave the list empty
unless you deliberately want that. Unknown LIDs cannot authenticate through a
claimed alternate number; ownership uses the linked identity or Baileys\u0027 local mapping.

Only fresh direct text is accepted. No groups, media, downloads, transcription,
quoted context, reactions, polls or history replay. Replies go only to the chat
that asked, not to all contacts. Voice and WhatsApp use the same persistent brain,
normal tools, jobs and terminal view. `/stop` stops brain work and pauses autonomy.

Incoming IDs and outgoing IDs are durable in SQLite. Queued work survives restart;
interrupted model requests and ambiguous sends become uncertain, never blindly
repeated. This is not a promise of exactly-once remote delivery. WhatsApp wire
behavior and pairing require a real linked phone; mocks are not live verification.
Baileys is unofficial and WhatsApp may restrict the linked account. Prefer a spare.

## Settings

Set these on the Mac app's **Server** page, or with `GET` and
`POST /api/settings`. They apply without a restart and are kept in the database:

| Setting | Takes effect |
| --- | --- |
| Foundry address, voice model, Azure sign-in, silence before hanging up | Next call |
| Brain model and thinking | At once, while she is idle; the conversation continues |
| Workers on or off, model, thinking, how many at once | New jobs |
| Following up on jobs by herself, and how often | At once |

Nothing is saved until it works. Voice settings are checked with Azure without making a
call, and only Azure addresses are accepted because her sign-in token is sent there. A
brain model that cannot start is dropped and the previous one comes back.

`.env` supplies the starting values, and saved ones win; send `null` to go back. A new
server can start with none of them and be set up in the app. Ports, folders, the job
board and the server's Tailscale name are still set in `.env` and need a restart.

## Her owner, soul and memories

Nothing about the owner is in the code. A new Thea asks what to call them, then saves
lasting facts as they come up. `Identity` (`packages/db/src/identity.ts`) keeps three things in SQLite:

- **Name**: what to call the owner.
- **Soul**: her personality and manner. It never changes her rules or permissions.
- **Memories**: up to 300 short facts, shown to her on every request; she can search the rest.

The Mac app's **Memory** page shows and edits all of it (`GET/POST /api/identity`,
`POST /api/memories` with `text` or `forget`). The memory tools refuse changes during
background work, so job results cannot teach her anything. Meetings get only the name.
Forgetting removes a memory from her notes, not from past conversations or database backups.

## Pi brain

- Copilot `gpt-6-luna`, low thinking, explicitly configured. No model fallback.
- One embedded SDK session, restored from ignored `.local/brain/` after restart.
  It uses this user's Pi login and discovers the normal AGENTS.md files and skills.
  Discovered global/project extensions are disabled. Configured MCP is explicitly
  loaded unless THEA_BRAIN_MCP=false. Shell and file tools are explicitly enabled
  on restore, overriding the old read-only loadout saved in early sessions.
- In a TTY, the **Thea server** terminal shows the existing brain live using Pi\'s
  message/tool components: requests, assistant text, tool calls and output.
  Ctrl+O expands tools; terminal scrollback holds earlier activity. This is a
  view, not a second agent; input remains in voice and WhatsApp. Private reasoning
  is omitted and credential-shaped values/private credential file output are hidden.
  Service JSON logs go to ignored `.local/server.log` (0600). Set
  THEA_BRAIN_TERMINAL=false to keep JSON logs on stdout instead.
- `repo_status` reads dated git commits and current working-tree filenames.
  Current uncommitted changes are never falsely dated as today or yesterday.
- New questions queue. Corrections steer an active run and suppress its obsolete
  spoken result, or become the next request if Pi has already finished.
- Say **stop working** or press **Stop work** to abort Pi and queued requests.
  Interrupting audio alone does not abort work. Escape/hold/End session disconnects
  voice and cancels that connection's quick requests.
- User transcripts settle for 600 ms of quiet, capped at 3 seconds. Each delegation
  consumes only new conversation text. Quiet progress is sent as thinking updates.
- Spoken commentary chunks are bounded to 480 UTF-8 bytes, conservatively below
  the 500-token append limit without breaking Unicode code points.
- `/health` shows brain state, active tools, configured model/thinking and login status
  (`configured` until a request succeeds, then `verified`). Failures remain
  explicit and never silently switch models. Restart after fixing an unavailable
  model or a failed login; the server stays up to explain the failure.

**Historical Phase 2 behavior, superseded by autonomous full tools above:**
Phase 2 intentionally had no mutation executor. Deletions, deployments,
spending, messaging and access changes produce a visible pending review request.
Nothing executes, including after a review is requested. The protected
`packages/policy` extension blocks all tools except the two explicit safe tools
at Pi's `tool_call` boundary and disables shell commands. Dismiss removes a
review request; it is not an approval or execution grant. This is deliberately
stricter than the future capability-specific approval flow.

New packages: `@thea/brain` (SDK/session/queue), `@thea/tools` (thin inline
extensions), `@thea/policy` (approval boundary). Tools never auto-load in other Pi
sessions. The board and jobs are reported as unavailable, not fabricated.

Authenticated same-origin routes also include `POST /api/message` for exact
text requests, `POST /api/brain/stop`, and
`POST /api/approvals/:id/dismiss`. The final slash-to-open text box belongs to
Phase 6. These routes retain the browser cookie/CSRF/origin checks; they are not
a replacement for production Access authentication.

Phase 2 tests cover real Copilot repository answers for today and yesterday,
actual in-flight SDK steering, persistence after reopening, a pending destructive
request with no mutation, and actual abort behavior. The full built app passed
real Foundry audio → Pi → spoken output with a correction and visible review
request. Synthetic microphone audio was used. `yarn check` remains cloud-free.

To reproduce the opt-in live tests (uses Copilot and billable Foundry audio):

```sh
bash scripts/probes/setup-local.sh --run
node --env-file=.env --import tsx --conditions=development scripts/probes/phase2-brain.ts --run
```

The tests use disposable repositories/databases/Pi session directories and do not
alter your conversation history or execute the requested deletion. The voice test
must respect the existing one-new-session-per-minute quota. SQLite migration 2
adds request/timing columns and review records; delegation recovery is still
fail-closed. Logs contain timestamp markers `transcript_settled`,
`first_pi_output` and `answer_sent`, not text or credentials.

The earlier phase acceptance sections below are historical records; production
startup now always creates the real brain. The fixed reply exists only for isolated
mock-transport tests.

## Run the app

```sh
cp .env.example .env
npx --yes @yarnpkg/cli-dist@4.19.0 install --immutable
npx --yes @yarnpkg/cli-dist@4.19.0 check
npx --yes @yarnpkg/cli-dist@4.19.0 start
```

This serves the API only, on loopback port 4310; there is no web page. Connect with
the Mac app. From the Mac, forward the port through Rex with
`rex -S SERVER forward new -L 4310:127.0.0.1:4310`. Calls use billable Foundry audio.

The server loads the repo-root `.env`. Defaults use the existing Foundry deployment
and your Azure CLI login. No keys reach the client. The existing capacity permits
one new session per minute; a 429 asks you to wait rather than increasing capacity.

**Local development only.** The server binds to loopback and checks origin, browser
ownership and CSRF tokens, but Cloudflare Access JWT validation is not implemented
until hardening. Do not expose this version through a public tunnel.

### Phase 1 layout and behavior

- `apps/server`: HTTP and SSE API, configuration, safe structured logs. It serves no pages.
- `macos`: the client.
- `packages/shared`: event and transcript types and the fixed-reply contract.
- `packages/db`: versioned SQLite schema, event IDs, turns, sessions and delegations.
- `packages/voice`: Entra credentials, Foundry session creation, immediate sideband
  attachment, transcript reduction and exclusive session lifecycle.

SQLite defaults to ignored `.local/thea.db`, in WAL mode with an owner-only database
file. Transcripts persist locally; logs omit transcript text, SDP, provider bodies
and credentials. Sideband event IDs and delegation IDs are durable, so replay
cannot send the same delegation twice. An uncertain reply is never retried on restart.

Only the sideband handles delegations; browser data-channel events cannot launch
work. The server attaches before returning SDP. Closing during setup still releases
the late connection. A heartbeat lease closes abandoned sessions within roughly
35 seconds if a tab crashes without sending close.

`yarn check` installs immutably, typechecks, tests and builds every workspace. It
makes no cloud or model calls. The Mac app has its own tests, run by `macos/build.sh`.
Playwright remains only for the optional live voice probes.

CI is defined in `.github/workflows/check.yml`. It has no cloud secrets or deployment
steps. The workflow has not yet been executed on GitHub.

### Phase 1 acceptance

Passed against the **built app** and the existing Foundry deployment:
real WebRTC audio, fixed backend replies, speech injected during assistant output,
another server-handled delegation, mute/unmute, reconnect without page reload,
SQLite/SSE transcript delivery and history after reload. Both test sessions closed.
Synthetic speech was used; physical microphone quality and human listening are not
covered. No Azure resource or access changes were made.

`yarn install --immutable && yarn check` also passed in a fresh source copy with no
node_modules, generated builds, local state or `.env` (using the preinstalled browser
as an external test prerequisite). Sanitized evidence is in
`scripts/probes/phase1-baseline.json`.

The probe that produced this used the since-removed web app.

The test uses a disposable database, not your conversation database. It disconnects
for the 65-second quota cooldown between sessions. UI screenshots from the ordinary
check are under ignored `.local/screenshots/`.

## Azure infrastructure

All Thea-owned resources in `rg-thea` are declared as **managed resources**
in `deploy/azure/main.bicep`, not just `existing` references.
`deploy/azure/thea.bicepparam` pins the deployed names and configuration.

Subscription: `5f05718a-d5ee-47cd-a76c-1696d30947ec`.
Region: `swedencentral`.

| Managed resource | Preserved configuration |
| --- | --- |
| Foundry account `thea-33azanjhohveq` | AIServices / S0; Entra-only; public endpoint |
| `gpt-live-1.2` deployment | Version 2026-12-18; GlobalStandard; capacity 1 |
| `gpt-6-luna` deployment | Version 2026-09-22; GlobalStandard; capacity 100 |
| Cognitive Services OpenAI User assignment | Existing principal and GUID |
| Cognitive Services User assignment | Existing principal and GUID |

The existing Luna deployment is retained; the plan still uses Copilot for the brain.
Neither new permissions nor managed identities have been added during adoption.

The diagnostic setting `setByPolicy-MCAPSGovernance` is managed by organisation
policy and sends logs/metrics to its existing workspace in `McapsGovernance`.
This template does not take over that policy or workspace. Incremental mode
preserves resources outside this template. It does not own the resource group itself.

Make Azure changes in Bicep and its parameters, not with portal edits or ad hoc
CLI update commands. The wrapper explicitly targets this subscription and group:

```sh
bash deploy/azure/deploy.sh validate
bash deploy/azure/deploy.sh what-if
bash deploy/azure/deploy.sh apply
```

`apply` displays a fresh what-if and asks for confirmation. It never uses Complete
mode or deletes unlisted resources. Removing a declaration is not a deletion plan.

### Adoption status

- Bicep 0.48.1 compiles both files; Azure provider validation passes.
- What-if: four resources unchanged; one account modification reported solely for
  removal of `properties.armFeatures: ["Microsoft.CognitiveServices/Fireworks.EnableDeploy"]`.
- That service-returned property is absent from the published 2025-06-01 and
  2026-11-01 writable schemas. It is not silently suppressed or assumed harmless.
- No deployment has been applied from this repo. Review this discrepancy before
  approving adoption. The existing account, capacities and access remain unchanged.

## Run the probes

Requires Node >=24. Tested here with Node 26.13.0, Pi SDK/CLI 1.10.0,
Rex 1.1.0-preview.1 (API 57), Azure CLI 2.92.0 and Yarn 4.19.0.

Yarn is not installed globally on this VM. Use its pinned CLI, or enable Corepack
on a machine that supplies it:

```sh
npx --yes @yarnpkg/cli-dist@4.19.0 install --immutable
npx --yes @yarnpkg/cli-dist@4.19.0 check
cp .env.example .env
```

Fill in the unset values in `.env`. It is ignored by git. To load it for a probe,
use Node's `--env-file`, for example:

```sh
node --env-file=.env --import tsx scripts/probes/brain.ts --list
node --env-file=.env --import tsx scripts/probes/brain.ts
node --env-file=.env --import tsx scripts/probes/brain.ts --ask
node --env-file=.env --import tsx scripts/probes/models.ts --run
node --env-file=.env --import tsx scripts/probes/voice.ts
node --env-file=.env --import tsx scripts/probes/rex.ts
node --env-file=.env --import tsx scripts/probes/rex.ts --run --close
node --env-file=.env --import tsx scripts/probes/vikunja.ts
node --env-file=.env --import tsx scripts/probes/vikunja.ts --run --cleanup
```

To reproduce the disposable integration tests on this Ubuntu x86-64 VM:

```sh
bash scripts/probes/setup-local.sh --run
node --env-file=.env --import tsx scripts/probes/voice-browser.ts --run
node --env-file=.env --import tsx scripts/probes/rex.ts --run --close
node --import tsx scripts/probes/vikunja-local.ts --run
```

The setup script installs Chromium, a checksum-verified Vikunja 2.9.1 binary and
local eSpeak packages under ignored `.local/`; it does not use sudo or install
services. It uses the existing `ffmpeg` to generate a synthetic spoken question.
The browser test opens **two billable sessions** and waits 65 seconds while
disconnected between them to respect the current one-new-session-per-minute quota.
Playwright is pinned to 1.66.1; the tested Chromium headless shell is 161.0.8219.4.

The local Vikunja runner creates a four-column board and a ten-minute API token
without user/token-administration permissions. Only its disposable instance
allows loopback webhook targets. It deletes the probe task/webhook, stops the
server, and removes the database, config and credentials afterward.

- **Brain:** exact configured Copilot model; no fallback. Normal instruction and
  skill discovery, discovered extensions disabled, one inline read-only tool.
  `--ask` makes a real model request. Inspecting without it does not.
- **Models:** choose three exact IDs from `--list` in
  `THEA_BENCHMARK_MODELS` (comma-separated). `--run` makes 15 requests with fresh
  contexts, measuring first text and total latency and grading exact JSON against
  five fixtures. Review results; these narrow fixtures do not prove general quality.
  Set `THEA_BRAIN_MODEL` yourself after reviewing.
- **Voice:** open the printed loopback URL **in a browser on the server host**.
  Connecting uses billable Foundry audio (15-second minimum). Uses Entra credentials
  only on the backend, attaches the sideband before returning SDP, and sends fixed
  replies once per delegation. Browser events are display-only. Audio/transcripts
  are not persisted. Set `THEA_AZURE_CREDENTIAL=azure-cli` to use the existing
  developer login explicitly. `default` currently selects an ungranted VM identity
  and receives HTTP 401; it does not fall back after that denial. Production should
  use `managed-identity` after an approved Bicep role assignment. This localhost
  probe is not a production Access-protected UI.
- **Rex:** read-only by default. `--run` explicitly starts and prompts a new
  interactive, tool-free Pi worker using the configured worker model. `--close`
  explicitly kills only the session created by that invocation. Otherwise it is
  retained for inspection. This installed CLI requires both `-s SESSION` and
  `-b BLOCK` for cross-session sends/captures. Pi 1.10.0 natively reports
  `idle`, `working` and `done` even with extensions disabled. These terminal
  statuses never replace the job service's `finish_job` requirement.
- **Vikunja:** read-only by default. `--run` creates a signed webhook and probe task,
  moves it through two existing buckets with API readback, and waits for a matching
  signed creation event. Route the configured target's `/hooks/vikunja` to the
  loopback receiver. Vikunja's egress policy may block private targets; this script
  never weakens it. `--cleanup` explicitly deletes only artifacts it created.

Reports live under ignored `.local/probes/` with owner-only permissions.
Do not commit credentials, Pi `auth.json`, raw Azure exports or probe reports.

## Phase 0 acceptance

- Verified: Copilot model discovery using this user's Pi login; embedded session
  construction; both instruction files and skills discovered; only the inline
  extension/tool loaded; Rex version and server connectivity.
- Verified: a real embedded brain answer using Copilot `gpt-6-luna`, with a
  successful `describe_runtime` tool execution (not merely generated claims).
- Verified: real Chromium SDP offer/answer, Entra backend, Foundry sideband,
  delegation acknowledgment, non-silent received audio, mute/unmute and reconnect
  without page reload. Input was synthetic speech; physical microphone quality
  and human listening are not covered by this automated test.
- Verified: interactive Pi worker creation, prompt, response, native program-status
  events, and removal of the disposable Rex session.
- Verified: real Vikunja API token, four columns, task creation, both bucket moves
  read back, signed `task.created`/`task.updated` delivery and artifact cleanup.
- Passing: 26 credential-free tests, TypeScript checks and build.
- Sanitized acceptance evidence: `scripts/probes/phase0-baseline.json`.
- No Azure resources, capacities or role assignments changed.

### Model selection

Selected Copilot `gpt-6-luna` with low thinking. Recorded results are in
`scripts/probes/model-baseline.json`; raw local evidence remains ignored.

| Model | Strict JSON cases | Median first text |
| --- | --- | --- |
| claude-haiku-4.5 | 3/5 | 2,024 ms |
| mai-code-2-flash | 5/5 | 2,613 ms |
| gpt-6-luna | 5/5 | 846 ms |

Manual review found all fifteen answers semantically correct. Haiku wrapped two
in code fences despite the explicit JSON-only contract. The initial benchmark
also omitted required key names; the contract was corrected, the grader was not
relaxed, and all three models were rerun. These five synthetic questions are a
latency/format comparison, not a general quality or safety assessment.

The selected model also completed the inline-tool brain probe: first answer text
at 2,087 ms; complete at 3,046 ms, including one successful tool execution.

### Deployment prerequisites

Phase 0 evidence remains an interoperability reference. The Phase 1 app now owns
its runtime code in the workspaces; probes are never loaded by the app.

Before production deployment, explicitly approve any managed-identity role
assignments through Bicep and resolve the account-adoption what-if discrepancy.
The temporary Vikunja instance was not a production board deployment.
