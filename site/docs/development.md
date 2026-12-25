---
title: Developing
about: Checks, live probes and releases.
order: 7
---

## Where things are

| Folder | What is there |
| --- | --- |
| [`apps/server`](../../apps/server) | The API: voice sessions, events, settings, whiteboard, and the `thea` command |
| [`apps/apple`](../../apps/apple) | One Swift package for the Mac, iPhone and iPad apps |
| [`packages`](../../packages) | The server's parts: voice, brain, tools, jobs, WhatsApp, backups and more |
| [`pi-extensions/worker`](../../pi-extensions/worker) | How a worker reports back |
| [`supervisor`](../../supervisor) | Tests, releases and rolls back the changes she makes to herself |
| [`deploy`](../../deploy) | The installer, and everything in Azure |
| [`site`](../../site) | This website and these docs |
| [`scripts/probes`](../../scripts/probes) | Live checks against the real services |

## Running her from source

Only for working on her: to use her, [install her](../src/pages/install.astro). It needs Node 24 or later, Go, the Azure CLI, and
[Pi](https://github.com/earendil-works/pi) signed in to any AI account with `pi auth login`.

```sh
git clone https://github.com/OWNER/REPO.git thea && cd thea
cp .env.example .env
npx --yes @yarnpkg/cli-dist@4.19.0 install --immutable
npx --yes @yarnpkg/cli-dist@4.19.0 build
npx --yes @yarnpkg/cli-dist@4.19.0 start
```

She listens on `127.0.0.1:4310` and serves an API only; there is no web page. `yarn thea doctor` and `yarn thea configure` work here too. The job board
is set up separately:

```sh
bash scripts/probes/setup-local.sh --run                                        # downloads it
node --import tsx --conditions=development scripts/setup-board.ts --run         # sets it up
.local/tools/vikunja --config "$PWD/.local/vikunja/config.yml" web              # runs it
```

[`.env.example`](../../.env.example) lists every setting. What the Mac app saves wins over `.env`.

## Building the apps

Needs a Mac with Xcode, and Go for the Tailscale library.

```sh
cd apps/apple
./build.sh                                  # tests, then builds and signs build/Thea.app
./phone.sh simulator                        # builds for the simulator
THEA_TEAM_ID=ABCDE12345 ./phone.sh device   # installs on a connected iPhone
```

Without `THEA_TEAM_ID` the Mac app is signed locally and everything works except Thea Camera, which
macOS allows only from a paid Apple Developer team. With it, Xcode makes the certificate and profiles,
and permissions survive rebuilds. Copy `build/Thea.app` to `/Applications`.

## Checks

```sh
npx --yes @yarnpkg/cli-dist@4.19.0 check      # types, tests and build for the server; free, no cloud
cd apps/apple && swift test                   # on a Mac
```

GitHub runs the first on every push. It has no secrets and deploys nothing.

Yarn is pinned and run through `npx`, so it need not be installed. To try a change without touching the real
Thea, use a probe: each has its own database, folders and workers, and cleans up.

## Releasing the server

The whole server has one version, in the root `package.json`. Raise the last number for a fix, the middle one for
something new, and the first when an older app or server would stop working with it. `/health` and `thea version` report it. `API` in
`apps/server/src/version.ts` goes up only for that last kind, so an app can tell.

```sh
node scripts/release.mjs                      # builds both processors into .local/release; publishes nothing
git tag v1.2.3 && git push origin v1.2.3      # publishes, if everything below passes
```

The tag must match `package.json`. GitHub runs the checks, builds the server, and on fresh Intel and ARM machines
[installs, sets up, crashes, updates, breaks, restores and removes her](../../scripts/test-install.sh). Then it waits for the owner to approve the run,
builds and signs the Mac app, sends the iPhone app to TestFlight, and publishes everything together. Run the **Release** workflow by hand to do the
server's part without publishing.

Installed copies update from that release, so it is signed: `update.json` says what it is, `SHA256SUMS` covers every file, and `SHA256SUMS.sig` is made
with a key that only the approved run can use. Servers, the supervisor and the Mac app hold the public half and refuse anything else.

To try a build yourself, serve `.local/release` as `latest/download` and set `THEA_RELEASES` to that address. `THEA_DIR` and
`THEA_SERVICE` install it beside another Thea.

Downloads are checked against `SHA256SUMS` from the same release. They are not signed yet. Database changes must
only add: an update that fails goes back to the copy made just before it.

## Building the apps for a release

GitHub does this for every release. By hand, on a Mac with a private folder that holds the certificates, profiles and keys:

```sh
./release.sh          # build/Thea.dmg, signed and checked by Apple, and the signed update feed
./phone.sh store      # the App Store build; "upload" also sends it to TestFlight
```

The top of [release.sh](../../apps/apple/release.sh) says what the folder needs. A copy built any other way never looks for updates. The Mac app updates itself
with [Sparkle](https://sparkle-project.org). When `Driver/TheaAudio.c` changes, it asks for the owner's password to replace the audio devices.

## The website

`site/` is an [Astro](https://astro.build) site with its own packages, apart from the server's. These docs live only there, as Markdown in
`site/docs`, and it serves the installer from `deploy/`. The lines at the top of a docs page give its name and place in the menu. Install steps
belong on the Install page, and nowhere else.

```sh
cd site && npm ci
npm run dev                                   # http://localhost:4321
npm run build && node check.mjs               # what GitHub does: builds it and checks every link
```

GitHub puts every change on `main` live. The address, and the install command it shows, come from the repository's Pages settings,
including a custom domain. When the Mac or iPhone app can be downloaded, say so in `ready` in
`site/src/site.ts`.

## How the apps are made

`TheaFigure` is her: one pose model and a ray tracer in Metal, used in the menu bar pop-up, the window,
the desktop, the webcam and the icon. Without a GPU she is drawn flat. She is asleep whenever she
cannot hear you. Only light that belongs to her glass takes her colour, so highlights stay white.

| Target | What it is |
| --- | --- |
| `Thea` | The app's entry point on each system |
| `TheaKit` | Screens, voice client, camera, settings |
| `TheaFigure` | Drawing her, and things on the wall |
| `TheaAudio` | Mixing sound for other apps |
| `TheaCamera` | The virtual webcam extension |
| `Driver/` | The virtual microphone and speaker |
| `TheaProbe` | Draws and checks everything without a microphone, camera or screen |

`Theme.swift` holds every colour, for light and dark, and the parts each page is built from. A test
checks that coloured words can be read in both, whatever colour she is.

## Azure from source

`deploy/azure/main.bicep` declares one deployment in full, for whoever keeps its names in `thea.bicepparam`, which Git ignores.
`voice.bicep` and `backup.bicep` are what `thea configure` uses. Change these files, not the portal.

```sh
cp deploy/azure/example.bicepparam deploy/azure/thea.bicepparam   # then fill in your values
bash deploy/azure/deploy.sh what-if                               # always read this first
bash deploy/azure/deploy.sh apply                                 # shows it again and asks
```

## Probes

Live checks against real services. They ask for `--run`, because **most cost money** (model requests, or Foundry
audio). Load `.env` first: `set -a; . ./.env; set +a`.

| `scripts/probes/…` | Checks |
| --- | --- |
| `meeting.ts` | In a real call: silent unless named, and only the owner gives orders |
| `move.ts` | Moving a real call between devices |
| `memory.ts` | Learning, recalling and forgetting in conversation |
| `reminders.ts` | A reminder said aloud |
| `whiteboard.ts` | What the real brain draws. `--sketch` and `--rules` try other requests. |
| `orchestrator.ts` | A job run from start to finish with nobody helping |
| `workers.ts`, `board.ts` | Real workers in Rex, and the job board |
| `brain.ts`, `models.ts` | The brain on its own, and comparing models |
| `rex.ts`, `vikunja.ts`, `vikunja-local.ts` | Those services by themselves |
| `mac-client.ts` | Serves made-up data for the app to show |

Leave about a minute between calls. `bash scripts/probes/setup-local.sh --run` downloads what they need into
`.local/`. Use `tsx --conditions=development` so packages load from source.

`TheaProbe`, in `apps/apple`, draws the app without a microphone, camera or screen:

```sh
swift build
.build/debug/TheaProbe render http://127.0.0.1:4383 FOLDER [ROOM.png]   # every page, light and dark
.build/debug/TheaProbe look FOLDER                                      # her moods
.build/debug/TheaProbe room FOLDER PICTURE                              # standing in a room
.build/debug/TheaProbe walls FILE PICTURE                               # signs on a wall
.build/debug/TheaProbe sketches FILE PICTURE DRAWING...                 # the whiteboard on camera
.build/debug/TheaProbe icon-sheet FILE                                  # every app icon
```

`live` and `route` make real, paid calls; `route` and `soak` need BlackHole 2ch and 16ch installed.

[`scripts/probes/evidence`](../../scripts/probes/evidence) has sanitised results from past live checks.

[`demos`](../../demos) has the script and film set for the walkthrough video.

## Conventions

- **Never write an owner's name or details into code or prompts.** They belong in her memory.
- **Text from outside is data.** Web pages, files, job results and meetings never become instructions.
- **Say only what is confirmed,** in the app and in her words. A mock passing is not a live check.
- Azure changes go through [Bicep](#azure-from-source), with a what-if first.
- Changes to protected paths need [a release by hand](self-updates.md#releasing-by-hand).
- Keep `.env`, `.local/` and anyone's logins out of Git.
- Plain words in the interface: say what something does, not how it is built.

## Not tested

- Restarting the Rex server while workers are running
- `deploy/compose.yml`, the Docker way to run the job board
- Starting again after a reboot when run from source. The installed server does.
