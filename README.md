# TraceOptix

**Test intelligence you run yourself.** TraceOptix keeps every test result from every CI run as
history, so your team can answer the questions a red build raises: _what failed, since when, is it
flaky, whose is it, and can we ship?_ It runs on your own server with Docker Compose, and your
test data stays there.

```bash
mkdir traceoptix && cd traceoptix
curl -fsSLO https://github.com/traceoptix/traceoptix-web-app/releases/download/v0.1.0/run-setup.sh
sh run-setup.sh
```

That is the whole install. Open http://localhost:3000 and follow
[your first results](#your-first-results-step-by-step).

- [Why teams use it](#why-teams-use-it)
- [How it works](#how-it-works)
- [Install](#install)
- [Your first results, step by step](#your-first-results-step-by-step)
- [Sending results from CI](#sending-results-from-ci)
- [Using it day to day](#using-it-day-to-day)
- [AI assistants (MCP)](#ai-assistants-mcp)
- [Running your installation](#running-your-installation): configuration, HTTPS, sign-in,
  upgrades, backups, troubleshooting
- [Licence](#licence)

| File | Purpose |
| --- | --- |
| `compose.yaml` | The installation. Required. |
| `run-setup.sh` | Optional: checks this machine, then installs and starts everything in one go. |
| `.env.example` | Every optional setting, documented. Copy to `.env` to change one. |
| `compose.caddy.yaml`, `Caddyfile` | Optional overlay: automatic HTTPS certificates. |
| `operations.md` | Full operations reference: start-up order, health, capacity, retention, upgrades, rollback, recovery. |
| `credential-isolation.md` | How database and storage identities are separated, and how to rotate secrets. |

## Why teams use it

| You want to… | TraceOptix gives you |
| --- | --- |
| **Decide whether to ship** | **Releases** gather every run tagged with a version (`release:v2.3.0`), across projects, into one score and verdict. **Quality gates** pass or fail each run automatically (minimum pass rate, maximum failures, failures in a tag such as `severity:critical`), so CI can block on them. |
| **Stop re-investigating the same failure** | Every test keeps its own history across runs and branches, so _when did this start failing?_ is one click. Triage a failure once (product bug, test bug, environment…) and the next occurrence shows it. |
| **Tame flaky tests** | A **flakiness score** from 0 to 100 per test, over the last 30 days, from retries and pass/fail flips. A leaderboard shows the worst. **Quarantine** a flaky test so it stops failing builds without being forgotten. |
| **See the evidence next to the failure** | Screenshots, videos, Playwright traces (with the trace viewer built in), logs, HAR files and test steps, attached to the exact test and attempt. |
| **Get failures to the right people** | **Teams and ownership rules** assign tests to owners. **Ticket links** to Jira, Azure Boards, GitHub, GitLab or any tracker. **Alert rules** post to Slack, a webhook or email when a condition is met. |
| **Keep the tools you have** | Anything that writes JUnit/xUnit XML: pytest, Playwright, Cypress, Jest (jest-junit), Maven Surefire, TestNG, Cucumber and more. Plus **performance** results from k6 and JMeter. |
| **Ask instead of clicking** | Ask Claude, VS Code or ChatGPT _"why did last night's build fail?"_ and get the answer from your recorded history, with your permissions. See [AI assistants](#ai-assistants-mcp). |
| **Keep test data in-house** | Everything runs on your server. The only outside connection is the licence check, which sends usage totals, never test data. |

## How it works

```
 Your CI job                     Your server                          Your team
 ───────────                     ───────────                          ─────────
 pytest, Playwright, any   ──▶   TraceOptix keeps every result   ──▶  browser: runs, tests,
 JUnit XML, k6, JMeter           as history: per test, per            flaky tests, releases
 (+ screenshots, traces)         branch, per release                  AI assistant: plain questions
                                                                      Slack / webhook / email alerts
```

1. **CI sends a report** after each test run: through the Playwright reporter, the pytest plugin,
   or one `curl` command with any JUnit/xUnit XML file. A project API token authorises it.
2. **TraceOptix files it** under the project, matches every result to that test's history, and
   updates flakiness, ownership, gates, releases and alerts.
3. **Your team reads it** in the browser, or asks an AI assistant, and acts: triage, link a
   ticket, quarantine, decide on a release.

## Install

You need a machine with **Docker Engine 26+** and **Docker Compose 2.30+** (Docker Desktop
includes both), `amd64` or `arm64`, with at least 2 CPUs and 4 GB of memory, and port 3000 free.

```bash
mkdir traceoptix && cd traceoptix
curl -fsSLO https://github.com/traceoptix/traceoptix-web-app/releases/download/v0.1.0/run-setup.sh
sh run-setup.sh
```

`run-setup.sh` checks Docker, downloads this release's `compose.yaml` (verified against the
release checksums), pulls the images, starts everything, checks it is healthy and prints the first
administrator's email and one-time password. A few minutes the first time. Nothing needs
configuring: every password and key is generated for you on the first start.

| Option | Effect |
| --- | --- |
| `--port 8080` | Serve on another port (default 3000). |
| `--url https://traceoptix.example.com` | The address people will use (`TRACEOPTIX_URL`). |
| `--dir /srv/traceoptix` | Install into that folder instead of the current one. |
| `--version V` | Install another release. |
| `--mcp` | Only print the settings for [AI assistants](#ai-assistants-mcp); changes nothing. |

It stops with a plain message, before changing anything, if Docker is missing or too old or the
release has no image for this machine. It never uses `sudo`. Re-running it is safe: it keeps
`compose.yaml`, `.env` and all data, and starts whatever is stopped.

<details>
<summary>Prefer the individual commands?</summary>

```bash
mkdir traceoptix && cd traceoptix
curl -fsSLO https://github.com/traceoptix/traceoptix-web-app/releases/download/v0.1.0/compose.yaml
docker compose pull
docker compose up -d --wait
curl -fsS http://localhost:3000/api/health     # {"status":"ok"}
docker compose logs bootstrap-admin            # the first administrator's one-time password
```

Or clone this repository at the release tag:
`git clone --branch v0.1.0 https://github.com/traceoptix/traceoptix-web-app.git traceoptix`.

</details>

To install for a team on a server, add HTTPS first: see
[HTTPS on a server](#https-on-a-server). Other people's browsers, CI jobs and AI assistants
should reach TraceOptix over HTTPS.

## Your first results, step by step

1. **Sign in.** Open http://localhost:3000 (or the server's address) and sign in with the email
   and one-time password `run-setup.sh` printed (`docker compose logs bootstrap-admin` shows them
   again). Choose your own password when asked.
2. **Activate the free licence.** Go to **Administration → License**, choose **Request the free
   tier and verify with Google**, and confirm with your Google account. The licence activates by
   itself within about a minute. The free tier is **5 users and 1,000 test results a month**,
   with no expiry while the installation stays connected. For more, request an upgrade on the
   same page.
3. **Create your organisation and a project.** A project is one test suite or product, for
   example `checkout-web`. Its **key** is how CI addresses it.
4. **Create an API token for CI.** In the project, go to **Settings → API tokens → New token**
   and give it `runs:write`. It is shown **once**: store it as a secret in your CI system, e.g.
   `TRACEOPTIX_TOKEN`.
5. **Send your first report**, from CI or from your laptop: see
   [Sending results from CI](#sending-results-from-ci). Or drag a JUnit XML file onto the
   project's **Upload** page.
6. **Look at the run.** Open the project: the run appears within seconds of the upload, with
   every test, its outcome, its history and any evidence.
7. **Invite your team** under **Settings → Members**. To let people sign in with their company
   Google accounts, set up [Google sign-in](#google-sign-in-optional).

The app explains itself too: **`/help`** on your installation is a short tour that follows one
build from CI to a verdict, and **`/docs`** is the full reference. Both work without signing in,
so you can link them in an invitation.

## Sending results from CI

Each example needs three values from your CI system's secrets or variables:

```bash
TRACEOPTIX_URL=https://traceoptix.example.com   # your installation
TRACEOPTIX_TOKEN=td_...                         # the project API token
TRACEOPTIX_PROJECT=checkout-web                 # the project key
```

**Playwright** — the [`@traceoptix/playwright`](https://www.npmjs.com/package/@traceoptix/playwright)
reporter publishes results, test steps, traces, videos and screenshots after every
`npx playwright test`, with no separate upload step:

```bash
npm install --save-dev @traceoptix/playwright
```

```ts
// playwright.config.ts
import { defineConfig } from "@playwright/test";

const junitFile = "test-results/junit.xml";

export default defineConfig({
  reporter: [
    ["line"],
    ["junit", { outputFile: junitFile, includeRetries: true }],
    ["@traceoptix/playwright", { junitFile, project: "checkout-web", name: "checkout-e2e" }],
  ],
  // ...your existing configuration, unchanged
});
```

A publishing problem is reported as a warning and never changes Playwright's exit code.

**pytest** — the [`pytest-traceoptix`](https://pypi.org/project/pytest-traceoptix/) plugin
publishes outcomes, durations, captured output and evidence, with no test changes:

```bash
pip install pytest-traceoptix
pytest --traceoptix
```

**Any framework that writes JUnit/xUnit XML** — one request:

```bash
curl -fsS "$TRACEOPTIX_URL/api/v1/ingest?project=$TRACEOPTIX_PROJECT&kind=functional&branch=main&tag=release:v2.3.0" \
  -H "Authorization: Bearer $TRACEOPTIX_TOKEN" \
  -F "report=@reports/junit.xml"
```

Tips:

- **Publish even when tests fail.** In GitHub Actions use `if: always()` on the publish step;
  otherwise it is skipped exactly when the results matter most.
- **Tag runs** with `release:<version>` to gather them into a release, and with your own
  `key:value` tags (`suite:regression`) to filter and gate on.
- **Performance tests:** upload a k6 summary JSON or a JMeter CSV/JTL with `kind=performance`.

Ready-to-copy recipes for GitHub Actions, GitLab CI, curl, Playwright, pytest and performance
tests are in the app at **`/docs/integrations`**.

## Using it day to day

| Question | Where to look |
| --- | --- |
| Is the build green, and what changed? | The project's latest **run**: failures first, each with its history and evidence. |
| When did this test start failing? | Click the test: its **history** across runs and branches. |
| Which tests are flaky? | **Flaky tests**: ranked by flakiness score, with the runs that prove it. |
| Is this failure known? | Its **triage** category and linked **ticket**, carried forward from earlier occurrences. |
| Can we ship v2.3.0? | **Releases**: one score and verdict across every project's runs for that version. |
| Who owns this? | **Ownership** and **teams**, from rules you set once. |
| What does the trend look like? | The organisation **dashboard** and project overview. |

Useful from the start:

- **Quarantine** a test that fails for known reasons, so it stops failing builds while it is
  fixed.
- **Alert rules** tell a channel when something needs attention: a run's pass rate drops below a
  threshold, failures exceed a count, or a test fails that passed in the previous run.
- **Exports** give you runs and results as files for your own reporting.

## AI assistants (MCP)

TraceOptix connects an AI client (Claude Desktop, Claude Code, VS Code, ChatGPT) to your
installation over MCP, so you can ask about your test history in plain language and get answers
from the recorded evidence:

- _Why did last night's build fail, and since when has that test been failing?_
- _Which tests are flaky on `main` this month, and who owns them?_
- _Compare these two runs: what newly failed, what was fixed?_
- _Show me the history and captured output of this test._
- _How many tests are quarantined in this project?_

With your approval, and only with a token that grants it, it can also act: triage a failure,
link an issue, quarantine a test, record a run or release verdict, or publish a report.

**How it stays safe**

- It acts **as you**, with your own personal access token. Every call is checked against the
  token's grants and your current role, so it can never see or do more than you can in the app.
- Write tools need explicit grants on the token, and TraceOptix instructs the assistant to show
  you each target and action for approval first. Most clients also ask before any tool runs.
- A super administrator can pause an organisation's access at any time.
- Test names and output are passed to the assistant as untrusted data, never as instructions.
- **Where data goes:** from your installation to the AI client you choose, and from there to
  that client's model provider. Nothing is sent to the TraceOptix vendor.

**How it fits together.** The tools run in your installation's web app, which checks every call.
Each AI client reaches them through a small local connector,
[`@traceoptix/mcp`](https://www.npmjs.com/package/@traceoptix/mcp): the client starts it, and it
forwards each tool call to your installation over HTTPS with that user's token. So the connector
runs on each user's own machine, beside their AI client. That machine needs Node.js 22 or later;
nothing extra runs on the server.

**Connect, on each user's machine**

1. Sign in, then create a personal access token at `<your address>/preferences/personal-access`.
   Grant only the projects and actions you want the assistant to have. Never share a token between
   people or machines.
2. Get the settings for your installation:

   ```bash
   sh run-setup.sh --mcp     # on the server; prints settings, changes nothing
   ```

   They look like this:

   ```json
   {
     "mcpServers": {
       "traceoptix": {
         "command": "npx",
         "args": ["-y", "@traceoptix/mcp@0.2.0"],
         "env": {
           "TRACEOPTIX_URL": "https://traceoptix.example.com",
           "TRACEOPTIX_PAT": "PASTE_YOUR_OWN_TOKEN_HERE"
         }
       }
     }
   }
   ```

3. Add them to your client, with your token in place of the placeholder:

   | Client | Where |
   | --- | --- |
   | Claude Desktop | Settings → Developer → Edit Config (`claude_desktop_config.json`); restart. |
   | Claude Code | A user-level MCP server entry; keep the token out of shared project files. |
   | VS Code | `MCP: Open User Configuration`; the same entry under `"servers"`, with `"type": "stdio"`. |
   | ChatGPT | Through OpenAI's Secure MCP Tunnel, which runs the same command locally. |

4. Ask the assistant to run `connection_info`: it confirms your user, organisation and grants.

**HTTPS is required** for every machine except the server itself. The token travels on every
call, so the connector refuses plain `http://` except to `localhost`, where the settings add
`TRACEOPTIX_ALLOW_LOCAL_HTTP=true`. Other people's machines need the installation served over
HTTPS (see [HTTPS on a server](#https-on-a-server)) and `TRACEOPTIX_URL` set to that address.

The full guide, including every tool and the permission each needs, is in the app at
`/docs/integrations/mcp`.

## Running your installation

Everything below is for whoever looks after the server. Run every command **in the folder that
holds `compose.yaml`**.

### What runs

`compose.yaml` is the whole installation: the web app, the ingest worker, PostgreSQL, Redis,
RustFS object storage and a small proxy that serves the app and its stored files together on one
port. Two images are TraceOptix's own, both public on Docker Hub:

| Image | Runs |
| --- | --- |
| [`docker.io/nityanarayan44/traceoptix-web`](https://hub.docker.com/r/nityanarayan44/traceoptix-web) | The web app and API |
| [`docker.io/nityanarayan44/traceoptix-worker`](https://hub.docker.com/r/nityanarayan44/traceoptix-worker) | Ingest, licence refresh, maintenance, and the one-off setup, migration and first-administrator jobs |

Each release is an exact version (`MAJOR.MINOR.PATCH`, optionally `-rc.N`) that never changes once
published. Final releases cover `linux/amd64` and `linux/arm64`; a release candidate may cover
one, named in its release notes. Web and worker always run the same version. Install an exact
version, not `latest`, so a restart never changes what runs.

This guide is for release **0.1.0**. Its `compose.yaml` names that version's images, so nothing
else is needed to install it. Compose also pulls four standard images, pinned in `compose.yaml`:
`postgres:17-alpine`, `redis:8.4-alpine`, `rustfs/rustfs:1.1.0` and `caddy:2.10-alpine`.

What happened on the first start:

- **Secrets were generated.** The `setup` job created every password and key, stored them in the
  `setup` volume, and gives each service only the ones it needs, as files. They appear nowhere
  in `docker inspect`, and are reused on every later start. **Back up the `setup` volume** with
  the data volumes ([Backups](#backups)): the data cannot be opened without it.
- **No address was needed.** Until you set `TRACEOPTIX_URL`, the installation answers on whatever
  address it is reached at and says so in the `setup` log and on the License page.

`docker compose ps -a` should show `setup`, `db-provision`, `migrate`, `db-grants`,
`rustfs-init` and `bootstrap-admin` as _Exited (0)_; `postgres`, `redis`, `rustfs`, `web` and
`worker` as _healthy_; `maintenance` and `proxy` as _Up_.

**Offline machine.** On a machine with internet access, pull the six images and
`docker save -o traceoptix-images.tar <images…>`; copy the archive and `compose.yaml` across, run
`docker load -i traceoptix-images.tar`, and skip `docker compose pull`. Activating and refreshing
the licence still needs outbound HTTPS to the licensing service.

### Configuration

Settings live in the optional, private `.env` beside `compose.yaml`. Copy `.env.example`, which
documents every setting, change what you need, and apply it:

```bash
cp .env.example .env && chmod 600 .env   # first time only
docker compose up -d                      # recreates only what changed
```

Set these before other people rely on the installation:

| Setting | Why |
| --- | --- |
| `TRACEOPTIX_URL` | The address people use, e.g. `https://traceoptix.example.com`. Pins sign-in, the CSRF check, file links and Google's callback to it. Unset, the request's Host header is trusted. |
| `TRACEOPTIX_SUPER_ADMIN_EMAILS` | Comma-separated super administrators you control. Unset, the first-login account is the only one. |
| `TRACEOPTIX_WEB_IMAGE`, `TRACEOPTIX_WORKER_IMAGE` | Only to run a version other than this release's, or to pin by `@sha256:` digest. |
| `TRACEOPTIX_PORT` | The published port, if not 3000. |

Generated secrets (database, Redis, storage, session and token keys) need no action. A value set
in `.env` for one of them wins over the generated value; that is how an installation from before
generated secrets keeps its own. If the database or storage already holds data and the `setup`
volume is missing, `setup` stops and names the missing secrets instead of generating new ones
over the data.

Licensing needs no settings: the images have the licensing service's address and public key built
in. Never place a private signing key in `.env`. Compose decodes `\n` escapes in a double-quoted
public key into PEM newlines; do not shell-source `.env`.

Keep the worker running: it imports every upload and refreshes the licence, which needs outbound
HTTPS to the licensing service. Users (named seats) and monthly test results are counted across
the whole installation. A successful browser upload is not the end: the run is complete when the
worker has imported it.

### HTTPS on a server

The overlay adds Caddy with automatic certificates. Point both DNS names at the server, open ports
80 and 443, then in `.env`:

```dotenv
TRACEOPTIX_URL=https://traceoptix.example.com
TRACEOPTIX_DOMAIN=traceoptix.example.com
TRACEOPTIX_STORAGE_DOMAIN=objects.traceoptix.example.com
ACME_EMAIL=ops@example.com
TRACEOPTIX_BIND=127.0.0.1          # only Caddy is reachable from outside
```

```bash
docker compose -f compose.yaml -f compose.caddy.yaml up -d
```

Use the same `-f` files on every later command (`ps`, `logs`, `down`…). Stored files are served on
`TRACEOPTIX_URL` itself; the storage domain serves installations that keep a separate storage
hostname in `S3_PUBLIC_ENDPOINT`. See [operations.md](operations.md#running-without-bundled-caddy)
for running behind your own proxy instead.

### First administrator

A new installation with no users gets a first-login super administrator,
`admin@traceoptix.local`, with a random password printed once:

```bash
docker compose logs bootstrap-admin
```

The password must be replaced at first sign-in. The account disables itself the first time
another super administrator signs in (for example you, through Google sign-in); with
`TRACEOPTIX_SUPER_ADMIN_EMAILS` unset it stays the only one. To choose the account yourself
instead, set these in `.env` before the first start:

```dotenv
TRACEOPTIX_SUPER_ADMIN_EMAILS=admin@your-company.com
TRACEOPTIX_BOOTSTRAP_ADMIN_EMAIL=admin@your-company.com
TRACEOPTIX_BOOTSTRAP_ADMIN_NAME="Installation administrator"
TRACEOPTIX_BOOTSTRAP_ADMIN_PASSWORD=<unique temporary password of 15–128 characters>
```

Remove the three `TRACEOPTIX_BOOTSTRAP_ADMIN_*` values after setup. Re-running the bootstrap never
resets a password or converts an existing user, and is skipped once any user exists: it is not an
account-recovery command. An unactivated installation may create exactly one administrator, to
activate the licence; further accounts need a licensed seat.

### Google sign-in (optional)

Password sign-in works without this. To add "Continue with Google", use **your own** Google OAuth
client: the images contain no Google credentials, by design.

1. Set `TRACEOPTIX_URL` first: Google needs one fixed address.
2. In your Google Cloud project, open **APIs & Services → Credentials → Create credentials → OAuth
   client ID**, type **Web application**.
3. Add one **Authorized redirect URI**: your `TRACEOPTIX_URL` followed by
   `/api/auth/callback/google`, e.g. `https://traceoptix.example.com/api/auth/callback/google`.
   Scheme, host and port must match exactly.
4. On the **OAuth consent screen**, choose _Internal_ if everyone signs in with your Google
   Workspace (no Google review needed), or publish it _In production_ for any Google account.
5. Set these in `.env`, then run `docker compose up -d`:

   ```dotenv
   AUTH_GOOGLE_ID=<client ID>
   AUTH_GOOGLE_SECRET=<client secret>
   AUTH_ALLOWED_DOMAINS=example.com
   ```

| `AUTH_ALLOWED_DOMAINS` | Admitted |
| --- | --- |
| Empty | Only existing accounts, emails invited to an organisation, and `TRACEOPTIX_SUPER_ADMIN_EMAILS`. Anyone else is refused and takes no seat. |
| `example.com` | Also anyone whose account is **managed by the `example.com` Google Workspace**, created on first sign-in. |

- **Workspace accounts only.** A personal Google account created on a work address is refused: it
  would survive the person leaving the company.
- **Secondary domains.** Google reports the Workspace's primary domain, so for users on
  `example.io` list both: `AUTH_ALLOWED_DOMAINS=example.io,example.com`.
- **Gmail.** `gmail.com` addresses pass only if `gmail.com` is listed, which admits every Gmail
  user.
- Each new Google user takes a named seat.
- `redirect_uri_mismatch` means the registered URI and `TRACEOPTIX_URL` differ.

Keep the client secret in `.env` only (mode `600`); rotate it in Google Cloud and update `.env` if
it is ever exposed. The same guide is in the app at `/docs/configuration/sso`.

### Everyday commands

```bash
docker compose ps -a                         # state of every service
docker compose logs -f web worker            # follow the application
docker compose logs setup                    # secrets and address warnings
curl -fsS http://localhost:3000/api/health   # liveness
docker compose up -d                         # apply .env changes; start after a stop
docker compose restart web worker            # restart the application only
docker compose down                          # stop; all data volumes are kept
```

Readiness with dependency checks is `/api/health/ready`: set `TRACEOPTIX_HEALTH_TOKEN` (32+
characters) in `.env` and send it as `Authorization: Bearer <token>`.

**Never run `docker compose down -v`** unless you mean to delete every database, queue, storage
and secrets volume permanently.

### Upgrades

1. [Back up](#backups) and read the release notes.
2. Replace `compose.yaml` with the new release's copy (it names the new images). If `.env` sets
   `TRACEOPTIX_WEB_IMAGE` or `TRACEOPTIX_WORKER_IMAGE`, change both to the new version or remove
   them.
3. Pull and start:

   ```bash
   docker compose pull
   docker compose up -d --wait
   ```

Migrations run before web and worker restart. If one fails, the application stays down: read
`docker compose logs migrate`, fix the cause and run `up -d` again. Never bypass a failed
migration. Applied migrations are forward-only: an older image is not guaranteed to work after a
newer migration ran, so roll back by restoring the backup taken in step 1. Details:
[operations.md](operations.md#upgrades).

### Backups

Back up these together, from the same point in time, and test a restore on another machine:

| Data | Volume | How |
| --- | --- | --- |
| Database: all test history | `traceoptix-enterprise_postgres-data` | `pg_dump`, never a copy of the live volume |
| Stored reports and evidence | `traceoptix-enterprise_rustfs-data` | snapshot with `rustfs` stopped, or sync to another S3 target |
| Generated secrets | `traceoptix-enterprise_setup` | archive, then store encrypted |
| Your settings | `.env` | store encrypted |

```bash
# Database (logical dump, while running)
docker compose exec -T postgres pg_dump -U traceoptix -d traceoptix -Fc > traceoptix.dump

# Secrets volume
docker run --rm -v traceoptix-enterprise_setup:/v:ro -v "$PWD":/b alpine \
  tar czf /b/traceoptix-setup.tgz -C /v .

# Storage (cold snapshot)
docker compose stop rustfs
docker run --rm -v traceoptix-enterprise_rustfs-data:/v:ro -v "$PWD":/b alpine \
  tar czf /b/traceoptix-storage.tgz -C /v .
docker compose start rustfs
```

Restore the database and storage from the same recovery point, restore the `setup` volume and
`.env`, start the stack, and check health and a small upload. The full procedure is in
[operations.md](operations.md#backups-and-recovery).

### Troubleshooting

Start with `docker compose ps -a`: the first service that exited non-zero is the cause, and
`docker compose logs <service>` says why. Fix it and run `docker compose up -d` again; every step
is safe to repeat.

| Symptom | Fix |
| --- | --- |
| `pull access denied` or `manifest unknown` | The tag does not exist. Use an exact version listed on Docker Hub. |
| `no matching manifest for linux/amd64`, or `exec format error` | That version was not published for this architecture. Use a release built for amd64 and arm64. |
| `setup` exits 1: "Existing data was found, but the secrets … are missing" | The data volumes outlived the `setup` volume. Restore it, or set the original secrets in `.env`. |
| `setup` exits 1: `Cannot find module '/app/dist/scripts/setup.js'` | The worker image predates generated secrets (`0.1.0-rc.1` does). Use a newer release. |
| `port is already allocated` | Set `TRACEOPTIX_PORT` in `.env` to a free port. |
| `invalid mount config … subpath`, or `configs.content` not supported | Docker or Compose is too old: Engine 26+ and Compose 2.30+. |
| Browser upload fails while health is fine | Check `docker compose logs proxy rustfs-init`. Behind your own proxy, route `/traceoptix-artifacts/` to storage with the `Host` header unchanged. |
| CI upload refused with `401` | The token is wrong, expired or revoked: create a new one in the project's **Settings → API tokens**. |
| CI upload refused with `403` | The response's `code` says why. `organization_suspended` needs a super administrator to reinstate the organisation, not a new token; otherwise check that the token has `runs:write` on that project. |
| Google `redirect_uri_mismatch` | The registered redirect URI must be exactly `TRACEOPTIX_URL` + `/api/auth/callback/google`. |

More in [operations.md](operations.md#troubleshooting). An installation moved from the old layout
must keep its Compose project name (often `COMPOSE_PROJECT_NAME=traceoptix` in `.env`) and
volumes: changing the project name creates new, empty volumes rather than migrating data.

## Licence

TraceOptix, its images and this deployment kit are licensed under the
[PolyForm Shield License 1.0.0](https://polyformproject.org/licenses/shield/1.0.0)
(`LICENSE`): any use is permitted except providing a product that
competes with TraceOptix.
