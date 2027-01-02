# Honeyledger

[![codecov](https://codecov.io/github/kramerc/honeyledger/graph/badge.svg?token=L03QSS837R)](https://codecov.io/github/kramerc/honeyledger)

Honeyledger is a self-hosted personal finance app built on double-entry bookkeeping. It pulls transactions from your banks, crypto wallets, and CSV exports into one ledger that you can read and correct.

## Features

- **Double-entry ledger.** Every transaction moves money between two accounts (asset, liability, equity, expense, or revenue), and balances follow from the transactions.
- **Bank sync** through [SimpleFIN](https://www.simplefin.org/) and [Lunch Flow](https://www.lunchflow.app/). Brokerage positions are shown on the account page but are not posted to the ledger.
- **Crypto wallets** from public chain data: Bitcoin by address or extended public key, and Ethereum (ETH only, no tokens yet) by address. Private keys are never needed and are refused if entered.
- **CSV import** with column mapping, for institutions the bank sync doesn't cover. Files must be comma-separated and have a header row.
- **Import rules** that route transactions to the right account, or exclude them, by matching their description. Rules can also be applied to existing transactions.
- **Duplicate and transfer handling.** The same transaction arriving from several sources is recorded once when the match is clear, and the two sides of a transfer can be merged into one transaction. Anything missed can be combined by hand.
- **Dashboard** with net worth per currency, recent transactions, and connections that need attention.
- **Passkeys** as an alternative to signing in with a password.

## Project status

Honeyledger is under active development. Before relying on it, know that:

- Bank credentials (the SimpleFIN access URL and Lunch Flow API key) are not yet encrypted in the database ([issue 85](https://github.com/kramerc/honeyledger/issues/85)). Protect the database and its backups accordingly.
- Sign-up is open to anyone who can reach the app, and some data, such as the currency list, is shared by all users. Only expose it to people you trust.
- Connections refresh when you ask them to, not on a schedule.
- Balances in different currencies are listed separately and never converted.

Planned work is in the [issues](https://github.com/kramerc/honeyledger/issues).

## Setting up a development environment

Development happens in [T3 Code](https://t3.codes/), with each piece of work in its own Git worktree. The app runs directly on your machine, so any other editor works too.

1. Install the prerequisites:
   - the Ruby version in [`.ruby-version`](.ruby-version)
   - PostgreSQL (version 18 is what the Dev Container uses), running, with a role for your operating system user that can create databases
   - libvips
   - a C compiler, `make`, and the OpenSSL and libpq development headers, for gems with native extensions
   - Chrome, for the system tests
2. Clone the repo and set it up. On Windows, do this under [WSL](https://learn.microsoft.com/en-us/windows/wsl/install).
   ```
   git clone https://github.com/kramerc/honeyledger.git
   cd honeyledger
   bin/setup --skip-server
   ```

### T3 Code

1. Add the cloned repo as a project in T3 Code.
2. Import the scripts from [`t3.json`](t3.json) into the project's settings. This is needed once, and adds actions for the dev server, tests, and lint.
3. Start each thread in a new worktree. The imported setup script runs `bin/worktree-setup` before the agent starts, which links your local secrets and `.env` files, installs missing gems, and prepares databases for that worktree alone.

If a worktree was created without the setup script, run `bin/worktree-setup` in it by hand. [`AGENTS.md`](AGENTS.md#parallel-development) covers worktrees in more detail, including cleanup and other agents.

### Alternative: Dev Container

The repository also has a Dev Container config that supplies Ruby, PostgreSQL, and a browser for the system tests. To use it with [Visual Studio Code](https://code.visualstudio.com/):
1. Set up Docker with [Docker Desktop](https://docs.docker.com/get-started/introduction/get-docker-desktop/) (Windows/Linux/Mac) or with [Docker Engine](https://docs.docker.com/engine/install/) (Linux).
2. Set up Dev Containers in Visual Studio Code by following the [Dev Containers tutorial](https://code.visualstudio.com/docs/devcontainers/tutorial).
3. Clone the repo. On Windows, this should be done under [WSL](https://learn.microsoft.com/en-us/windows/wsl/install) for the best compatibility.
   ```
   git clone https://github.com/kramerc/honeyledger.git
   ```
4. Open the repo in Visual Studio Code:
   ```
   code honeyledger
   ```
5. Reopen the repo in Container. Visual Studio Code should prompt asking to do so. If it does not, open the Command Palette (`F1`) and run **Dev Containers: Reopen in Container**.

The container takes a few minutes to build the first time, and it installs the gems and prepares the database for you. The passkey system tests currently fail in it ([issue 344](https://github.com/kramerc/honeyledger/issues/344)).

## Running

Start the development server with:

```
bin/dev
```

It listens on <http://localhost:3000>, or the next free port if that one is taken. Linked Git worktrees each get their own port, printed at startup, and their own databases. Sign up for an account in the app to get started.

In T3 Code, choose **Reset demo and start dev server** to create or replace the demo user before starting the server. Choose **Dev server** on later launches to keep your changes. If the new action is missing, import it from [`t3.json`](t3.json) in the project settings.

To seed the demo from a terminal without starting a server, run:

```
bin/rails demo:seed
```

It creates a demo user, `demo@example.com` with the password `password123`, with about five months of made-up transactions and a brokerage account with positions. Once it exists, the login page comes prefilled with those credentials. Running it again deletes that user, along with any changes made to it, and builds it afresh; other users are never touched. Only the dates follow the current day. It runs only in development. The demo's SimpleFIN connection is fake, so refreshing it always fails.

Local environment variables can go in a `.env` or `.env.development` file, both of which Git ignores. `PORT` and `RAILS_ENV` are the exceptions: set those in the shell. Nothing is required, but Ethereum wallets are only offered once `EVM_EXPLORER_API_KEY` is set (see [Configuration](#configuration)).

## Tests and checks

```
bin/rails test           # Unit and integration tests
bin/rails test:system    # Browser tests
bin/rubocop              # Style
bin/brakeman --no-pager  # Security scan of the code
bin/bundler-audit        # Known vulnerabilities in gems
bin/importmap audit      # Known vulnerabilities in JavaScript packages
```

All of these must pass before a pull request is merged.

## Deployment

Each push to `main` publishes a `linux/amd64` image to `ghcr.io/kramerc/honeyledger`, tagged `main` and `sha-` plus the first seven characters of the commit, such as `sha-76e4355`. Pin a `sha-` tag for a stable deployment. A build still running when a newer push arrives is cancelled, so not every commit has an image.

The repository also has a [Kamal](https://kamal-deploy.org/) config in [`config/deploy.yml`](config/deploy.yml), but it is only a starting point. Besides replacing its placeholder values, add the variables below under `env` (with secrets also in `.kamal/secrets`) and enable its `proxy` block for TLS.

The app needs:

- **PostgreSQL**, with a role named `honeyledger`. It uses four databases: `honeyledger_production` and the same name with `_cache`, `_queue`, and `_cable` appended. The container creates and migrates them on boot if the role may create databases; otherwise create them first.
- **A reverse proxy that terminates TLS.** The container serves HTTP on port 80, and the app assumes that visitors reach it over HTTPS.
- **A persistent volume** at `/rails/storage` for uploaded CSV files, writable by user ID 1000. If background jobs run in a separate container, it needs the same volume and environment variables.

### Configuration

These are the production settings. In development, setting `DB_HOST` also switches the database login to `postgres` / `postgres`.

| Variable | Purpose |
| --- | --- |
| `SECRET_KEY_BASE` | Required unless you supply `RAILS_MASTER_KEY` for your own credentials file. Generate one with `bin/rails secret`. |
| `DB_HOST` | PostgreSQL host. |
| `HONEYLEDGER_DATABASE_PASSWORD` | Password for the `honeyledger` role. |
| `SOLID_QUEUE_IN_PUMA` | Set to `true` to run background jobs in the web process. To run `bin/jobs` separately instead, leave it unset, since any value turns it on. Without either, nothing syncs, imports, or sends mail. |
| `APP_HOST` | Public hostname used in emailed links. Required once `SMTP_ADDRESS` is set. |
| `SMTP_ADDRESS`, `SMTP_PORT`, `SMTP_USERNAME`, `SMTP_PASSWORD`, `MAILER_FROM` | Outgoing mail for password resets. The port defaults to 587. Set `MAILER_FROM` too, or mail is sent from a placeholder address. |
| `WEBAUTHN_ALLOWED_ORIGINS` | Public origin, such as `https://ledger.example.com`. Passkeys stay hidden until it is set. Separate several with commas and set `WEBAUTHN_RP_ID` to the domain they share. |
| `ESPLORA_URL` | Esplora API for Bitcoin wallets. Defaults to `https://mempool.space/api`. Point it at your own server to keep lookups private, including the API path if it has one. |
| `EVM_EXPLORER_API_KEY` | API key for the Ethereum explorer. Ethereum wallets are not offered without it. |
| `EVM_EXPLORER`, `EVM_EXPLORER_URL` | Ethereum explorer: `blockscout` (default) or `etherscan`, and an optional base URL override. |

## Further reading

- [`AGENTS.md`](AGENTS.md): architecture, conventions, and pull request workflow, for people as well as coding agents
- [`DESIGN.md`](DESIGN.md): the UI design system
