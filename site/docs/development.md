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
git tag v0.1.0 && git push origin v0.1.0      # publishes, if everything below passes
```

The tag must match `package.json`. GitHub then runs the checks, builds the downloads, and on fresh Intel and ARM machines
[installs, crashes, updates, breaks and removes her](../../scripts/test-install.sh). Only then does it publish. Run the **Release**
workflow by hand to do all that without publishing.

To try a build yourself, serve `.local/release` as `latest/download` and set `THEA_RELEASES` to that address. `THEA_DIR` and
`THEA_SERVICE` install it beside another Thea.

Downloads are checked against `SHA256SUMS` from the same release. They are not signed yet. Database changes must
only add: an update that fails goes back to the copy made just before it.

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

## Probes

Live checks against real services. They ask for `--run`, because **most cost money** (Copilot requests, or Foundry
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
- Azure changes go through [Bicep](azure.md), with a what-if first.
- Changes to protected paths need [a release by hand](self-updates.md#releasing-by-hand).
- Keep `.env`, `.local/` and anyone's logins out of Git.
- Plain words in the interface: say what something does, not how it is built.

## Not tested

- Restarting the Rex server while workers are running
- `deploy/compose.yml`, the Docker way to run the job board
- Starting again after a reboot when run from source. The installed server does.
