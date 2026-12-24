---
title: How she works
about: What happens from the moment you speak, and the rules Thea follows.
order: 1
---

## One request, start to finish

*"Thea, get the billing migration going, and tell me when it's done."*

1. **Your app** sends your voice straight to GPT Live over WebRTC. Her server started that call,
   so it has its own connection to it, and no key ever reaches the app.
2. **GPT Live** hears you. A greeting or a general question it answers alone. This needs real
   work, so it hands the request to the server.
3. **The server** waits 0.6 seconds for you to finish (3 at most), writes the request down
   with an ID so it can never run twice, and passes it to the brain with only the new words.
4. **The brain** decides. A quick lookup it does itself. This will take a while, so it makes a job.
5. **A worker** picks the job up: a separate agent in its own terminal. If it has a question it
   asks Thea, not you. She answers, or brings it to you if only you can decide.
6. **It finishes** by calling `finish_job` with a result. Nothing else counts as success: not an
   idle terminal, and not a card dragged to Done.
7. **Thea hears** through a durable inbox, even if no app is open. She checks the result and
   follows up. If you are on a call she tells you at the next pause.

If you interrupt, she stops talking but keeps working. If you correct yourself, the correction
steers the work in progress and the old answer is dropped. **Stop work** stops the work.

## The voice

One call at a time, whichever device it is on. **Continue here** moves it: the server ends the
old call, waits for confirmation, then starts the new one. A move is refused in a meeting, or
within a minute of the call starting, because the service allows about one new call a minute.

Calls end after two minutes of silence (fifteen in a meeting) and refresh themselves every
fifteen. An answer on its way when that happens is spoken on the new connection. If an app
vanishes, its call is closed within about 35 seconds.

**Camera and screen sharing** send video to GPT Live only. Frames are not stored, and never
reach the brain, WhatsApp or workers. If work depends on what is on screen, the voice describes
it in words first.

## The brain

The brain is [Pi](https://github.com/earendil-works/pi), embedded in the server,
using GitHub Copilot (`gpt-6-luna` with low thinking unless you change it). It is one long
conversation shared by voice, WhatsApp and background work, and survives restarts.

It has Pi's normal tools (read, write, edit, search and a full shell), your configured MCP
servers, and Thea's own:

| For | Tools |
| --- | --- |
| Jobs | `create_job` `list_jobs` `get_job` `approve_job` `answer_job` `retry_job` `cancel_job` |
| Memory | `remember` `recall` `forget` `update_identity` |
| Time | `set_reminder` `list_reminders` `cancel_reminder` |
| Whiteboard | `draw_on_whiteboard` `whiteboard_on_camera` `clear_whiteboard` `find_icons` |
| Herself | `change_look` `evolve_self` `get_self_updates` `release_self` |
| Reviews | `request_approval` `list_approvals` `approve_request` `repo_status` |

If her model or login fails she says so. She never quietly switches to another model. In a
terminal, the server shows the brain working live, with secrets hidden.

## Jobs and workers

A job is a card in one of four columns: **Ready**, **Running**, **Needs you**, **Done**. Up to two
run at once (one to four in settings), each a normal interactive Pi session in
[Rex](server.md#workers) that you can open and watch.

- Workers start in the folder the job names. A separate Git worktree is optional.
- They edit, test and commit. They do not merge, push or deploy unless that is the job.
- They can split work into subtasks: one level deep, five at most.
- A question survives a restart. A worker that exits early has failed, and can be retried.
- Each attempt has its own short-lived token, good only for reporting on that job.

## Working by herself

Every change to a job goes into an inbox in the same database transaction as the change, so
nothing is missed. She wakes, reads the current state and decides: approve, answer, check, retry
or tell you. At most 120 times an hour, and three tries per job, unless you change it.

If she was interrupted while handling something, she looks at what actually happened before
doing anything. She never blindly runs a command again.

**Stop work** also pauses this, so she cannot restart what you just stopped.

## Reminders and schedules

Kept in the database and delivered once each: aloud at the next pause if you are on a private
call, otherwise on WhatsApp and as a Mac notification. With neither available, she waits.

A scheduled task runs at its time and she reports back the same way. One cut off by a restart is
reported, never run again. Times follow your own clock, taken from whichever app connected last,
so "every morning at eight" follows you when you travel.

## What she knows about you

Nothing about her owner is in the code. A new Thea asks your name. After that she keeps:

- **Name**: what to call you
- **Soul**: her personality and manner; it cannot change her rules or permissions
- **Memories**: up to 300 short facts

She can only learn while talking with you. Job results, web pages and files cannot teach her
anything. Meetings are given your name and nothing else. Forgetting something removes it from her
notes, not from past conversations or old backups.

## WhatsApp

The same brain, in text. Only fresh direct messages from numbers you allowed are read: no groups,
media, quotes or history. Messages and replies are written down first, so a restart loses
nothing. If she cannot tell whether a message was sent, she says so instead of sending it twice.
`/stop` stops her work.

## Rules that are enforced, not requested

| Rule | Where |
| --- | --- |
| A request runs once | IDs stored before anything starts |
| In a meeting, only your own microphone gives orders | The server, from which audio stream had sound |
| Only `finish_job` completes a job | The job service |
| Background work cannot change memories, her look or the whiteboard | Those tools refuse |
| Settings are saved only if they work | Tried first |
| Her own updates pass tests and a trial run | The supervisor, outside her code |

These prevent mistakes. **They are not a security boundary.** She and her workers run as your user
with a real shell. Treat access to her as access to that account.

## What is stored

Everything is in [her folder](server.md#where-things-are) on the server, readable only by its user: `thea.db` (conversations,
memories, jobs, settings), `brain/` (her working conversation), `whatsapp/` and `tailscale/` (their
logins), `vikunja/` (the board) and `releases/`. Logs leave out what was said.
