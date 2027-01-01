# AGENTS.md

Guidance for any coding agent working in this repository. Codex, Copilot (coding agent and code review), and Claude Code (via the `@AGENTS.md` import in `CLAUDE.md`) all read this file directly. It is the canonical source: anything true for every agent lives here. A rule that applies to one tool only belongs in that tool's own file (`CLAUDE.md`, `.github/copilot-instructions.md`), which should otherwise defer to this one.

## Overview

Honeyledger is a personal finance management Rails 8.1 app that syncs financial transactions from banks via aggregator APIs (SimpleFIN and Lunch Flow) and supports double-entry bookkeeping.

**Stack:** Ruby on Rails 8.1, PostgreSQL, Rails built-in authentication (`has_secure_password` + `sessions` table), Hotwire (Turbo + Stimulus), Propshaft + importmap, Minitest, Kamal deployment.

## Commands

```bash
bin/dev                                          # Start dev server
bin/rails test                                   # Run all tests
bin/rails test test/models/account_test.rb       # Run a single test file
bin/rails test:system                            # Run system tests (Capybara/Selenium)
bin/rubocop                                      # Lint (Rails Omakase style)
bin/rubocop -a                                   # Lint with auto-fix
bin/brakeman --no-pager                          # Security scan (Ruby)
bin/bundler-audit                                # Security scan (gems)
bin/importmap audit                              # Security scan (JS)
bin/setup                                        # Bootstrap project
                                                 # Local ENV goes in gitignored .env.<RAILS_ENV>[.local] / .env (dotenv; .dockerignore keeps them out of images).
                                                 # Read at Rails boot, so PORT and RAILS_ENV (read earlier by bin/ scripts) still come from the shell
bin/rails db:create db:migrate                   # Set up database
bin/rails demo:seed                              # Create or reset the demo user, demo@example.com / password123 (development only)
bin/worktree-clean --drop                        # Drop test databases left by deleted worktrees
bin/sweep-pr status [123]                        # Review-sweep state of a PR, current branch's by default (see "Review sweep")
bin/triage list                                  # Open issues needing Priority, Size, or a matching Estimate on the board
kamal deploy                                     # Deploy to production
```

## Parallel Development

The repo supports several agent sessions working at once, each in its own git
worktree. **Start isolated work in a worktree**
and reserve the primary checkout — the main clone that the worktrees are linked
from — for review, merging, and anything that must see `main`.

- **Claude Code:** `.claude/worktrees/<name>` (see `CLAUDE.md`).
- **Codex:** `.codex/worktrees/<name>`, created with
  `git worktree add .codex/worktrees/<name> -b codex/<name>` from the primary
  checkout. See [.codex/README.md](.codex/README.md) for session setup.
- **T3 Code (any provider):** start the thread in a new worktree; T3 creates it
  under `~/.t3/worktrees/`, outside the repository, on its own branch. That
  checkout is the session's worktree, so don't create another one from inside
  the thread. `t3.json` holds the shared scripts, including the
  `bin/worktree-setup` run that finishes before the agent starts. T3 uses them
  only after they are imported once into the project's settings, so if a new
  worktree has no `config/master.key` link, run `bin/worktree-setup` by hand.

Choose a unique directory and branch for each session. Reuse the session's
existing worktree when continuing its work; do not create nested worktrees.
Run `bin/worktree-setup` inside a newly created worktree, then keep subsequent
commands and edits in that checkout. A session-start hook cannot prepare a
worktree created later in the session.

Everything derives from the worktree's path, via `config/worktree_database.rb`:

- **Databases.** A linked worktree's development and test databases are named
  `honeyledger_<env>_wt_<label>_<digest>`; the primary checkout keeps the plain
  names and production is untouched. Two sessions can run `bin/rails test` at
  once, and a migration on one branch cannot break another. Tests run in up to
  eight parallel worker processes (system test workers each with their own
  Chrome), and each worker gets its own copy of the test database with `_<n>` appended to the
  name. `PARALLEL_WORKERS=1` runs them serially, which helps when debugging one
  failure.
- **Secrets and local settings.** Run `bin/worktree-setup` after creating a
  worktree: it symlinks the gitignored `config/master.key`,
  `.claude/settings.local.json`, and any `.env` / `.env.*` files from the primary
  checkout, installs any
  gems the worktree's `Gemfile.lock` needs (a merged dependency bump may not
  be installed yet), and runs `db:prepare`. It is idempotent and a no-op in
  the primary checkout. Overlapping runs in one worktree take turns through a
  lock on `tmp/worktree-setup.lock`.
- **Ports.** `bin/dev` picks a stable port per worktree (the primary checkout
  prefers 3000) and falls forward if it is taken. Set `PORT` to pin one.

**Still shared** — coordinate before touching: the `main` branch and remote, the
primary checkout's `honeyledger_development`, and real aggregator credentials.

**Cleanup.** `git worktree remove` leaves databases behind. From the primary
checkout, `bin/worktree-clean` lists them and `--drop` removes the orphaned
**test** databases, parallel workers' `_<n>` copies included (rebuilt from `db/schema.rb` on demand). Orphaned development
databases are only ever reported with the `dropdb` command to run by hand.

**Caveat.** `DATABASE_URL` naming a database outranks `database.yml` and defeats
the isolation, whether it comes from the shell or a `.env*` file; `bin/worktree-setup`
checks both and warns instead of claiming it. A URL with no database path (what
CI uses) is fine.

## Architecture

### Domain Model (Double-Entry Bookkeeping)

Every `Transaction` has `src_account` and `dest_account` (both FK to `accounts`). Amounts are stored as integers in `amount_minor` (smallest currency unit). Minor-unit columns (`amount_minor`, `fx_amount_minor`, `balance_minor`) are `numeric(78, 0)` so 18-decimal currencies such as ETH fit exactly; Rails reads them as Ruby `Integer`. A new minor-unit column uses the same type and declares `attribute :name, MinorUnitsType.new`, because ActiveModel's integer types truncate string input to 16 characters. Account `balance_minor` is kept in sync via `after_save`/`after_destroy` callbacks using `update_counters` for atomic updates.

**`Account`** — `kind` enum: `asset`, `liability`, `equity`, `expense`, `revenue`. Accounts can be `real` (with currency and balance) or `virtual` (bookkeeping counterparts for opening balances).

**`Account`** links to aggregator accounts through `account_sources` (`has_many :account_sources`); each join row carries a polymorphic `sourceable` (`Simplefin::Account` or `Lunchflow::Account`). A ledger account may have several sources, but each aggregator account belongs to at most one ledger account (unique index on `sourceable_type, sourceable_id`). The `unlinked` scope finds accounts with no `account_sources`.

**`Transaction`** — Supports FX (`fx_amount_minor` + `fx_currency_id`), split transactions (`parent_transaction_id`, `split` flag), opening balances (`opening_balance` flag), and source tracking through `transaction_sources` (`has_many :transaction_sources`), whose polymorphic `sourceable` is a `Simplefin::Transaction`, `Lunchflow::Transaction`, or `Csv::Transaction`. `transaction_sources` is a polymorphic join table so that one ledger transaction can hold rows from several feeds at once (SimpleFIN, Lunch Flow, CSV) without a per-feed foreign key, provenance survives relinking an account to a different aggregator, and the attachment can carry its own metadata (`direction_overridden`). It is still one-to-many at the row level: each source record attaches to at most one ledger transaction (unique index on `sourceable_type, sourceable_id`), so a source is never shared or re-parented. Canonical fields (description, amount, date) are **first-writer-wins** — later sources attach without overwriting. `Transaction::Reconcile` attaches an incoming source to an existing ledger transaction when amount, currency, a small date window, and a normalized description match, and abstains when the match is ambiguous.

**`Currency`** — Reference data shared by every user, not owned by one. It is read-only in the web app and JSON API (`index` and `show` only); the operator manages currencies through `db/seeds.rb` or the Rails console, and there is no admin role. Stored minor-unit amounts are scaled by `decimal_places`, so treat it as fixed once a currency is in use.

### `Minorable` Concern (`app/models/concerns/minorable.rb`)

Two class macros for handling minor-unit currency math:
- `minorable :amount, with: :currency` — computes read-only `amount_minor` from a decimal column scaled by `currency.decimal_places`
- `unminorable :amount_minor, with: :currency` — adds a read/write `amount` virtual attribute that converts to/from `amount_minor` via `before_save`, with deferred currency resolution

Used by `Transaction`, `Simplefin::Account`, `Simplefin::Transaction`, `Lunchflow::Account`, `Lunchflow::Transaction`, `Blockchain::Account`, and `Blockchain::Transaction`.

### Aggregator Integration Pattern

SimpleFIN, Lunch Flow, and the `Blockchain::` wallet integration follow the same namespaced pattern: `Connection` → `Account` → `Transaction`, with a refresh job to sync from the API and a namespaced `ImportTransactionsJob` to create ledger transactions. Aggregator accounts link to ledger accounts through `account_sources`. The two bank aggregators' accounts also include `HoldsPositions`, which gives the account summary header their positions and the cash/investments split of the reported balance; refresh jobs write holdings inside its `update_holdings_snapshot`, which takes the row lock and refreshes that header when something it shows changed. They save the balance and holdings inside `hold_summary_broadcasts`, so the header is redrawn once, from both. Linking triggers `ImportTransactionsJob`, and refresh jobs automatically enqueue it for linked accounts after each successful account refresh. A unified `/integrations` page managed by `IntegrationsController` shows both connections and all aggregator accounts.

### SimpleFIN Integration

1. **`lib/simplefin_client.rb`** (`SimplefinClient`) — HTTParty wrapper. `claim(token)` exchanges a setup token for a persistent access URL; `accounts(start_date:)` fetches raw account and transaction data.

2. **`app/models/simplefin/`** — Three models:
   - `Simplefin::Connection` — Stores access URL (basic-auth credentials in URL) per user; `refresh` enqueues `Simplefin::RefreshJob`
   - `Simplefin::Account` — Raw account data; linked to a ledger `Account` through `account_sources`; `suggested_opening_balance` computes a starting balance from historical transactions
   - `Simplefin::Transaction` — Raw transaction records; `has_many :transaction_sources, as: :sourceable` and `has_many :ledger_transactions, through: :transaction_sources`
   - `Simplefin::Holding` — One brokerage position from the account's `holdings` array (`Simplefin::Account has_many :holdings`), with fractional `shares` and `market_value_minor` / `cost_basis_minor` scaled by the holding's currency (the account's only when blank, and the stored code is the one used; a holding with an explicit code the app doesn't know is skipped and keeps its existing row). Reader interface shared with other aggregators' holdings through the `AggregatorHolding` concern; display only, no ledger effect yet.

3. **`Simplefin::RefreshJob`** — Upserts `Simplefin::Account` and `Simplefin::Transaction` records from the API. Holdings refresh as a per-account snapshot inside a transaction under an account row lock: upsert by remote id, then delete the rows the response no longer lists. An empty `holdings` array clears them, a missing key leaves them alone, and the job must never feed this from a `balances-only` request, which returns an empty array even when positions exist.

### Lunch Flow Integration

1. **`lib/lunchflow_client.rb`** (`LunchflowClient`) — HTTParty wrapper with `x-api-key` header auth. `accounts` lists accounts; `balance(account_id)`, `transactions(account_id)`, and `holdings(account_id)` fetch per-account data. Raises `UnauthorizedError` on 401/403, `Error` on other failures. `holdings` parses the body with `JSON.parse(body, decimal_class: BigDecimal)` so Lunch Flow's JSON floats never pass through `Float`, and returns `{ holdings:, total_value:, currency: }`; a 501 ("not supported for this account type") returns the empty shape instead of raising, and a malformed body raises `Error`.

2. **`app/models/lunchflow/`** — Three models mirroring SimpleFIN:
   - `Lunchflow::Connection` — Stores API key per user; `refresh` enqueues `Lunchflow::RefreshJob`; `error` column stores API error messages
   - `Lunchflow::Account` — Raw account data with `institution_name`, `provider`, `status` (ACTIVE/ERROR/DISCONNECTED); linked to a ledger `Account` through `account_sources`
   - `Lunchflow::Transaction` — Raw transaction records with `merchant` field; linked to app `Transaction` through `transaction_sources`, like `Simplefin::Transaction`
   - `Lunchflow::Holding` — Positions from the holdings endpoint (security identifiers, `shares`, `price`, `market_value_minor`, `cost_basis_minor`, untyped `raw`), with the shared `AggregatorHolding` reader concern. Amounts scale with the holding currency's decimal places; only a holding with no currency code falls back to the account's, and the stored code is the one used. The account's `holdings_total_value` stores the reported `totalValue`, or null when that is in another currency than the account.

3. **`Lunchflow::RefreshJob`** — Fetches accounts, balances, transactions, and holdings per-account. Rescues `LunchflowClient::Error` and stores message on connection. Holdings are fetched for every account (the spec's provider list is incomplete) and, having no stable id, replace the account's whole snapshot in one DB transaction under an account row lock; a holding whose currency can't be resolved keeps the previous snapshot, an empty array or a 501 clears it, and any other holdings error is logged and keeps the previous snapshot without touching the connection's error or the rest of the account's refresh.

### Blockchain (self-custody wallets)

Tracks crypto wallets from public chain data only: an address or an extended public key, never a private key or credential. Provider choices and the evaluation behind them are on issue 355.

1. **`lib/esplora_client.rb`** (`EsploraClient`) — keyless HTTParty wrapper for an Esplora API. The URL is an operator setting, `ESPLORA_URL` (`config.x.esplora_url`, default mempool.space), never a per-wallet field: a user-supplied URL would let any account make the server request internal addresses. Normalizes transactions to satoshi amounts, paces requests, retries HTTP 429 with backoff (a fresh xpub scan makes dozens of lookups), and turns every transport or parse failure into `EsploraClient::Error` so the refresh job records it on the wallet.
2. **`lib/bitcoin_extended_key.rb`** and **`lib/bitcoin_address.rb`** — public-only BIP32 derivation (xpub → P2PKH, ypub → P2SH-P2WPKH, zpub → P2WPKH) and address encoding/validation on the standard library's OpenSSL, tested against the published BIP32/49/84/173/350 vectors. An extended private key is recognised only to refuse it.
3. **`lib/evm_explorer_client.rb`** (`EvmExplorerClient`) — one client for any Etherscan-compatible EVM explorer; the provider is configuration, not code. `EVM_EXPLORER` picks a preset (`blockscout`, the default, or `etherscan`; presets differ only in base URL, chain parameter name, and chain-tip route), `EVM_EXPLORER_URL` overrides its base URL, and `EVM_EXPLORER_API_KEY` (or `credentials.evm_explorer.api_key`) is required; without it Ethereum wallets are not offered. Blockscout PRO is the default because its free key covers Ethereum mainnet (and Arbitrum and OP, returning the OP-stack L1 fee), while Etherscan's free, Lite, and Standard plans are licensed for personal use only and its free tier leaves out OP and Base. Since October 2026 Blockscout's free tier no longer includes Base or Polygon, so those chains need a paid plan or another provider (issue 365). Pages `txlist` / `txlistinternal` by block range, normalizes both providers' field names to wei, and never lets the API key into an error or log line.
4. **`lib/ethereum_address.rb`** and **`lib/keccak256.rb`** — `0x` address validation with the EIP-55 mixed-case checksum (the only typo guard; a mistyped address is still a valid empty one), stored lowercase. Keccak-256 is plain Ruby because OpenSSL only has it from 3.2 and CI's Ruby links an older one. A 64-hex private key is recognised only to refuse it.
5. **`app/models/blockchain/`** — `Connection` (many per user, unlike the bank aggregators; `chain` is `bitcoin` or `ethereum`), `Address` (derived-address cache, Bitcoin only), `Account` (one per asset; the chain's native coin for now), and `Transaction` (wallet-relative rows).
6. **Scanners** (`Blockchain::Scan::Row` / `Result`, dispatched by chain in `Blockchain::RefreshJob::SCANNERS`):
   - **`Blockchain::Bitcoin::Scanner`** — gap-limit scan (20) of the receive and change branches, then nets each on-chain transaction against the wallet's whole address set so change cancels out. When the wallet funded a transaction it emits a transfer row (`remote_id` = txid, fee excluded) and a separate fee row (`<txid>:fee`), never a split, because the matching services skip split rows.
   - **`Blockchain::Ethereum::Scanner`** — merges normal and internal transactions by hash (contract-initiated ETH appears only in the internal list) and nets them into one transfer row, plus a fee row (`gasUsed × gasPrice`, the effective price) whenever the wallet sent the transaction, including reverted ones, which move no value but still pay gas. Token transfers and approvals therefore yield a fee row alone. Rows confirm at 64 blocks (finality). Beacon withdrawals and block rewards appear in no transaction list and are not imported, so each refresh compares the explorer's reported balance with what the confirmed history adds up to and shows a "Balance mismatch:" warning on the wallet when they differ.
7. **`Blockchain::ImportTransactionsJob`** — the shared import pipeline, except that only confirmed rows import, unmatched transfers use one shared counterpart per direction ("Bitcoin sent" / "Bitcoin received", "Ethereum sent" / …) rather than an account per address, fee rows always go to "Network fees" and skip rules and AutoMerge (`ImportRule::RetroactiveApply` skips them too). Counterparts and rule accounts must be in the wallet's currency, and a wallet account links only to a ledger account in its currency, because `Transaction` adopts its destination's currency and a fiat account would read satoshis as cents. The description keeps the full counterparty address so an import rule can route a known address.

### ImportTransactionsJob

Each aggregator namespace has its own `ImportTransactionsJob` (`Simplefin::ImportTransactionsJob`, `Lunchflow::ImportTransactionsJob`) that converts aggregator transactions to app `Transaction` records with double-entry bookkeeping. Negative amount = expense (auto-creates expense account). A positive amount goes back to an existing expense account named like the description, in the same currency, as a refund, and otherwise finds or creates a revenue account; `Account.counterpart_for_import` makes that choice for the SimpleFIN, Lunch Flow, and CSV jobs when no import rule routes the row to an expense or revenue account. Lunch Flow imports prefer `merchant` over `description`. Each job requires a specific account ID. RefreshJobs automatically enqueue import jobs for linked accounts after a successful per-account refresh.

`Csv::ImportTransactionsJob` does the same for parsed `Csv::Transaction` rows. A CSV row carries an optional `remote_id` copied from the mapping's `id_column` (the export's stable per-transaction id); the job checks that identity against prior imports into the same ledger account first, then `Transaction::Reconcile`, then the description-based fallback for rows already merged into a transfer (issue 253). Editing an old import's mapping and re-parsing backfills `remote_id` on its existing rows without disturbing their ledger links.

Direction is not derived from the sign alone. `Transaction::InferLedgerSide` (`app/services/transaction/infer_ledger_side.rb`) applies one override on top of it: a feed that signs *both* legs of an internal transfer negative has its inbound leg (`TRANSFER…FROM` wording plus a negative amount) flipped to `:dest` (issue 222). Only the direction is overridden — the aggregator row stays a verbatim mirror and the ledger amount is stored as `.abs` either way. The override is gated on `negative?` so it is inert for correctly-signed feeds and self-heals if the provider fixes their signing. When it fires, `transaction_sources.direction_overridden` records it on the source attachment; that flag is written on create only and is never re-derived on resync.

### Production Database Setup

Production uses four separate PostgreSQL databases (Rails multi-DB):
- `honeyledger_production` — main app data
- `honeyledger_production_cache` — Solid Cache
- `honeyledger_production_queue` — Solid Queue
- `honeyledger_production_cable` — Solid Cable

Development uses a single database.

### Frontend

Turbo Frames for partial page updates, Turbo Streams for inline updates (e.g., `TransactionsController` index). Stimulus controllers in `app/javascript/controllers/`. Minimal custom JavaScript.

The transactions index is paginated by keyset (`Transaction::Page`, ordered by `transacted_at, created_at, id` descending) and loads later pages through a lazy frame as the reader scrolls, so the browser holds only the rows scrolled past so far. A Turbo Stream that adds a row must place it with `transactions/_insert` (before the row that sorts just below it, or before the `transactions_end` marker that exists only once the last page is loaded), never `append`/`prepend` to `:transactions`. When that anchor isn't loaded yet, Turbo drops the stream and the row arrives with its page, so it never appears twice. A row whose date changes is re-inserted the same way, so the rows on screen stay sorted: the next-page frame (`transactions--pager`) starts from the last row on screen when it loads, and skips any row already there.

### Authentication and Authorization

Authentication is the Rails 8 generator pattern, not Devise: `app/controllers/concerns/authentication.rb` is included in `ApplicationController` and runs `require_authentication` on every action by default, resuming a `Session` row from the signed `session_id` cookie into `Current.session` / `Current.user`. `User` uses `has_secure_password` (bcrypt digests in `password_digest`), `normalizes :email`, and a six-character minimum password. `SessionsController`, `RegistrationsController` (public sign-up), and `PasswordsController` (reset by email; production delivers over SMTP once `SMTP_ADDRESS` is set and then refuses to boot without `APP_HOST`, see `config/mail_delivery.rb`) are the authentication workflow itself and therefore skip the session requirement.

The only other public controller is `HomeController`, which opts out with `allow_unauthenticated_access` because the landing page carries no user data. Everything else, including `CurrenciesController`, is authenticated implicitly, and user-owned queries are scoped to `current_user` to prevent cross-user data access. In views and controllers use `authenticated?` and `current_user`.

Tests: integration tests call `sign_in_as(user)` / `sign_out` from `test/test_helpers/session_test_helper.rb` (sets the cookie directly); system tests call the `sign_in_as(user)` defined in `ApplicationSystemTestCase`, which creates the session row and hands the browser its signed cookie (`SessionTestHelper.signed_session_cookie`), then visits the home page, which redirects to the dashboard. Only tests of the login flow itself use `sign_in_through_form(user)`. Every user fixture carries the `"password123"` digest.

### Passkeys

Passkeys are usernameless WebAuthn credentials (`webauthn` gem) stored in `Passkey` (`external_id`, `public_key`, `sign_count`, `nickname`) and enrolled, renamed, and removed from the Settings page; each user carries an opaque `webauthn_id` handle. `PasskeysController` runs the registration ceremony and `Sessions::PasskeysController` the login ceremony; both are JSON endpoints driven by `app/javascript/controllers/passkey_controller.js`, which uses the browser's own `parseCreationOptionsFromJSON` / `toJSON` helpers. Challenges live in `webauthn_challenges` (`WebauthnChallenge.issue` / `.consume`), never in the cookie session, so consuming one is an atomic row delete and a registration challenge is bound to the user it was issued to; the login ceremony locks the `Passkey` row while it verifies and advances `sign_count`. An unnamed passkey is named by `Passkey::DefaultNickname` from the authenticator AAGUID (known providers) or the browser and platform in the user agent. Enrolment is gated by `RecentAuthentication`: the session must be under ten minutes old or the password re-confirmed through `ReauthenticationsController`. The relying party (`WebauthnRelyingParty` concern) derives its origin from the request in development and test; production pins it with `WEBAUTHN_ALLOWED_ORIGINS` (and optionally `WEBAUTHN_RP_ID`) and hides passkeys until that is set. Tests drive the ceremonies with `WebAuthn::FakeClient` through `test/test_helpers/passkey_test_helper.rb`.

## Testing

- Framework: Minitest (not RSpec). Use `test "description" do ... end` syntax.
- Fixtures for test data; `minitest-mock` for mocking external dependencies.
- Coverage tracked with SimpleCov, uploaded to Codecov. Tests run in parallel workers, and SimpleCov merges their coverage into one report.
- Every item in a PR's test plan must have corresponding test coverage (unit, integration, or system test).
- **Layering:** controller tests (`test/controllers/*`) assert request flow only — `assert_response`, `assert_redirected_to`, controller-level branching. Anything about rendered content (text, row visibility, status tags, conditional rendering) belongs in `test/system/*` with Capybara matchers (`assert_text`, `assert_no_text`, scoped with `within(...)` for row-level checks). Don't `assert_match` against `response.body` in controller tests.
- **Coverage:** only the non-system `test` CI job uploads to Codecov; `system-test` does not. A Ruby line exercised only by a system test reads as uncovered and fails `codecov/patch`, so back every new or changed `.rb` branch with a model/controller/integration test as well.

## Code Conventions

- **Spell out variable names.** `simplefin_transaction`, not `sft`; `ledger_account`, not `la`. This applies to block parameters too (`do |transaction|`, not `do |t|`). A local named `transaction` is fine in services and jobs, but avoid it inside models and anything else that includes `ActiveRecord::Transactions`, where it would shadow a bare `transaction do … end` call — always call it with an explicit receiver (`Transaction.transaction do`) or pick another name there.
- **String/text columns** default to `default: "", null: false`. A column is nullable only when the upstream API spec genuinely permits the field to be null or omitted (for example Lunch Flow transaction `description`/`merchant`). When a required column is `null: false`, refresh/upsert writers must coalesce a missing upstream value with `.to_s` rather than assigning `nil` — the column default only applies when the attribute is unset. Existing mirror columns don't all follow this yet; the consistency pass is tracked in issue 161.
- **`db/schema.rb` column order** is migration order, matching the development database. Rails 8.1.4 stopped sorting columns alphabetically in the dump, so commit the file `db:migrate` writes as-is: a new column lands at the end of its table. Don't alphabetize it by hand, or every later dump will reshuffle the file.
- **Visual design.** UI follows [DESIGN.md](DESIGN.md): colour and type tokens, tables, editable cells, buttons, badges, and the phone and dark-theme rules. Read it before changing a view or stylesheet, and update it in the same PR when a change sets a new pattern.
- **View links and buttons.** Follow "Links and action clusters" in [DESIGN.md](DESIGN.md): a literal ` | ` between inline text links in a line of copy; a flex container with a small gap and no delimiter for a page header's actions and for buttons (`.table-actions` in a table cell). No middots, bullets, or slashes as separators.
- **Tables.** Match the transactions table's header treatment (`transactions.css` `.row.header`): title-case text, no `text-transform: uppercase`. A red (`var(--color-negative)`) Delete action is welcome.

## Privacy

Never put real user data into anything that lands in the repo or on GitHub: committed code, fixtures, test strings, commit messages, PR and issue bodies, review comments, or plan files. That covers financial-institution names, verbatim transaction descriptions (they carry merchant names, addresses, phone numbers, and partial account or card numbers), account-number fragments, and any other PII. Synthesize neutral placeholders instead (`"Test Bank"`, `"Sample Vendor"`, `"Long aggregator description that exceeds thirty-two characters"`) and describe the *shape* of a pattern rather than copying a literal example.

Naming a vendor as the *subject of an integration* — "support a provider's account-activity CSV export" — is fine; that's a product capability. Naming an institution or merchant *in the context of this user's own accounts or ledger data* is not. GitHub preserves edit history, so check before posting, not after.

## Git & PR Workflow

- **Review iterations:** address feedback with a fresh commit and a plain `git push`. Reserve `--amend` + `--force-with-lease` for rebasing onto an updated parent branch or explicit history cleanup — force-pushes refire CI and invalidate prior review state.
- **Commit subjects** describe the change and never carry `(#NN)` issue references (every force-push would re-fire a cross-reference event on the issue). Put a closing keyword once in the PR body — GitHub recognizes `close`/`closes`/`closed`, `fix`/`fixes`/`fixed`, and `resolve`/`resolves`/`resolved`, case-insensitively; each issue needs its own keyword (`Closes #10, fixes #12`), and the keyword only links when the PR targets `main`, so a stacked PR's keyword activates once it is retargeted. PR titles may reference issues.
- **T3 Code** agents should prefer native PR tools when they support the repository's workflow. For merges, we explicitly request the GitHub CLI because T3's native merge tool cannot set the squash commit body. Use `gh pr merge --squash --delete-branch --body-file <file>` with the summary described below. Omit `--body-file` only for the single-commit Dependabot exception below.
- **Merging:** `gh pr merge --squash --delete-branch`, with the default subject so GitHub appends `(#PR)` itself. Passing `--subject` skips that suffix. Replace the generated commit list in the squash body with a summary of what landed (`--body-file`, or paste over it in the web UI); the round-by-round history stays in the PR. The body is an ordinary commit message: hard-wrap at 72 columns, open with a short paragraph on why, then bullets for what changed (1ff295a is the model). `git log` in a terminal is the audience, so a single long line is wrong even though GitHub renders it fine. Exception: a Dependabot PR whose only commit is Dependabot's own keeps the default body — omit `--body-file`, since that lone commit message already is the PR description (release notes, changelog, `updated-dependencies` metadata). Write a body only once a Dependabot PR carries extra commits. If the title needs cleaning, `gh pr edit --title` first, then merge with the default. `--delete-branch` deletes the remote branch; local cleanup depends on both where gh runs and where the PR branch is checked out. Only when both are the primary checkout does gh switch it to `main` and pull. Run from the linked worktree that holds the PR branch, gh skips local cleanup, so remove that worktree and branch from the primary checkout afterwards; run from anywhere else, including the primary checkout, gh removes that worktree without asking. gh never reports a pull, so always finish with `git switch main && git pull --ff-only` in the primary checkout; it is a no-op when gh already pulled.
- **Stacked PRs:** before merging a parent with `--delete-branch`, run `gh pr edit <child> --base main` for every child further up the stack. GitHub auto-closes children whose base branch disappears, and a closed PR can neither be retargeted nor reopened.
- **Labels:** PRs and issues authored by an agent get a category label. `enhancement` is strictly for user-visible features — ask "would a user notice this?"; if not, use `chore` (housekeeping, tooling, CI, renames) or `refactor` (internal restructuring with no behaviour change). `decision` marks a design or process question to settle before it becomes a work item, filed and settled through the `decide` skill (canonical copy `.agents/skills/decide/SKILL.md`, linked from `.claude/skills/` and `.github/skills/`); `bug`, `documentation`, `security`, and `question` keep their usual meaning. Apply labels once — either `--label` on create *or* `gh pr edit --add-label` afterwards, never both, since duplicate `labeled` timeline events cannot be removed. Never hand-apply `ruby`, `dependencies`, or `github_actions`; those belong to Dependabot and similar automation.
- **Priority and size** live on the "Honeyledger" GitHub Projects v2 board, not in repo labels: single-select fields **Priority** (P0 highest → P2) and **Size** (XS–XL), and a number field **Estimate** that `bin/triage` derives from Size so board columns can total it (never set it by hand). An XL epic is split into GitHub sub-issues once the maintainer approves the split (`gh issue create --parent N`, ordering via `gh issue edit --add-blocked-by`); the children carry the points, so `bin/triage` clears the parent's Estimate. Every issue an agent files gets both, set right after `gh issue create` without being asked; pull requests are not triaged, since the issue they close carries the values. The rubric and procedure are the `triage-issues` skill (canonical copy `.agents/skills/triage-issues/SKILL.md`, linked from `.claude/skills/` and `.github/skills/`); `bin/triage list` shows open issues missing Priority or Size, or whose Estimate is missing or does not match the Size, and `bin/triage set N --priority P1 --size M` sets them. The script looks up project, field, and option IDs by name on each run, never overwrites a Priority or Size the maintainer set without `--force` (a stale Estimate is corrected without it), and needs the `project` token scope.
- **Outbound writes** (issues, PR bodies, comments) are executed directly once asked for; present a draft first only when the request says so ("draft", "show me first", "review").

## GitHub Interaction

- **Bot reviewers** (Copilot, Codex, codecov) get replies, but as a one-way log: reply in the review thread with the decision and rationale, then stop. No "let me know if you disagree" — that phrasing is for humans.
- **Attribute judgment calls.** Comments post under the maintainer's account. Verifiable facts ("fixed in bdcffff, covered by …") can go in that voice; declining a finding or picking between defensible options cannot. Open such replies with an attribution line naming the agent as the author, present the trade-off as cost-versus-cost rather than a verdict, and offer to implement the alternative.
- **Commit SHAs** go bare in comments (`Fixed in bdcffff`) so GitHub auto-links them; backticks suppress the link. Keep backticks for code identifiers.
- **Bare `#N`** anywhere in issue/PR text creates a permanent backlink on item N. Only write it for an intentional reference — never as a list label (`(first)`, not `(#1)`).
- **`gh api --paginate`** on every list endpoint (`pulls/N/comments`, `pulls/N/reviews`, `issues/N/comments`). The default 30-item page silently truncates, and a truncated list looks complete.
- **Requesting AI reviews.** The two automated reviewers are Copilot and Codex, and "request an AI review" — whether a maintainer asks for one or a change warrants another look — means requesting both. Marking a draft ready for review triggers both on its own, so the first round needs no request. Neither re-reviews on push, and a re-request is not owed after every commit. Prefer `bin/sweep-pr request N`, which applies the rules below and skips a bot that has already reviewed the head. By hand — Copilot: `gh api -X POST repos/{owner}/{repo}/pulls/N/requested_reviewers -f 'reviewers[]=copilot-pull-request-reviewer[bot]'`; the requested-reviewers list empties as soon as Copilot accepts, so an empty list is not a failed request, and Copilot's durable trace is a check run named `copilot-pull-request-reviewer` on the reviewed commit. Codex: comment `@codex review` on the PR; its 👀 reaction is transient and only means "running" — the durable proof is a Completed row for the reviewed commit in its summary comment (`<!-- codex-pull-request-review-summary -->`, edited in place), which is clean unless Codex also left a review or comments for that commit (a clean review leaves only a 👍 reaction on the PR), and no output within about fifteen minutes means the request was dropped. A request made while that bot's previous review is still running is ignored (confirmed for Codex; assume the same for Copilot), so wait for the in-progress review to post before asking again.
- **Copilot's login** differs by endpoint: `Copilot` on `pulls/N/comments`, `copilot-pull-request-reviewer[bot]` on `pulls/N/reviews`. Filter on both or match case-insensitively on `copilot`.
- **Copilot's suppressed comments.** Its low-confidence findings appear only inside the review body (`### Suppressed comments (N)` under "Review details"), never as line comments, so there is no thread to reply in. `bin/sweep-pr findings N` collects them alongside the inline ones; the ledger comment is where their adjudication is recorded.

## Review sweep

Bot reviews are nondeterministic, so a PR is reviewed in bounded rounds, not until both bots fall silent. The step-by-step procedure is the `sweep-pr` skill: the canonical copy is `.agents/skills/sweep-pr/SKILL.md`, and `.claude/skills/sweep-pr/SKILL.md` (Claude Code, invoked as `/sweep-pr N`) and `.github/skills/sweep-pr/SKILL.md` (Copilot) are links to it — edit only the canonical file. Claude Code reads the link at session start; `/reload-skills` may not notice edits made through it, so start a fresh session after changing the skill. `bin/sweep-pr` is the script behind it and works for any agent.

1. Implement while the PR is a draft. Run the CI checks locally until they pass (skip them when the PR changes only Markdown files), then mark the PR ready; that alone triggers both Copilot and Codex, which is round one.
2. Request both bots together, at most once per round (`bin/sweep-pr request N` is idempotent and refuses a third round). Collect every finding for the reviewed head, including Copilot's suppressed comments.
3. Adjudicate each finding as accepted, rejected with rationale, duplicate, or deferred in the PR's single ledger comment (starts with `<!-- sweep-ledger -->`, written only by `bin/sweep-pr ledger N --write`); reply in-thread to inline findings per the rules above; fix everything accepted in one batch and re-run the checks. No other summary comments.
4. Verify the fix delta with one local review of `git diff <reviewed-head>..HEAD`; with no commits since the reviewed head there is nothing to verify. No bot is re-requested for a delta.
5. Stop when every finding is in a terminal state, CI is green on the head, and the delta is reviewed. Two full rounds is the limit; findings that surface later get human adjudication in the ledger, not another round. A bot's "clean" is evidence, not certification; Copilot is the primary defect finder for Rails changes and Codex is independent coverage, and they need not agree. For stacked PRs, sweep the parent to a met stop state before starting the child's sweep; once every PR in the stack is met, the stack can be merged as one unit from GitHub's stack view, or the parent merged on its own first — in that case the retargeting rule under "Stacked PRs" above applies.

## Failing scan_ruby

`scan_ruby` downloads the current advisory database on every run, so a newly published advisory turns every open PR red at once. When it fails on a PR under review (during a sweep, while watching checks, or in the local gates), start the fix right away in a separate PR and keep reviewing. This is a standing request; don't ask first.

1. **Find whose failure it is.** Read the job log for the failing step. Reproduce locally with `bin/bundler-audit check --update` (without `--update` a stale local database can pass) or `bin/brakeman --no-pager`. If the PR introduced it, by adding or changing the flagged gem's version or by touching the code Brakeman warns about, fix it in that PR and stop here. Otherwise run `git fetch origin main`, since a fix merged on GitHub does not update the local `origin/main`, and check that: if it has the same problem, continue. If it is already fixed, go to step 4. A failure in setup or the network is neither: rerun the job.
2. **Look for a fix already under way.** Check `gh pr list --label security` and, in T3 Code, the project's threads (`t3_thread_list`) for one covering the same advisories or warning. If there is one, note it and go to step 4. If this session is itself the fix, don't start another.
3. **Hand it off.** The brief names the advisories or warning, the failing run, and the PR it was seen on, and asks for: the smallest fix (`bundle update --conservative <gems>`, no unrelated lockfile changes), all the CI checks, a PR against `main` labelled `security`, and a review sweep of it. It must not merge the PR or ignore an advisory; when no patched version exists, it reports that instead.
   - **T3 Code:** a new top-level thread, so the fix has its own review and outlives this one. Call `t3_thread_launch` with title `Fix scan_ruby: <gems or warning>`, `workspaceStrategy` `{ type: "worktree", baseRef: "origin/main", startFromOrigin: true }`, and `notifyOnCompletion: true`. Don't use `delegate_task`: its worktree starts from the reviewed PR's commit.
   - **Elsewhere:** a background subagent in its own worktree, on a new branch from `origin/main`. An agent that can't start one reports the failure and the brief to the user.
4. **Unblock the reviewed PR.** Never copy the fix into it. Once the fix is on `main`, run `git fetch origin main` again, merge `origin/main` into the PR branch, and push; rerunning the old job tests the old merge commit and fails again. Until then the PR stays blocked on CI: finish the rest of the review and report which PR it waits for.

## Known Design Decisions

Entries here normally come from a settled `decision` issue and cite it as "issue N"; the `decide` skill adds them when an outcome is durable.

- Sources are many-to-many by design (`account_sources`, `transaction_sources`) with **first-writer-wins** for canonical fields. A per-account "primary source" and "most recent wins" were both considered and rejected; don't propose them without flagging that decision. A future "promote source" action is the intended escape hatch for a wrong first writer and is out of scope until asked for.
- "Duplicate transactions" means one of three distinct scenarios — pick the right one before proposing a fix: (1) an aggregator reissuing IDs for the same institution on reconnect, handled by `Transaction::Reconcile`'s exact matching; (2) switching a ledger account between aggregators (issue 115), unsolved and needing fuzzier matching because the feeds' descriptions and dates are not one-to-one; (3) stale aggregator-account rows cluttering the integrations page, handled by `last_seen_at` visibility thresholds.
- Empty revenue/expense accounts left behind after `Transaction::AutoMerge` reroutes an imported transaction are intentional merge references, not cleanup candidates. Don't file issues or propose removal; the account listing design is still settling.
- The Import Rules workbench deliberately has no enable/disable toggle and no rule-health stats (match counts, last matched). That was a schema-free visual rework. Adding them needs migrations plus tracking wired into the three `ImportTransactionsJob`s and `ImportRule::RetroactiveApply`.
- Issue 180: the `AI generated` label is retired and deleted. Most work here is agent-authored, so marking it was noise, and an unlabelled item never proved human authorship. Don't reintroduce it or another authorship label. Attribution lines for an agent's judgment calls ("Attribute judgment calls" above) stay, since they are about voice, not provenance.
- Issue 177: `Transaction::AutoMerge#absorb_into_existing_transfer` clones an existing transfer and orphans its source. Open and low priority. Any fix must not tell synthetic results from real ones via `transaction_sources.exists?` — `find_transfer_candidate` can match a manually created sourceless transfer, which `Transaction::Unmerge` would then destroy. Use an explicit synthetic-result marker set by `Transaction::Merge`.
- Issue 410: brokerage holdings are display-only. They are mirrored from the aggregators and shown on the account page, but never posted to the ledger, so a brokerage's ledger account tracks cash. Cash is the reported balance minus the holdings total, whatever the feed lists as holdings (a core money-market fund included); don't use SimpleFIN `available-balance`. Sweeps, dividend reinvestment, and cash/margin journals are routed with import rules, with no import-time recognition. A mark-to-market investment account was deferred, not ruled out (it needs a synthetic-transaction marker); propose it as a new issue that cites issue 410.

## CI Checks (must pass before merging)

1. `bin/rubocop` — style
2. `bin/rails test` + `bin/rails test:system` — tests
3. `bin/brakeman --no-pager` — security
4. `bin/bundler-audit` + `bin/importmap audit` — dependency vulnerabilities
