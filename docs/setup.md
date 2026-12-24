# Setting her up

## The server

Runs on Linux with systemd, on an Intel, AMD or ARM processor (tested on Ubuntu 24.04). First install the
[Azure CLI](https://aka.ms/install-azure-cli) and sign in with `az login`. Then, as yourself, not root:

```sh
curl -fsSL https://github.com/OWNER/REPO/releases/latest/download/install.sh | sh
```

There is no public release yet, so for now [build one](development.md#releasing-the-server).

It checks the machine first, and changes nothing if something is missing. Then it finds or creates your voice
model, signs you in to GitHub Copilot, makes the job board, starts her and shows a Tailscale link. It brings its
own Node, Pi and Vikunja. She starts with the machine, and comes back by herself after a crash.

| Command | |
| --- | --- |
| `thea doctor` | Checks everything, and says how to fix what is wrong |
| `thea status`, `thea logs` | Is she running, and what is she doing |
| `thea start`, `stop`, `restart` | |
| `thea update` | Gets a newer version. `--check` only looks. |
| `thea login`, `thea azure` | Sign in to GitHub Copilot, or choose her voice model |
| `thea backup` | [Restore a backup](#backups) |
| `thea uninstall` | Keeps what she knows. `--purge` deletes it. |

**Only a full disk, a taken port or a broken setting stops her.** Anything else that is missing switches off that part
alone: without Azure there is no voice, without Rex jobs wait on the board. Azure sign-in is required to install,
but if it runs out later she keeps working on WhatsApp and jobs.

An update waits until nobody is talking to her, copies her database, and switches. If the new version does not
start within a minute, the old version and that copy come back.

Everything is in `~/.local/share/thea`: `.env` for settings, `.local` for what she knows, `versions` for the program.

### From source

Needs Node 24 or later, Go, the Azure CLI, and [Pi](https://github.com/earendil-works/pi) signed in with
`pi auth login github-copilot`. This is also the only way to let her [change her own code](self-updates.md).

```sh
cp .env.example .env
npx --yes @yarnpkg/cli-dist@4.19.0 install --immutable
npx --yes @yarnpkg/cli-dist@4.19.0 build
npx --yes @yarnpkg/cli-dist@4.19.0 start
```

She listens on `127.0.0.1:4310` and serves an API only; there is no web page. `.env` gives the
starting values. Everything in [Settings](#settings) can be set later from the Mac app.

## Voice: Microsoft Foundry

`thea azure` finds or creates this for you. By hand: create a Foundry resource with a `gpt-live-1.2`
deployment ([Bicep](azure.md)), then put its address on the app's **Server** page, or in `.env` as `THEA_FOUNDRY_ENDPOINT`. Sign-in is by your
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

The job board is [Vikunja](https://vikunja.io), running privately beside her. The installer sets it up. From source:

```sh
bash scripts/probes/setup-local.sh --run                                        # downloads it
node --import tsx --conditions=development scripts/setup-board.ts --run         # sets it up
.local/tools/vikunja --config "$PWD/.local/vikunja/config.yml" web              # runs it
```

It listens on this machine only. Boards made before version 0.1.0 have a token that lasts 90 days.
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
thea backup list
thea backup restore KEY_FILE EMPTY_FOLDER latest STORAGE_ACCOUNT
```

With Thea stopped, move `thea/thea.db`, `thea/brain` and `thea/vikunja` into `.local/`, and `thea/env`
to `.env`. Her WhatsApp and Tailscale logins are not in backups: sign in to those again.
