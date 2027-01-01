import { Controller } from "@hotwired/stimulus"

// Drives the transaction-row checkboxes. Any number of rows can be selected to
// run bulk actions (delete, exclude, restore); when exactly two selected rows
// form a valid transfer pair, the merge action is also offered.
export default class extends Controller {
  static targets = [
    "checkbox", "bar", "count",
    "deleteButton", "excludeButton", "restoreButton", "mergeButton", "mergeMessage",
    "combineButton", "combineConfirmation", "combineOptions", "combineForm", "combineSurvivorId",
    "confirmation", "deleteConfirmation",
    "deleteForm", "excludeForm", "restoreForm"
  ]

  static BALANCE_SHEET_KINDS = [ "asset", "liability", "equity" ]

  connect() {
    // The browser restores checkbox state across a reload, so seed the selection from whatever
    // is already checked and reflect it in the action bar — otherwise the bar stays hidden while
    // boxes appear checked.
    this.selectedIds = this.checkboxTargets.filter(checkbox => checkbox.checked).map(checkbox => checkbox.dataset.transactionId)
    this.updateBar()
  }

  // An edit can remove a selected row from the current search.
  checkboxTargetDisconnected(checkbox) {
    const id = checkbox.dataset.transactionId
    if (!this.selectedIds?.includes(id)) return

    this.selectedIds = this.selectedIds.filter(selectedId => selectedId !== id)
    this.updateBar()
  }

  toggle(event) {
    const checkbox = event.target
    const id = checkbox.dataset.transactionId

    if (checkbox.checked) {
      this.selectedIds.push(id)
    } else {
      this.selectedIds = this.selectedIds.filter(sid => sid !== id)
    }

    this.updateBar()
  }

  updateBar() {
    if (this.selectedIds.length < 1) {
      this.hideBar()
      this.hideConfirmation()
      this.hideCombineConfirmation()
      this.hideDeleteConfirmation()
      return
    }

    if (this.hasCountTarget) {
      const noun = this.selectedIds.length === 1 ? "transaction" : "transactions"
      this.countTarget.textContent = `${this.selectedIds.length} ${noun} selected`
    }

    this.updateDeleteButton()
    this.updateExcludeButton()
    this.updateRestoreButton()
    this.updateMergeButton()
    this.updateCombineButton()

    this.barTarget.hidden = false
  }

  updateDeleteButton() {
    if (!this.hasDeleteButtonTarget) return
    // Anything selectable can be deleted.
    this.deleteButtonTarget.disabled = this.selectedIds.length < 1
  }

  updateExcludeButton() {
    if (!this.hasExcludeButtonTarget) return
    const allExcludable = this.selectedRows().every(row => row.dataset.selectionExcludable === "true")
    this.excludeButtonTarget.disabled = !allExcludable
  }

  updateRestoreButton() {
    if (!this.hasRestoreButtonTarget) return
    const allExcluded = this.selectedRows().every(row => row.dataset.selectionExcluded === "true")
    this.restoreButtonTarget.disabled = !allExcluded
  }

  updateMergeButton() {
    if (!this.hasMergeButtonTarget) return

    // Excluded rows are selectable (for Restore) but can never be merged.
    const anyExcluded = this.selectedRows().some(row => row.dataset.selectionExcluded === "true")

    if (this.selectedIds.length !== 2 || anyExcluded) {
      this.mergeButtonTarget.disabled = true
      if (this.hasMergeMessageTarget) this.mergeMessageTarget.textContent = ""
      return
    }

    const [dataA, dataB] = this.selectedIds.map(id => this.transactionData(id))
    if (!dataA || !dataB) {
      this.mergeButtonTarget.disabled = true
      return
    }

    const validation = this.validatePair(dataA, dataB)
    this.mergeButtonTarget.disabled = !validation.valid
    if (this.hasMergeMessageTarget) {
      this.mergeMessageTarget.textContent = validation.valid
        ? `${validation.srcName} → ${validation.destName}`
        : ""
    }
  }

  updateCombineButton() {
    if (!this.hasCombineButtonTarget) return

    const anyExcluded = this.selectedRows().some(row => row.dataset.selectionExcluded === "true")

    if (this.selectedIds.length < 2 || anyExcluded) {
      this.combineButtonTarget.disabled = true
      return
    }

    const rows = this.selectedIds.map(id => this.transactionData(id))
    this.combineButtonTarget.disabled = !rows.every(Boolean) || !this.validateDuplicates(rows)
  }

  // Duplicates of one event: equal amount + currency, one or more one-sided
  // rows sharing the same bank account on the same side (all src == BankX, or
  // all dest == BankX), plus at most one transfer touching that same account
  // on that same side (mirrors Transaction::Deduplicate). Mutually exclusive
  // with a valid transfer pair, which needs two one-sided rows on different
  // bank accounts.
  validateDuplicates(rows) {
    if (new Set(rows.map(row => row.amountMinor)).size !== 1) return false
    if (new Set(rows.map(row => row.currencyCode)).size !== 1) return false

    // FX and split rows are rejected by Transaction::Deduplicate, so don't offer
    // the action for them — mirror those server guards here.
    if (rows.some(row => row.hasFx || row.isSplit)) return false

    const transfers = rows.filter(row => this.isTransfer(row))
    const oneSided = rows.filter(row => !this.isTransfer(row))
    if (transfers.length > 1 || oneSided.length === 0) return false

    // Only the surviving transfer may be a merge result; a merge result whose
    // accounts were edited into a one-sided shape is still rejected server-side.
    if (oneSided.some(row => row.isMergeResult)) return false

    const isBs = kind => this.constructor.BALANCE_SHEET_KINDS.includes(kind)
    const allSrc = oneSided.every(row => isBs(row.srcKind))
    const allDest = oneSided.every(row => isBs(row.destKind))
    const side = allSrc ? "src" : (allDest ? "dest" : null)
    if (!side) return false

    const bankIds = new Set(oneSided.map(row => row[`${side}AccountId`]))
    if (bankIds.size !== 1) return false

    return transfers.every(row => {
      if (!bankIds.has(row[`${side}AccountId`])) return false
      // A merged transfer parks absorbed sources on the origin that keeps the
      // bank side, so one of its origins must still touch that account.
      if (row.isMergeResult && !row[`origin${side === "src" ? "Src" : "Dest"}AccountIds`].some(id => bankIds.has(id))) return false
      return true
    })
  }

  // Both sides balance-sheet.
  isTransfer(row) {
    const isBs = kind => this.constructor.BALANCE_SHEET_KINDS.includes(kind)
    return isBs(row.srcKind) && isBs(row.destKind)
  }

  // --- Row data helpers -----------------------------------------------------

  selectedRows() {
    return this.selectedIds.map(id => this.rowFor(id)).filter(Boolean)
  }

  rowFor(id) {
    const checkbox = this.checkboxTargets.find(cb => cb.dataset.transactionId === id)
    if (!checkbox) return null
    return checkbox.closest("[data-merge-amount-minor]")
  }

  transactionData(id) {
    const row = this.rowFor(id)
    if (!row) return null

    return {
      id,
      amountMinor: row.dataset.mergeAmountMinor,
      srcAccountId: row.dataset.mergeSrcAccountId,
      destAccountId: row.dataset.mergeDestAccountId,
      srcKind: row.dataset.mergeSrcKind,
      destKind: row.dataset.mergeDestKind,
      srcAccountName: row.dataset.mergeSrcAccountName,
      destAccountName: row.dataset.mergeDestAccountName,
      description: row.dataset.mergeDescription,
      category: row.dataset.mergeCategory,
      hasFx: row.dataset.mergeHasFx === "true",
      isSplit: row.dataset.mergeSplit === "true",
      isMergeResult: row.dataset.mergeMergeResult === "true",
      originSrcAccountIds: (row.dataset.mergeOriginSrcAccountIds || "").split(",").filter(Boolean),
      originDestAccountIds: (row.dataset.mergeOriginDestAccountIds || "").split(",").filter(Boolean),
      transactedAt: row.dataset.mergeTransactedAt,
      currencyCode: row.dataset.mergeCurrencyCode,
      currencyDecimalPlaces: this.parseDecimalPlaces(row.dataset.mergeCurrencyDecimalPlaces)
    }
  }

  // Zero is a real value (JPY), so only a missing or malformed attribute falls back to 2.
  parseDecimalPlaces(value) {
    const parsed = parseInt(value, 10)
    return Number.isNaN(parsed) ? 2 : parsed
  }

  validatePair(a, b) {
    const balanceSheetKinds = this.constructor.BALANCE_SHEET_KINDS
    const incomeExpenseKinds = [ "expense", "revenue" ]

    if (a.amountMinor !== b.amountMinor) {
      return { valid: false, reason: "Amounts must match" }
    }

    const aSrcBs = balanceSheetKinds.includes(a.srcKind)
    const bSrcBs = balanceSheetKinds.includes(b.srcKind)
    const aDestBs = balanceSheetKinds.includes(a.destKind)
    const bDestBs = balanceSheetKinds.includes(b.destKind)

    // Reject transactions that are already transfers (both sides balance-sheet)
    if ((aSrcBs && aDestBs) || (bSrcBs && bDestBs)) {
      return { valid: false, reason: "Cannot merge transactions that are already transfers" }
    }

    // Each must have exactly one balance-sheet side paired with income/expense
    const aValid = (aSrcBs && incomeExpenseKinds.includes(a.destKind)) || (aDestBs && incomeExpenseKinds.includes(a.srcKind))
    const bValid = (bSrcBs && incomeExpenseKinds.includes(b.destKind)) || (bDestBs && incomeExpenseKinds.includes(b.srcKind))

    if (!aValid || !bValid) {
      return { valid: false, reason: "Each transaction must be between a bank account and an income/expense account" }
    }

    // One must be BS→IE (withdrawal), the other IE→BS (deposit)
    if (aSrcBs && bDestBs) {
      if (a.srcAccountId === b.destAccountId) {
        return { valid: false, reason: "Source and destination accounts cannot be the same" }
      }
      return { valid: true, srcName: a.srcAccountName, destName: b.destAccountName }
    } else if (bSrcBs && aDestBs) {
      if (b.srcAccountId === a.destAccountId) {
        return { valid: false, reason: "Source and destination accounts cannot be the same" }
      }
      return { valid: true, srcName: b.srcAccountName, destName: a.destAccountName }
    } else {
      return { valid: false, reason: "One transaction must be a withdrawal and the other a deposit" }
    }
  }

  // --- Bulk actions ---------------------------------------------------------

  submitExclude() {
    this.submitBulk(this.excludeFormTarget)
  }

  submitRestore() {
    this.submitBulk(this.restoreFormTarget)
  }

  confirmDelete() {
    if (!this.hasDeleteConfirmationTarget) return
    const preview = this.deleteConfirmationTarget.querySelector(".selection-confirmation__preview")
    if (preview) {
      const noun = this.selectedIds.length === 1 ? "transaction" : "transactions"
      preview.textContent = `${this.selectedIds.length} ${noun} will be permanently deleted.`
    }
    this.deleteConfirmationTarget.hidden = false
    this.barTarget.hidden = true
  }

  submitDelete() {
    this.submitBulk(this.deleteFormTarget)
  }

  // Dismiss the delete confirmation without clearing the selection — the user
  // is undoing the "Delete" click, not the selection itself.
  cancelDelete() {
    this.hideDeleteConfirmation()
    this.updateBar()
  }

  // Injects the current selection as transaction_ids[] hidden inputs into the
  // given form, then submits it. Turbo handles the streamed response.
  submitBulk(form) {
    form.querySelectorAll("input[name='transaction_ids[]']").forEach(input => input.remove())
    this.selectedIds.forEach(id => {
      const input = document.createElement("input")
      input.type = "hidden"
      input.name = "transaction_ids[]"
      input.value = id
      form.appendChild(input)
    })
    form.requestSubmit()
  }

  // --- Merge confirmation ---------------------------------------------------

  showConfirmation() {
    if (!this.hasConfirmationTarget) return

    const [dataA, dataB] = this.selectedIds.map(id => this.transactionData(id))
    if (!dataA || !dataB) return

    const validation = this.validatePair(dataA, dataB)
    if (!validation.valid) return

    const form = this.confirmationTarget.querySelector("form")
    form.querySelector("[name='transaction_ids[]'][data-slot='a']").value = this.selectedIds[0]
    form.querySelector("[name='transaction_ids[]'][data-slot='b']").value = this.selectedIds[1]

    const descInput = form.querySelector("[name='description']")
    descInput.value = dataA.description || dataB.description || ""

    const dateInput = form.querySelector("[name='transacted_at']")
    const dateA = dataA.transactedAt
    const dateB = dataB.transactedAt
    dateInput.value = (dateA && dateB) ? (dateA < dateB ? dateA : dateB) : (dateA || dateB || "")

    const preview = this.confirmationTarget.querySelector(".selection-confirmation__preview")
    preview.textContent = `${validation.srcName} → ${validation.destName} · ${dataA.currencyCode} ${this.formatAmount(dataA.amountMinor, dataA.currencyDecimalPlaces)}`

    this.confirmationTarget.hidden = false
    this.barTarget.hidden = true
  }

  hideConfirmation() {
    if (!this.hasConfirmationTarget) return
    this.confirmationTarget.hidden = true
  }

  // --- Combine duplicates confirmation --------------------------------------

  showCombineConfirmation() {
    if (!this.hasCombineConfirmationTarget) return

    const rows = this.selectedIds.map(id => this.transactionData(id)).filter(Boolean)
    if (rows.length < 2 || !this.validateDuplicates(rows)) return

    const defaultId = this.defaultSurvivorId(rows)
    const hasTransfer = rows.some(row => this.isTransfer(row))

    this.combineOptionsTarget.innerHTML = ""
    rows.forEach(row => {
      const label = document.createElement("label")
      label.className = "selection-confirmation__option"

      const input = document.createElement("input")
      input.type = "radio"
      input.name = "combine_survivor"
      input.value = row.id
      input.checked = row.id === defaultId
      // A transfer always survives (Transaction::Deduplicate rejects any other
      // survivor), so the one-sided rows aren't offered.
      const removed = hasTransfer && !this.isTransfer(row)
      input.disabled = removed
      if (removed) label.classList.add("selection-confirmation__option--disabled")

      const body = document.createElement("span")
      body.className = "selection-confirmation__option-body"

      const title = document.createElement("span")
      title.className = "selection-confirmation__option-title"
      title.textContent = row.description || "(no description)"

      // Lead the subtext with the date — the field that distinguishes otherwise
      // identical duplicates.
      const details = []
      if (row.transactedAt) details.push(row.transactedAt.replace("T", " "))
      details.push(`${row.srcAccountName} → ${row.destAccountName}`)
      if (row.category) details.push(row.category)
      if (removed) details.push("Will be removed — a transfer is always kept")

      const detail = document.createElement("span")
      detail.className = "selection-confirmation__option-detail"
      detail.textContent = details.join(" · ")

      body.appendChild(title)
      body.appendChild(detail)
      label.appendChild(input)
      label.appendChild(body)
      this.combineOptionsTarget.appendChild(label)
    })

    this.combineConfirmationTarget.hidden = false
    this.barTarget.hidden = true
  }

  // Heuristic default (mirrors Transaction::Deduplicate): the transfer if one
  // is selected; else a categorized row, else the oldest by transacted_at.
  // When transacted_at ties — common for duplicates — break by smallest id
  // (the older record) so the default is stable rather than dependent on
  // selection order.
  defaultSurvivorId(rows) {
    const transfer = rows.find(row => this.isTransfer(row))
    if (transfer) return transfer.id

    const categorized = rows.filter(row => row.category && row.category.length > 0)
    const pool = categorized.length > 0 ? categorized : rows
    return pool.reduce((best, row) => {
      if (row.transactedAt < best.transactedAt) return row
      if (row.transactedAt === best.transactedAt && Number(row.id) < Number(best.id)) return row
      return best
    }).id
  }

  submitCombine() {
    const checked = this.combineOptionsTarget.querySelector("input[name='combine_survivor']:checked")
    if (!checked) return
    this.combineSurvivorIdTarget.value = checked.value
    this.submitBulk(this.combineFormTarget)
  }

  hideCombineConfirmation() {
    if (!this.hasCombineConfirmationTarget) return
    this.combineConfirmationTarget.hidden = true
  }

  hideDeleteConfirmation() {
    if (!this.hasDeleteConfirmationTarget) return
    this.deleteConfirmationTarget.hidden = true
  }

  hideBar() {
    if (!this.hasBarTarget) return
    this.barTarget.hidden = true
  }

  cancel() {
    this.selectedIds = []
    this.checkboxTargets.forEach(cb => cb.checked = false)
    this.hideBar()
    this.hideConfirmation()
    this.hideCombineConfirmation()
    this.hideDeleteConfirmation()
  }

  // String math, not Number: minor amounts of 18-decimal currencies exceed
  // Number.MAX_SAFE_INTEGER.
  formatAmount(minorStr, decimalPlaces) {
    const places = parseInt(decimalPlaces, 10) || 0
    const negative = minorStr.startsWith("-")
    const digits = minorStr.replace(/^[-+]/, "").padStart(places + 1, "0")
    const whole = digits.slice(0, digits.length - places)
    const fraction = places > 0 ? `.${digits.slice(-places)}` : ""
    return `${negative ? "-" : ""}${whole}${fraction}`
  }
}
