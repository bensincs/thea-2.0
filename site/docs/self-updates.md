---
title: Changing herself
about: How Thea can change her own code, and what stops a bad change.
order: 8
---

**This only works when she runs [from source](development.md#running-her-from-source).** An installed Thea has no source code to
change; she gets [new versions](server.md#updates) instead. It is off by default. To allow it, set `THEA_RELEASES_ENABLED=true` in `.env` and
run her [under the supervisor](#running-under-the-supervisor).

Ask: *"Make your reminders say the weekday."* She changes her own code, and you get a tested update, or
nothing at all.

1. **A job.** `evolve_self` gives a worker its own copy of her code. She stays available.
2. **An independent check.** The supervisor clones the commit into a separate folder and runs the whole
   test suite itself. The worker cannot mark its own work.
3. **A trial.** The new version starts with a copy of her database, with its brain, workers, board,
   WhatsApp and updates switched off, and must come up healthy.
4. **A decision.** She reviews the exact commit and approves it with `release_self`, or you press
   **Release update** on the Updates page.
5. **A quiet moment.** The supervisor waits until no call is open and nothing is in progress.
6. **The switch.** It backs up the database, starts the new version and checks it. If it does not come up,
   the previous version returns by itself.
7. **The truth.** She is told what really happened, looks for herself, and tells you.

Workers keep running throughout. The apps reconnect.

## What she may not change

The supervisor, deployment files, CI, permission rules, the database, server routing and settings, WhatsApp's
identity rules, `AGENTS.md`, and the list of checks. An update that touches any of these is refused and needs
[a release by hand](#releasing-by-hand). The installed supervisor runs from outside her code.

These are checks against mistakes, **not containment**: she has your account's shell.

## New versions

Under the supervisor, she can take [new versions](server.md#updates) from the Updates page too. The supervisor checks that the release is signed,
merges it with the changes she has made, and puts the result through the same tests and trial. If they clash, or the release changes
how her database is laid out, it stops and says so, and needs [a release by hand](#releasing-by-hand).

## Running under the supervisor

```sh
node supervisor/index.mjs bootstrap $PWD              # first time only
node .local/releases/control/index.mjs run $PWD       # instead of `yarn start`
```

Bootstrap snapshots this checkout onto its own branch. It leaves your files, index and history alone.

## Releasing by hand

For protected changes. Commit first, then:

```sh
node supervisor/index.mjs stage $PWD                  # tests and trials it; prints an ID
# stop the supervisor at a quiet moment (Ctrl+C), then:
node supervisor/index.mjs install $PWD RELEASE_ID
node .local/releases/control/index.mjs run $PWD
```

Staging changes nothing that is running. Versions live in `.local/releases/`, with a log of every decision and
outcome in `history.jsonl`. The last three that worked are kept. Never run two supervisors, or two servers,
on the same data. A stale lock is worth a look before you delete it.
