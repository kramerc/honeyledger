import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = [ "srcAccount", "destAccount", "type", "counterpartKind", "amount", "currency", "error" ]
  static values = { accountName: String }
  static TYPE_CONFIG = {
    withdrawal: { label: "↓ Withdrawal", hint: "Counts as spending" },
    refund:     { label: "↑ Refund",     hint: "Reduces spending" },
    deposit:    { label: "↑ Deposit",    hint: "Counts as income" },
    clawback:   { label: "↓ Clawback",   hint: "Reduces income" },
    transfer:   { label: "⇄ Transfer" }
  }
  // What each kind of account makes of money coming in from it or going out to it.
  static COUNTERPART_TYPES = {
    in:  { expense: "refund", revenue: "deposit" },
    out: { expense: "withdrawal", revenue: "clawback" }
  }

  connect() {
    this.refresh()
  }

  // Starts from the saved or restored type rather than suggesting one.
  refresh() {
    this.updateEnabledAccounts(false)
    this.suggestedFor = this.counterpart?.key
    this.updateCurrency()
    this.updateTypeFromSelectedAccounts()
  }

  // Cancel resets the form. The event comes just before the fields change
  // back, so wait for them before working out what follows from the accounts.
  refreshAfterReset() {
    queueMicrotask(() => this.refresh())
  }

  clearError() {
    if (this.hasErrorTarget) {
      this.errorTarget.remove()
    }
  }

  updateEnabledAccounts(resetInvalidFields = true) {
    if (!this.hasSrcAccountTarget || !this.hasDestAccountTarget) return

    const { id: srcId, kind: srcKind } = this.selectedAccount(this.srcAccountTarget)
    const { id: destId, kind: destKind } = this.selectedAccount(this.destAccountTarget)
    const srcOptions = this.srcAccountTarget.options
    const destOptions = this.destAccountTarget.options

    /*
      Disable options that would create invalid transactions:
      - Source and destination accounts cannot be the same
      - Cannot transact from a revenue account to an expense account
      - Cannot transact from an expense account to a revenue account
    */
    const isIncomeExpense = (kind) => kind === "expense" || kind === "revenue"

    for (const option of srcOptions) {
      const sameId = option.value !== "" && option.value === destId
      const incompatibleKind = isIncomeExpense(destKind) && isIncomeExpense(option.dataset.kind)
      option.disabled = sameId || incompatibleKind
      if (resetInvalidFields && option.disabled && option.selected) {
        this.srcAccountTarget.selectedIndex = 0
      }
    }
    for (const option of destOptions) {
      const sameId = option.value !== "" && option.value === srcId
      const incompatibleKind = isIncomeExpense(srcKind) && isIncomeExpense(option.dataset.kind)
      option.disabled = sameId || incompatibleKind
      if (resetInvalidFields && option.disabled && option.selected) {
        this.destAccountTarget.selectedIndex = 0
      }
    }
  }

  updateCurrency() {
    if (!this.hasDestAccountTarget || !this.hasCurrencyTarget) return

    const select = this.destAccountTarget
    const option = select.options[select.selectedIndex]
    const currency = option ? option.dataset.currency || "" : ""
    this.currencyTarget.textContent = currency || "—"
  }

  // A newly picked person or merchant, or money now going the other way, gets
  // the likeliest type: spending, or money back when they have an expense
  // account to take it off. Changing only the bank account keeps the choice.
  suggestCounterpartKind() {
    const counterpart = this.counterpart
    if (!this.hasCounterpartKindTarget || !counterpart || counterpart.key === this.suggestedFor) return

    this.suggestedFor = counterpart.key
    const refundable = counterpart.option.dataset.expense === "true"
    this.counterpartKindTarget.value = counterpart.direction === "out" || refundable ? "expense" : "revenue"
  }

  // Saving as spending or a refund gives the party an expense account if they
  // had none. The page's other forms were rendered before that, so tell them,
  // or they would go on suggesting Deposit. Runs before the response's stream
  // replaces this form.
  noteExpenseAccount(event) {
    const counterpart = this.counterpart
    if (!event.detail.fetchResponse.succeeded || !counterpart || this.counterpartKindTarget.value !== "expense") return

    const value = CSS.escape(counterpart.option.value)
    for (const option of document.querySelectorAll(`[data-controller~="${this.identifier}"] option[value="${value}"][data-expense]`)) {
      option.dataset.expense = "true"
    }
  }

  updateTypeFromSelectedAccounts() {
    if (!this.hasSrcAccountTarget || !this.hasDestAccountTarget || !this.hasCounterpartKindTarget) return

    const counterpart = this.counterpart
    const select = this.counterpartKindTarget
    select.hidden = !counterpart
    select.disabled = !counterpart
    if (this.hasTypeTarget) this.typeTarget.hidden = !!counterpart

    if (counterpart) {
      const { TYPE_CONFIG, COUNTERPART_TYPES } = this.constructor
      const types = COUNTERPART_TYPES[counterpart.direction]
      for (const option of select.options) option.text = TYPE_CONFIG[types[option.value]].label
      select.className = this.typeClass(types[select.value])
      select.title = TYPE_CONFIG[types[select.value]].hint
    } else {
      const bothChosen = this.selectedAccount(this.srcAccountTarget).kind && this.selectedAccount(this.destAccountTarget).kind
      this.updateTypeTarget(bothChosen ? "transfer" : undefined)
    }
  }

  // The expense or revenue side, once both sides are chosen, and which way the
  // money goes. The key changes when either does.
  get counterpart() {
    if (!this.hasSrcAccountTarget || !this.hasDestAccountTarget) return null

    const isIncomeExpense = (kind) => kind === "expense" || kind === "revenue"
    const { kind: srcKind } = this.selectedAccount(this.srcAccountTarget)
    const { kind: destKind } = this.selectedAccount(this.destAccountTarget)
    if (!srcKind || !destKind || isIncomeExpense(srcKind) === isIncomeExpense(destKind)) return null

    const direction = isIncomeExpense(srcKind) ? "in" : "out"
    const select = direction === "in" ? this.srcAccountTarget : this.destAccountTarget
    const option = select.options[select.selectedIndex]
    return { option, direction, key: `${direction}:${option.value}` }
  }

  selectedAccount(select) {
    const option = select.options[select.selectedIndex]
    if (!option) {
      return { id: undefined, kind: undefined, currency: undefined }
    }
    return {
      id: option.value,
      kind: option.dataset.kind || undefined,
      currency: option.dataset.currency || undefined
    }
  }

  updateTypeTarget(type) {
    if (!this.hasTypeTarget) return

    const config = this.constructor.TYPE_CONFIG[type]
    this.typeTarget.textContent = config ? config.label : ""
    this.typeTarget.className = config ? this.typeClass(type) : ""
  }

  typeClass(type) {
    return `tx-type tx-type--${type}`
  }
}
