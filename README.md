<div align="center">

<img src="docs/images/thea.png" width="170" alt="Thea: a small glass head floating above a round glass body">

# Thea

**A personal assistant you talk to, who gets things done.**

She listens, remembers, runs jobs while you do something else, joins your meetings,<br>
draws on a whiteboard, and lives on your own server.

[How she works](docs/how-it-works.md) · [Set her up](docs/setup.md) · [The apps](docs/apps.md) · [Meetings and camera](docs/meetings.md) · [Develop](docs/development.md)

</div>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/today-dark.png">
  <img src="docs/images/today-light.png" alt="The Today page: what needs you, what she is working on, and what is coming up">
</picture>

## What she does

| | |
| --- | --- |
| **Talks** | A natural voice conversation. Interrupt her, change your mind, or carry the call from your Mac to your iPhone. |
| **Acts** | Behind the voice is a full coding agent with a shell, files, the web and your connected tools. |
| **Delegates** | Longer work becomes a job for a background worker. She answers its questions, checks the result and tells you. |
| **Remembers** | Your name, what you like, who matters to you. All of it is on one page, and easy to remove. |
| **Reminds** | "At five, call my sister." "Every weekday at eight, tell me what's on." Said aloud, or sent on WhatsApp. |
| **Joins meetings** | In Teams or Zoom she stays quiet until someone says her name, and only takes orders from you. |
| **Appears on camera** | Standing in your room, lit by its own light, with people passing in front. Plus a banner, captions and a whiteboard. |
| **Draws** | Diagrams, lists, tables and charts, hand-drawn in Excalidraw, on her own whiteboard. |
| **Answers messages** | The same Thea on WhatsApp, when you are away. |
| **Improves herself** | Off by default. Ask for a change to her own code. She builds it, tests it, releases it, and rolls back if it fails. |

## How it fits together

```mermaid
flowchart LR
  mac[Mac app] <-->|voice| live[GPT Live<br>Microsoft Foundry]
  phone[iPhone app] <-->|voice| live
  mac & phone <-->|Tailscale| server
  wa[WhatsApp] <--> server
  live <-->|requests and answers| server
  subgraph yours[Your server]
    server[Thea's server] <--> brain[Brain<br>Pi, GitHub Copilot]
    brain --> jobs[Job board]
    jobs --> workers[Workers in Rex]
    server --- db[(SQLite)]
  end
```

Two models share the work. **GPT Live** hears and speaks, and answers small things itself.
Anything about your work, or anything that changes something, goes to the **brain**, which
does it and reports back. The voice may only say something is done once the brain confirms it.
[The full story →](docs/how-it-works.md)

## Start

You need a Linux machine that stays on, an Azure subscription, GitHub Copilot, and a Mac with Xcode for the apps.
There are no public downloads yet, so build the server's installer first:

```sh
az login                                      # on the server; the installer stops without it
node scripts/release.mjs                      # builds the downloads into .local/release

cd apps/apple && ./build.sh                   # on the Mac, builds Thea.app
```

The installer checks the machine, sets everything up and starts her. [How to install it](docs/setup.md)

Open the app, sign in to Tailscale on the **Server** page, and press **Talk**. She asks what to
call you. [Every step and every setting →](docs/setup.md)

## Before you trust her

- **She can do anything your user account can.** She and her workers have a real shell. That is
  the point of her, and it is not a sandbox.
- **There is no login.** Anyone on her Tailscale network can use her. She is never made public.
- **Numbers you allow on WhatsApp have the same power as you.**
- **What stays with you:** conversations, memories and settings are on your server. Audio goes
  to your own Foundry resource, and what the brain reads goes to GitHub Copilot.

## Around the repo

| Folder | What is there |
| --- | --- |
| [`apps/server`](apps/server) | The API: voice sessions, events, settings, whiteboard |
| [`apps/apple`](apps/apple) | One Swift package for the Mac, iPhone and iPad apps, her 3D figure, and the Mac's audio driver and camera |
| [`packages`](packages) | The server's parts: `voice`, `brain`, `tools`, `jobs`, `policy`, `schedule`, `whatsapp`, `tailnet`, `backup`, `db` and more |
| [`pi-extensions/worker`](pi-extensions/worker) | How a worker reports back |
| [`supervisor`](supervisor) | Tests, releases and rolls back new versions of her |
| [`deploy/azure`](deploy/azure) | Everything in Azure, as Bicep |
| [`site`](site) | The website, built with Astro. It shows these docs too. |
| [`scripts/probes`](scripts/probes) | Live checks against the real services |
| [`docs`](docs) | How all of it works |

## Read on

- [**How she works**](docs/how-it-works.md): a request from start to finish, and the rules she follows
- [**Setting her up**](docs/setup.md): server, Foundry, Tailscale, job board, WhatsApp, backups, every setting
- [**The apps**](docs/apps.md): each page on the Mac, the iPhone app, and how she is drawn
- [**Meetings and camera**](docs/meetings.md): Meeting mode, Thea Camera, banner, captions and whiteboard
- [**Changing herself**](docs/self-updates.md): how updates are built, tried and released
- [**Azure**](docs/azure.md): what is deployed and how to change it
- [**Developing**](docs/development.md): checks, probes and conventions

## Licence

[GPL-3.0](LICENSE). Her WhatsApp connection uses a GPL-3.0 library, so the whole project shares that licence.
