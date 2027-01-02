# DESIGN.md

The visual and interaction design system for Honeyledger, written for coding agents (and people) building or changing UI. `AGENTS.md` covers how to work in this repository; this file covers how the interface should look and behave. Read it before touching a view, a stylesheet, or a Stimulus controller that changes what users see.

It describes what the app does today. When a change establishes a new pattern, update this file in the same pull request.

## Principles

- **A ledger first.** Honeyledger is a personal finance tool used to read and correct lists of transactions and accounts. Favour dense, scannable tables over cards and decoration. Numbers line up; rows keep a steady height.
- **Plain data until you reach for it.** Values read as text at rest. Affordances (outlines, carets, ghost placeholders) appear on hover or focus, not all the time.
- **Confirm or discard.** Editing happens in an explicit edit mode with Save and Cancel. Toggling Cleared is the one change that saves on click.
- **One boldness.** The honey palette carries the identity. Keep everything else quiet: no gradients except the header, no drop shadows on content, no decorative icons (see Icons for the functional ones).
- **Calm phones.** Phone layouts show fewer, larger things and stay read-only until the user asks to edit.

## Tokens

All colours are CSS custom properties on `:root` in `app/assets/stylesheets/application.css`. Theme-dependent tokens use `light-dark()`, and the theme follows the OS unless the user picks one with the header toggle, which sets `data-theme="light"` or `data-theme="dark"` on `<html>`. Never hard-code a colour that has a token, and never use `@media (prefers-color-scheme)`; `light-dark()` already handles both themes and the user override.

### Colour

| Token | Light | Dark | Use |
|---|---|---|---|
| `--honey` | `#F59E0B` | same | Hover borders, the brand accent |
| `--honey-dark` | `#D97706` | same | Links, primary buttons, active markers |
| `--honey-deeper` | `#92400E` | same | Header gradient end, source badge text |
| `--honey-light` | `#FDE68A` | `#2D1C08` | Row hover, active sidebar link |
| `--honey-pale` | `#FEF9EE` | `#1E1408` | Table headers, sidebar, empty states |
| `--cream` | `#FFFDF7` | `#120D05` | Page and field backgrounds |
| `--bark` | `#1C1917` | `#FEF3C7` | Primary text |
| `--bark-medium` | `#44403C` | `#FDE68A` | Cell text, secondary text |
| `--bark-light` | `#78716C` | `#A16207` | Muted text, placeholders, arrows |
| `--divider` | `#F5E6C8` | `#3A2810` | Borders and rules |
| `--accent-text` | `#92400E` | `#FCD34D` | Form labels, phone card labels, status markers, button focus rings |
| `--color-positive` | `#15803D` | `#4ade80` | Money in, positive balances |
| `--color-negative` | `#DC2626` | `#f87171` | Money out, negative balances, Delete |

Feedback colours (`--color-success`, `--bg-success`, `--text-success`, and the `-error` set with `--border-error`) are for feedback only: flash messages, error panels, inline error text (`.text-error`), the CSV drop zone's status message, and the danger button's `--color-error` fill.

Never use named CSS colours (`orange`, `red`) in a view: they ignore the theme and fail contrast on the light `--cream` background. Use a token, through a class where one exists.

The transactions table adds three local tokens on `.transactions`:

- `--field-border`: field outlines. Full honey on the light theme; honey mixed 35% into the background on the dark theme, so a row of fields doesn't glare. Use it for any outlined field or hover outline in the table.
- `--cell-edit-height`: `calc(1.4em + 8px)`, the shared height of editable cells and edit-form fields, so rows keep their height in edit mode.
- `--cell-edit-caret`: the honey ▾ used on list-backed fields.

### Type

- One family: the system UI stack on `body` (`-apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, …`). Don't add web fonts.
- Base size 14px, line height 1.5.
- Scale in use: `1.25rem` header title; `1rem` phone row titles and amounts; `0.875rem` table cells, table headers, and body copy; `0.8rem` actions, buttons, the transaction type indicator, secondary details; `0.75rem` form labels; `0.7rem` badges.
- Weights: 400 body, 600 headers, labels, and buttons, 700 the header title.
- Numbers: `font-variant-numeric: tabular-nums` and right alignment in numeric columns (`.numeric`).
- Case: sentence case for copy and buttons, title case for table headers, never `text-transform: uppercase` in tables. The sidebar's small group labels are the one existing uppercase treatment; don't extend it.

### Shape and spacing

- Radius: 4px for fields, buttons, and hover outlines; 8px for containers (tables, flashes, empty states, error panels); 3px for badges.
- Cell padding 7px 10px. Page padding 20px 24px on desktop, 12px on phones.
- Borders are 1px `--divider`. Emphasis uses `--honey` borders, not thicker lines.

### Motion

Transitions only answer the user (hover, open, close) and stay short: 0.1–0.2s on colour, border, or transform. Wrap any non-trivial transition in a `prefers-reduced-motion: reduce` override. No entrance animations.

## Layout

- **Shell:** a sticky 60px header with the honey gradient, a resizable sidebar (`--sidebar-width`, default 200px), and `main`. `main` has `min-width: 0`, so wide content scrolls inside its own container or truncates instead of widening the page. The sidebar lists asset, liability, and equity accounts only (`Account::SIDEBAR_KINDS`); expense and revenue accounts are categories that imports create per merchant, so they live on the Accounts page instead. Its last line is the running commit's short SHA (`.sidebar-version`), muted and linked to GitHub, shown only when logged in and the build supplied one.
- **Breakpoints:**
  - `< 768px`: the sidebar becomes an off-canvas drawer behind the hamburger button; account and settings tables collapse to cards.
  - `< 1024px`: the transactions table switches to phone rows (below).
  - `1024–1279px`: the transactions table hides Description, Currency, Category, and Cleared.
  - `≥ 1280px`: the full transactions table.
- Every page must work at 390px wide with no horizontal page scroll; only a wide table may scroll inside its own box.
- When whether a column fits depends on its figures rather than the screen (long crypto balances, six-figure amounts), don't pick a breakpoint: mark the optional columns and let the `fit-columns` Stimulus controller hide them only when the table would overflow. The dashboard's net worth table is the example.

## Components

### Tables

The main data tables (transactions, accounts, passkeys) are CSS grids of `.row` elements: one grid template per table, cells as `div`s, header row first, collapsing to cards or phone rows below their breakpoint. The rules below describe those. The dashboard and integrations tables are native `<table>` markup that takes the same treatment from the shared `.data-table` class (below). Import Rules (the list and its previews) and the CSV import screens are native tables without it yet (issue 382). Native tables don't need converting to the grid pattern, though a new data table that collapses on phones should use it.

- Header row (`.row.header`): `--honey-pale` background; text the same as a cell (`--bark-medium` at `0.875rem`, which the cell rule sets) but weight 600 with `0.02em` letter spacing; title case. Header cells keep the cells' dividers. Sticky on the transactions table. Header text is not `--accent-text` and not `0.75rem`; those are for form labels.
- Native tables (`tables.css`): wrap the table in `.data-table-wrap` (the 8px-radius `--divider` box, which scrolls the table sideways rather than widening the page; add `.data-table-wrap--fit` for a few short columns that should size to their content), give the `<table>` `.data-table`, and put the header row in `<thead>`. That applies the header, cell, divider, and desktop-hover rules here, with the dividers dropped along the wrapper's own border; `.numeric` and `.nowrap` work on its cells. Page stylesheets add only column widths and phone behaviour, never their own copy of these rules.
- Cells: 1px right and bottom `--divider` borders, `--bark-medium` text at `0.875rem`.
- Row hover (desktop only): `--honey-light` background.
- Long text (description, account names): one line with an ellipsis, the full text in `title`.
- Amounts in a table without a Currency column carry the currency code beside them (`--bark-light`, `0.8rem`, same line), since a symbol alone is ambiguous (USD and USDC are both `$`). The dashboard's recent transactions are the example.
- Actions cell (transactions): icons only, with no visible header (the word "Actions" stays for screen readers). The column (`--actions-column`) is one icon button wide plus padding, and widens to two buttons only while a row is being edited (`.transactions:has(.transaction.editing)`); both widths derive from the button size, so the icons fill the cell exactly. Opening an edit shifts the other columns slightly; that is the accepted cost of not reserving the room. A shown row has its kebab menu (see Action menus); the new-transaction and edit form rows have their icon form actions (see Buttons).
- Long lists (transactions): infinite scroll, never page links. The server sends one page (`Transaction::Page::SIZE` rows); a lazy Turbo Frame at its foot (`.transactions-page`) fetches the next page when it scrolls into view, showing a centred "Load more transactions" link in `--bark-light` at `0.85rem` until it does (the link is also the no-JavaScript fallback). Rows carry `content-visibility: auto`, so the browser skips off-screen rows however far the reader scrolls.

### Links and action clusters

- Two or more inline text links in a line of copy are separated by a literal ` | ` ("Login | Sign up", "Back to imports | Account transactions").
- A page header's actions (the accounts index header, the account summary header) are not copy: they sit in a flex container with a 12px gap and no delimiter, as `0.875rem` normal-weight links with no underline until hover. A text button among them (`.button--text`) takes the same size, weight, and hover.
- Two or more buttons (or a link mixed with a `button_to`) sit in a flex container with a small gap and no delimiter; in a table cell that is `.table-actions` on a `div` or `form` inside the `td` (never the `td` itself, which would lose its borders). `app/views/integrations/show.html.erb` is the reference.
- No middots, bullets, or slashes as separators, and no `→` appended to link text.

### Icons

Icons are functional only: they stand in for a control's label where a word won't fit, never decorate. The set is [Lucide](https://lucide.dev), through the `lucide-rails` gem, whose `lucide_icon "name", size: 16` helper inlines the SVG with `stroke="currentColor"` and `aria-hidden="true"`. The icon files ship inside the gem; don't copy third-party SVGs into `app/assets`.

- Size 16px inside the table and other dense UI.
- Colour comes from the control's `color`, so an icon follows its control's hover and theme states; never fill or stroke an icon with a literal colour.
- An icon-only control carries an `aria-label` naming what it does (see Accessibility).
- In use: `ellipsis-vertical` (the action-menu trigger); `plus`, `check`, and `x` (Create, Save, and Cancel in the transactions table).

### Action menus

A row with several actions puts them behind a kebab trigger (`menu-trigger`, `lucide_icon "ellipsis-vertical"`) that opens a popover menu (`menu`, `menu_controller.js`, styles in `menu.css`). The transactions table is the reference.

- Built on the Popover API: the menu is in the top layer, so the table's scroll box can't clip it. The browser closes it on an outside click or Escape; Escape (and Tab, or choosing an item that leaves the trigger visible) returns focus to the trigger, while an outside click leaves focus where the user clicked. The app requires a browser with the Popover API (Firefox 125+, via `allow_browser` in `ApplicationController`). CSS anchor positioning right-aligns it under the trigger, flipping above near the bottom of the window (and, on a viewport too short for either, pinning it to the bottom edge so every item stays reachable), before its first paint, so it never opens in one place and jumps to another; the view pairs the two with a per-row `anchor-name` / `position-anchor`. Don't position menus from the `toggle` event, which fires after the paint. Anchor placement needs both `anchor-name` and `position-try-fallbacks` (older Chromium can anchor but not flip); where either is missing, the controller places the menu by script, hidden until placed, and `menu.css` and the controller test for the same pair. The controller also closes the menu on scroll, focuses the first item on open (without scrolling, which would close it), moves between items with the arrow keys, Home, and End, activates the focused item on Space as well as Enter, and closes it once an item is chosen. An item that hides the trigger (Edit) moves focus to where the user goes next, here the edit form's first field.
- Markup: the trigger is a `<button type="button" popovertarget=…>` with `aria-haspopup="menu"`, `aria-expanded`, and an `aria-label`; the menu is `role="menu"` and each action a `role="menuitem"` link that keeps its own Turbo or Stimulus behaviour (confirmations included).
- Trigger: the same square as the form's icon buttons (`--action-button-size`, falling back to 28px outside the transactions table; 36px on phones), so the kebab lines up with Create and Save in the column; `--bark-light` at rest; on hover (only where the device can hover, since touch screens keep `:hover` after a tap) or while open, a `--field-border` outline, `--cream` fill, and `--honey-dark` icon.
- Menu: `--cream`, 1px `--divider` border, 8px radius, and a soft shadow, shared with the account picker's list; the form error panel is the only other floating surface. Items are `0.875rem` `--bark-medium` text (`1rem` with taller rows on phones) with a `--honey-light` hover and focus; keyboard focus adds a 2px ring, inset (still the translucent honey one; see Accessibility), since the tint alone barely shows on the dark theme.
- Order: the everyday action first (Edit), then state changes (Exclude or Restore, Unmerge), then a divider and Delete in `--color-negative`, always last.
- Only actions that apply to the row are listed; don't show disabled items.

### Buttons

Every button takes the shared `.button` classes (`buttons.css`); don't style a button in a page stylesheet. The base class is the **secondary** button, and modifiers change it:

- **`.button`** (secondary): an outlined button: transparent with a 1px `--divider` border and `--bark-medium` weight-600 text at `0.8rem`, 4px radius, `6px 16px` padding; hover `--honey-light`; a solid 2px `--accent-text` `:focus-visible` outline with a 1px offset; disabled at half opacity.
- **`--primary`:** `--honey-dark` fill, white text, hover `--honey`. The action that confirms, adds, or connects something: a form's submit, Connect, Add wallet, Link.
- **`--danger`:** `--color-error` fill, white text, slightly darker on hover. Only for the step that confirms a destructive action, such as the selection bar's Confirm Delete.
- **`--danger-text`:** `--color-negative` text on the outlined button, for the button that starts a removal (Disconnect, Remove, Unlink, Destroy).
- **`--small`:** `3px 10px` padding, for table cells, inline lists, and the dashboard's attention lines.
- **`--text`:** no border, fill, or padding, normal weight, underlined on hover, so the button reads as a link. With `--danger-text` it is the red Delete in the accounts and passkeys tables' Actions cells.

Primary and danger carry a transparent 1px border, so every variant has the same height. In forms the confirming action is primary and Cancel is secondary, at the same size; on phones they keep these styles. `button_to` wraps its button in a `form.button_to`, which `buttons.css` makes `inline-block` with no margin, so it sits in a line like a bare button; don't add per-page resets. Several buttons in one table cell go in a `.table-actions` cluster (`tables.css`), and a select beside them takes `.table-select`: `--cream` fill, `--divider` border, and a `--honey` border on hover and focus. The integrations page is the reference for in-table buttons. In an inline error panel (`.selection-error`), the Dismiss button keeps the shape and takes the panel's error colours.

**Icon form actions.** In the transactions table's form rows, Create, Save, and Cancel are square icon buttons (`.form-action`, `--primary` / `--secondary`) at `--action-button-size` (the edit fields' height, in rem; the column is sized from the same value) on desktop, so the Actions column stays narrow: `plus` for Create, `check` for Save, `x` for Cancel. Cancel has its own `--cream` fill and, on hover, a `--field-border` border with a `--honey-pale` fill, because the row behind it is often honey-tinted. Each keeps its word in a `.form-action__label` span, which is the accessible name (visually hidden on desktop), and a matching `title` for the tooltip. Below 1024px the icon hides and the word shows, so phones keep worded buttons. Enter submits and Escape cancels, as before.

**Icon buttons stay separate.** A few buttons have no word to show and are sized by where they sit, so they don't use `.button`: the form actions above and the kebab trigger (`.menu-trigger`) share `--action-button-size`, which the transactions Actions column is sized from; the theme toggle (`.theme-toggle-btn`) and the phone menu button (`.sidebar-menu-btn`) sit on the honey header in white; and a flash's dismiss (`.flash__close`) takes its panel's colour. Give a new icon-only control its own rule only when it has a reason like these.

### Editable cells (transactions table)

The pattern for changing a value in place on desktop:

1. Each editable value renders as `<button class="cell-edit">` that looks like plain cell text (`TransactionsHelper#edit_field_button`).
2. On hover or focus it gains a 1px `--field-border` outline, a `--cream` background, and, for list-backed fields (accounts, category), the honey caret. An empty value shows a muted italic placeholder such as "Add category".
3. Clicking it opens the row's edit form with that field focused (`transactions--row#editField`). Resting the pointer on a cell for 250ms preloads the form; a pointer sweeping across rows loads nothing.
4. The edit form replaces the row in place, once it has loaded: until then the shown row stays on screen, dimmed with a progress cursor, so the row never passes through a placeholder of a different height. Its fields take the hovered-cell look at the same height and offset (`--cell-edit-height`), and the row's read-only badges stay visible, so the row's height and the positions of its values don't change.
5. Save confirms; Cancel or Escape discards. An Escape that closes an open list only closes the list.

Rules that came with it:

- Cell buttons are a mouse shortcut and carry `tabindex="-1"`, so a keyboard doesn't pass through every cell of every row. Only do this when an equivalent keyboard path exists (here, the Edit item in the row's action menu and the form's own fields).
- Toggling Cleared saves at once with a PATCH of just that field (`button_to`, `aria-pressed`). If the server rejects it, edit mode opens to show the errors.
- Opening balances and virtual accounts are never editable inline; they render as plain text.

### Account pickers (combobox)

From and To in the transaction form are text fields that filter a grouped list (`transactions/_account_picker`, `combobox_controller.js`, `combobox.css`), because imports create an expense or revenue account per merchant and a plain select gets too long to scan. Use the same pattern when another list outgrows a select.

- A hidden `<select>` stays the source of truth: it submits, and other controllers listen to its `change` and disable its options. The visible input has no `name`.
- Clicking the field opens the whole list at the current account, with the name selected so typing replaces it. Reaching it with Tab opens nothing until the user types or presses an arrow key.
- Every typed word must appear in the name, in any order, ignoring case and accents. The list keeps its groups and highlights the best match.
- Enter or Tab picks the highlighted account; Enter with the list closed submits the form. Escape closes the list and restores the name; a second Escape cancels the edit. Leaving the field empty clears it, leaving a full account name picks it, and any other leftover text reverts.
- Asset, liability, and equity accounts are grouped by kind. Everyone else is under "Expense & revenue", listed once even when they have both an expense and a revenue account, because which of the two applies is a question about the transaction, not about whom it was with. The Type field asks it (below).
- Accounts the other side rules out stay listed at half opacity and can't be picked.
- The list is a popover in the menu's style (`--cream`, `--divider` border, 8px radius, soft shadow), at least as wide as the field and up to 360px, where names wrap instead of truncating. The highlighted option has a `--honey-light` tint and a 3px `--honey-dark` bar; the current account is weight 600. The controller places it, above the field when there is more room there, in the same task that shows it.

### Transaction search

- Use the shared `.list-filter` search field above both transaction lists. It fills the line on phones. Keep the excluded-transactions link alongside it on wider screens.
- Filters opens a wrapping panel of labelled fields and an Apply filters button. Choosing a preset clears custom dates and entering either date clears the preset. Entering an exact amount clears both inclusive bounds and entering either bound clears the exact amount. Amounts match the magnitude in each ledger currency without conversion. Pasted amounts accept the ledger’s thousands separators and currency symbols. Only the currency selector restricts the currency. Panel changes take effect only on Apply filters. A text search or removing another condition leaves unrelated edits in the panel. Keep removable conditions and Clear all visible below the search field when the panel is closed. Show invalid dates and amounts inline.
- Choose one transaction type and cleared status, and check any number of sources. A row matches any checked source, including those on merged originals. Manual means no sources. Each selection has its own removable condition.
- Account matches either side. From and To narrow each side independently. Category includes an explicit Uncategorized choice. Each field has a searchable checklist. Search within a checklist leaves selections intact. Apply filters combines alternatives within each field and requires every active field. Give each choice its own removable button.
- Search the full ledger within the current account and visibility settings. Match a literal phrase in the description, either account name or category, ignoring case. Also match the imported wording of the row's sources, including those of merged originals: descriptions, merchant names and wallet counterparty addresses, never raw payloads. Such a row keeps its own description, so the matching text may not be on screen.
- Above the rows of a filtered list, show the full match count and gross ledger amounts by currency, including unloaded pages. Keep the amounts neutral and let currency groups wrap on phones.
- Typing pauses for 300 ms before submitting. Enter submits immediately, / focuses the field outside editors, and Escape clears it. Refreshing results clears bulk selection and keeps the new-transaction draft in place.
- Below the search field, expand Saved searches to name the applied search or view the saved list. A saved date preset stays relative and custom dates stay exact. Opening a saved search starts at the newest matching transactions. If any selected account or category is unavailable, stay on the saved list and explain why.

### Accounts list: filter and combine

- **Filter:** a search field above the list, matching like the account picker (every word, any order, ignoring case and accents). Groups with no match are hidden. While it has text, a secondary button beside it selects or deselects every expense and revenue account shown.
- **Selection:** checked accounts stay checked while the filter hides them, and the count says how many are hidden. The bar and panels (`.selection-bar`, `.selection-confirmation`, shared with the transactions table) are fixed to the bottom of the window. A tall panel scrolls inside itself so some of the list stays in view, and the accounts page leaves room below its last row for whichever is open.
- **Combine panel:** Name, Money in (only when both kinds are selected), and Use for future imports, then a `--honey-pale` box that states the outcome before the primary button. It follows the selection while open, and suggested text stops updating once the user edits it. An error from the server appears in the panel, so the selection isn't lost.

### Type indicator and badges

- **Transaction type** (`.tx-type`): coloured text, not a pill: an arrow and a word ("↓ Withdrawal", "↑ Deposit", "⇄ Transfer") at `0.8rem`, weight 600, with no background or border. The arrow and word never wrap apart; a badge beside them may move to the next line. Deposits and refunds use `--color-positive`, withdrawals and clawbacks `--color-negative`, transfers `--bark-light`.
- **Type in the edit form:** with a person or merchant on one side, the type is a select in the same colours: Refund or Deposit for money in, Withdrawal or Clawback for money out, with a `title` that says what each does to spending or income. It posts to their expense or revenue account, creating it when missing. Picking someone new, or turning the direction round, suggests Withdrawal for money out and, for money in, Refund when they have an expense account, else Deposit. A transfer's type stays text, hidden on phones.
- **Source badges** (`.source-badge--simplefin`, `--lunchflow`, `--blockchain`, `--csv`): 3px radius, 1px `currentColor` border, under the date.
- **Status badges** (`.excluded-badge`, `.merged-badge`): outlined, 3px radius, beside the type. Merged is a link in the row that toggles the merged details; it is plain text in the edit form.
- **Status markers** (`.marker`): a parenthetical flag beside a value, such as an aggregator account's "(stale)" or "(missing)" currency, in `--accent-text` with a `title` that explains it.
- **Inline errors** (`.text-error`): an error message shown as plain text rather than a panel, such as a CSV import's "Error" and "Preview error", the error beside an import's state in the imports list, and a Lunch Flow account's ERROR or DISCONNECTED status, in `--text-error`. Never colour error text with a literal such as `red`.
- **Healthy status** (`.text-positive`): the counterpart for a status word that means all is well, such as a Lunch Flow account's ACTIVE, in `--color-positive`. The word carries the meaning; the colour only echoes it.

### Account summary header

An account's transactions page (`/accounts/:id/transactions`) opens with `accounts/_summary` (`account_summary.css`). It is not a panel: it sits on the page like any other page header.

- First line: the account name as the page's `<h1>`, the kind beside it in `--bark-light` at `0.875rem`, and at the right end the links Import CSV (real accounts only), Edit account, and Account details, styled like the accounts index header's actions: `0.875rem`, normal weight, no underline until hover, set apart by a gap rather than ` | `. They wrap below the name when space runs out.
- Second line: the ledger balance at `1rem` weight 600 with tabular numbers, in `--color-positive` or `--color-negative` with its sign, then the currency code in `--bark-light` at `0.8rem`. Virtual accounts show no balance.
- Third line, only for linked sources without brokerage positions, at `0.875rem` in `--bark-medium`: each source's badge, name, and "reports $X" (`title` gives when the source last reported that balance: SimpleFIN's balance date, otherwise when the balance last changed). When the ledger disagrees, a `.marker` "(differs by $X)" follows, whose `title` lists the usual causes. A source that reports in another currency shows its balance in that currency with the code beside it, and no difference, since the amounts don't compare. It is a prompt to check, not an error, so it is not `--text-error`. Sources stack one per line on phones.
- A source with brokerage positions is left off the third line. It gets its own Positions section, whose heading line carries what that line would: "Positions", the source's badge and name, then "reports $X" followed by "($X cash, $Y investments)" (left out when the holdings aren't all in the balance's currency) and any "(differs by $X)" marker. Under the heading is the Positions table (`accounts/_positions`, a native `.data-table`): Symbol, Name, Shares, Market Value, Cost Basis, Unrealized Gain, and Currency, largest position first. The gain is `--color-positive` or `--color-negative` with its sign, and an amount the feed left out is "—". When the table would overflow, `fit-columns` drops Name, Shares, Cost Basis, and Currency, and their values move to `0.8rem` lines under Symbol and Market Value, where the name wraps rather than truncating.
- The header stays current without a reload: `Account#broadcast_summary_update` replaces it over the account's own stream whenever a transaction changes the balance (through the same path as the sidebar balance), the account is renamed, changes currency, or is merged into, a source is linked or unlinked, or a linked source's reported balance or positions change.

The unfiltered `/transactions` page has no header.

### Forms

- Labels are visually hidden in table rows (still present for screen readers) and shown above each field on phones, in `--accent-text` at `0.75rem`.
- Field look on desktop: as described under editable cells. On phones: full width, `1rem` text (which also keeps iOS from zooming on focus), 8px 10px padding, `--field-border` outline.
- Validation errors appear in a panel (`.error-panel`) with `--bg-error`, `--text-error` text, a 1px `--border-error` outline, a 4px `--color-error` left border, and an 8px radius, listing each message. Every model form and the CSV upload form use it.

### Flash messages and empty states

- Flashes: an 8px-radius panel with a 4px left border in the feedback colour, dismissible.
- Empty states: `--honey-pale` panel, 8px radius, centred, with the next action as a link. Treat emptiness as a prompt to act, not a mood.
- Attention lists (the dashboard's "Needs attention"): one linked line per problem inside an 8px-radius `--divider` box, errors first in `--text-error`, notices as ordinary links. A line whose fix is one click (a stale connection's "Refresh now") carries that one secondary button at its right end, and the action returns to the dashboard. With nothing to show, a single muted line replaces the box.
- Queued work: a button whose action only enqueues a job (a connection's refresh, on the dashboard and the Integrations page) is replaced by the same button, disabled and reading "Refresh queued", until the job records its run. The page then reloads itself through a Turbo refresh broadcast, and again when the imports that refresh enqueued finish, so the result appears without a manual reload. If the job never reports in, the queued state lapses after 15 minutes and an open page reloads itself then to bring the button back. The flash still confirms the click.

## Phones

- Transaction rows are three lines: description and amount; From → To; then date, cleared, type, and category with the action-menu trigger on the right. Empty Category and Cleared are hidden.
- Rows are read-only until the user chooses Edit. Interactive controls are hidden with `display: none` behind a plain-text twin (`.cell-static`), which removes them from taps, the Tab order, and assistive technology. Don't rely on `pointer-events: none` to make something read-only.
- The edit form sits in the list like a row: no surrounding box, a divider underneath.
- The new-transaction form is folded behind a "New transaction" button (`disclosure` controller).

## Accessibility

- Every control is reachable by keyboard, except a mouse shortcut that duplicates a reachable path (and then it says so in a comment).
- Visible focus: a 2px ring with a 1px offset that contrasts at least 3:1 with the surface behind it. Buttons use solid `--accent-text`, which clears that in both themes; the older translucent honey ring (`color-mix` at 45%) falls short and is being replaced on the controls that still use it: the menu trigger and items, `.table-select`, the transaction form's icon buttons (`.form-action`), editable cells (`.cell-edit`), and the desktop edit form's inputs and selects.
- Give icon-only and value-only buttons an accessible name (`aria-label`), and toggles `aria-pressed`.
- Colour is never the only signal: the type indicator carries words and arrows, and balances carry signs.
- Check contrast in both themes; the dark theme mutes borders, not text.

## Copy

Write for the person managing their money, in plain words and sentence case. Buttons say what happens ("Save", "Create", "Mark as cleared"), and the same action keeps the same name throughout. Errors say what went wrong and how to fix it, without apologising. Never put real institution names, merchant strings, or account numbers in examples, placeholders, or tests (see "Privacy" in `AGENTS.md`).

## Verifying UI changes

- Rendered behaviour belongs in system tests (`test/system/*`), per `AGENTS.md`.
- Look at the result before calling it done: screenshot at 390px and around 1400px, in both themes, including any hover and edit states you changed.
- Check that rows keep their height when entering edit mode, that nothing scrolls the page sideways at 390px, and that phones stay read-only.
