# Setting her up

## The server

Runs on Linux (tested on Ubuntu) with Node 24 or later. You also need:

- **Go**, to build the small Tailscale helper
- **Azure CLI**, signed in (`az login`) as someone with *Cognitive Services User* and *Cognitive Services OpenAI User* on the Foundry resource
- **Pi**, signed in to GitHub Copilot: run `pi` once and use `/login`
- **[Rex](#workers)**, if you want background workers

```sh
cp .env.example .env
npx --yes @yarnpkg/cli-dist@4.19.0 install --immutable
npx --yes @yarnpkg/cli-dist@4.19.0 build
npx --yes @yarnpkg/cli-dist@4.19.0 start
```

She listens on `127.0.0.1:4310` and serves an API only; there is no web page. `.env` gives the
starting values. Everything in [Settings](#settings) can be set later from the Mac app.

To run her under the supervisor, which adds self-updates and rollback, see
[Changing herself](self-updates.md).

## Voice: Microsoft Foundry

Create a Foundry resource with a `gpt-live-1.2` deployment ([Bicep for one](azure.md)), then put its
address on the app's **Server** page, or in `.env` as `THEA_FOUNDRY_ENDPOINT`. Sign-in is by your
Azure identity, never a key. `THEA_AZURE_CREDENTIAL` is `azure-cli` for your own login or
`managed-identity` for a service. Calls are billed by Azure.

## Reaching her: Tailscale

The server and both apps contain Tailscale themselves, so the machines they run on do not need it.

1. Start the server. It prints a sign-in link once. (Or set `THEA_TAILSCALE_AUTHKEY` for one start.)
2. In your Tailscale admin console, turn on **MagicDNS** and **HTTPS certificates**.
3. In each app, sign in to the same network. She is found for you.
4. In the admin console, **turn off key expiry** for `thea`. Otherwise she drops off the network
   when her key runs out, after 180 days by default.

There is no other login: anyone on that network can use her. She is never made public. To use an
address instead, type it on the Server page; plain `http` is accepted only for the same machine.

## Workers

Workers are Pi sessions in Rex, a terminal multiplexer, so you can watch or join
one. With Rex running, they start by themselves. `THEA_WORKERS_ENABLED=false` turns them off.

The job board is [Vikunja](https://vikunja.io), running privately beside her:

```sh
bash scripts/probes/setup-local.sh --run                                        # downloads it
node --import tsx --conditions=development scripts/setup-board.ts --run         # sets it up
.local/tools/vikunja --config "$PWD/.local/vikunja/config.yml" web              # runs it
```

Setup makes a token that lasts **90 days**; renew it before then. It listens on this machine only.
`THEA_VIKUNJA_CONFIG=off` turns the board off.

## WhatsApp

Use a spare number: the connection is unofficial, and WhatsApp may restrict it.

1. In the Mac app, open **WhatsApp** and turn it on.
2. Choose **Show code**. On the phone Thea will use: WhatsApp → Linked devices → Link a device.
3. Add the numbers that may message her, with country codes.

**A number you add can make her do anything**, including running commands on her server. With none
added, only the linked phone's own *Message yourself* chat works. Do not link two assistants to one
number: both would answer.

## Settings

On the app's **Server** page. Changes need no restart, are kept in the database, and are saved only
once they work. Saved values win over `.env`.

| Setting | Starts from | Takes effect |
| --- | --- | --- |
| Foundry address | `THEA_FOUNDRY_ENDPOINT` | Next call |
| Voice model | `THEA_LIVE_DEPLOYMENT` | Next call |
| Azure sign-in | `THEA_AZURE_CREDENTIAL` | Next call |
| Hang up after silence (1 to 30 minutes) | `THEA_VOICE_IDLE_MS` | Next call |
| Brain model and thinking | `THEA_BRAIN_MODEL`, `THEA_BRAIN_THINKING` | At once; the conversation continues |
| Workers on or off, model, thinking | `THEA_WORKERS_ENABLED`, `THEA_WORKER_MODEL`, `THEA_WORKER_THINKING` | New jobs |
| Workers at once (1 to 4) | `THEA_WORKER_LIMIT` | New jobs |
| Following up by herself, and how often | `THEA_AUTONOMY_ENABLED`, `THEA_AUTONOMY_MAX_RUNS_PER_HOUR` | At once |

These stay in `.env` and need a restart:

| Variable | For |
| --- | --- |
| `THEA_PORT`, `THEA_DB_PATH`, `THEA_BRAIN_SESSION_DIR` | Where she listens and keeps things |
| `THEA_TAILSCALE`, `THEA_TAILSCALE_NAME` | Built-in Tailscale, and her name on it |
| `THEA_BRAIN_CWD` | The folder her brain works from |
| `THEA_BRAIN_MCP` | Your configured MCP servers, on by default |
| `THEA_BRAIN_TERMINAL` | The live view of her brain in the terminal |
| `THEA_REPOS` | Short names for folders, as JSON: `{"site": "/home/me/site"}` |
| `THEA_RELEASES_ENABLED` | Letting her [change her own code](self-updates.md), off by default |

## Backups

Every night after three, her database, settings, brain and job board are encrypted on the server with
[age](https://age-encryption.org), then sent to Azure storage. Only your recovery key opens them, and
the server never keeps it. They expire after 30 days. If three in a row fail, she tells you on WhatsApp.

1. Create the storage: `deploy/azure/deploy.sh apply` ([more](azure.md)). The server must be able to
   reach it over the network.
2. On the **Server** page, enter the storage account name and choose **Set up**. She makes a key, a
   first backup and a test restore. **The key is shown once.** Nothing is saved unless all of it works.

To restore on a new machine, sign in to Azure and put the key in a file:

```sh
yarn backup list
yarn backup restore KEY_FILE EMPTY_FOLDER latest STORAGE_ACCOUNT
```

With Thea stopped, move `thea/thea.db`, `thea/brain` and `thea/vikunja` into `.local/`, and `thea/env`
to `.env`. Her WhatsApp and Tailscale logins are not in backups: sign in to those again.
