---
title: Her server
about: Running Thea’s server, her voice, Tailscale, WhatsApp, backups and every setting.
order: 2
---

To install her, follow [Install](../src/pages/install.astro). This page is about what comes after.

## Day to day

She comes with a command, `thea`, for looking after her on the server. She starts with the machine, and comes back by
herself after a crash.

| Command | What it does |
| --- | --- |
| `thea start` | Sets her up the first time, then starts her |
| `thea stop`, `thea restart` | Stops her, or starts her again |
| `thea status` | Is she running, and where |
| `thea doctor` | Checks everything, and says how to fix what is wrong |
| `thea configure` | [Changes what she uses](#configuring-her) |
| `thea update` | Gets a newer version. `--check` only looks. |
| `thea backup` | [Makes, lists or puts back a backup](#backups) |
| `thea logs` | Follows what she is doing |
| `thea uninstall` | Removes her and keeps what she knows. `--purge` deletes that too. |

**Only a full disk, a taken port or a broken setting stops her.** Anything else that is missing switches off that part
alone: without Azure there is no voice, without Rex jobs wait on the board. Setting her up needs an Azure sign-in,
but if it runs out later she keeps working on WhatsApp and jobs.

## Updates

**She updates by herself**, at night, a day after a release. The Mac app does too, when you are not using it. **Updates** in the Mac app
shows the version of each part, updates them when you ask, and turns this off. `thea update` does the server's part in a terminal.

The server waits until nobody is talking to her, copies her database, and switches. If the new version does not
start within a minute, the old version and that copy come back. A version that failed is not tried again until you ask.

Every release is signed, and she and the app refuse one that is not. An update brings its own Node, Pi, job board and Tailscale. Rex and the
Azure CLI are yours to update. On an iPhone, turn on automatic updates in TestFlight.

From 0.3.0 or before, do it by hand once: run `thea update`, and [download the Mac app](https://theaagent.app/install/) again.

## Configuring her

`thea configure` shows what she uses now. Name one to change it.

| Command | What it does |
| --- | --- |
| `thea configure azure` | Picks a voice model you have, or creates one. [What it creates](azure.md) |
| `thea configure login` | Signs in to [an AI account](#what-she-thinks-with), which she thinks with |
| `thea configure backups` | Creates private storage and turns on nightly backups |
| `thea configure tailscale off` | Keeps her to this machine only; `on` lets your devices reach her |
| `thea configure name NAME` | Her name on your Tailscale network |
| `thea configure folder PATH` | The folder she works from. Yours, to begin with. |
| `thea configure tools off` | Stops her using the MCP servers you set up in Pi |
| `thea configure port NUMBER` | Her port on this machine |

Everything else is in the Mac app, on the page it belongs to. **Server** has her voice, brain, workers and backups. Changes
there need no restart, and are saved only once they work:

| Setting | Takes effect |
| --- | --- |
| Voice: address, model, Azure sign-in, hanging up after silence | Next call |
| Brain: model and thinking | At once; the conversation continues |
| Workers: on or off, model, thinking, how many at once (1 to 4) | New jobs |
| Following up by herself, and how often | At once |

## What she thinks with

Her brain and her workers use [Pi](https://github.com/earendil-works/pi), so any account Pi can sign in to will do: Anthropic, OpenAI,
GitHub Copilot, OpenRouter, xAI and more, or an API key for many others. A model of your own works too, through Pi's `models.json`.

In the Mac app, open **Server → AI accounts**. **Add** signs in to a subscription you have, or takes an API key, which is tried before it is kept.
You can have several, and choose a model from any of them below. Her brain and her workers can use different ones. On the server itself,
`thea configure login` does the same. If you already use Pi on that machine, she starts with the accounts it has.

Keys and sign-ins are kept by Pi on the server, and never sent back to the app. Signing out there signs Pi out too.

Until you choose, she uses the model Pi would. For quick answers aloud, a small, fast model suits her brain best. She never switches to another
account or model by herself.

## Voice: Microsoft Foundry

Her voice is a `gpt-live-1.2` model in your own Azure subscription. `thea configure azure` finds one or creates it. Sign-in is
by your Azure identity, never a key, and Azure charges you for calls.

## Reaching her: Tailscale

The server and both apps contain Tailscale themselves, so the machines they run on do not need it.

1. `thea start` shows a sign-in link the first time. `thea status` shows it again.
2. In your Tailscale admin console, turn on **MagicDNS** and **HTTPS certificates**.
3. In each app, sign in to the same network. She is found for you.
4. In the admin console, **turn off key expiry** for `thea`. Otherwise she drops off the network
   when her key runs out, after 180 days by default.

There is no other login: anyone on that network can use her. She is never made public. To use an
address instead, type it on the Server page; plain `http` is accepted only for the same machine.

## Workers

Workers do longer jobs in the background. They are Pi sessions in [Rex](https://superlogical.com), a terminal multiplexer, so you can
watch or join one. With Rex running, they start by themselves. Turn them off in the Mac app, under **Server**.

Jobs are cards on a private board, [Vikunja](https://vikunja.io), which comes with her and listens on this machine only.

## WhatsApp

Use a spare number: the connection is unofficial, and WhatsApp may restrict it.

1. In the Mac app, open **WhatsApp** and turn it on.
2. Choose **Show code**. On the phone Thea will use: WhatsApp → Linked devices → Link a device.
3. Add the numbers that may message her, with country codes.

**A number you add can make her do anything**, including running commands on her server. With none
added, only the linked phone's own *Message yourself* chat works. Do not link two assistants to one
number: both would answer.

## Backups

Every night after three, her database, settings, brain and job board are encrypted on the server with
[age](https://age-encryption.org), then sent to Azure storage. Only your recovery key opens them, and
the server never keeps it. They expire after 30 days. If three in a row fail, she tells you on WhatsApp.

```sh
thea configure backups                  # creates the storage, makes a first backup, and tries restoring it
thea backup list
thea backup restore KEY_FILE            # the latest; add a name from the list for another
```

**Your recovery key is shown once.** Keep it away from the server. To restore, put it in a file. What she knew before
is kept in a folder beside the restored copy, until you delete it.

On a new machine, [install her](../src/pages/install.astro), run `az login`, then restore with the storage account's name at the end:
`thea backup restore KEY_FILE latest STORAGE_ACCOUNT`. Her WhatsApp and Tailscale sign-ins are not in backups, so
sign in to those again.

The server must be able to reach the storage over the network. Some companies block that.

## Where things are

Everything is in `~/.local/share/thea`:

| | |
| --- | --- |
| `.local` | What she knows: conversations, memories, jobs and sign-ins |
| `.env` | Settings for the server itself. `thea configure` changes it for you. |
| `versions` | The program: the version in use and the one before |
