import { Controller } from "@hotwired/stimulus"
import { normalizeSearchText } from "search_text"

// Drives the accounts index: the name filter and the expense/revenue account checkboxes.
// Selecting two or more accounts in one currency reveals a Combine action, whose panel asks for
// a name and what money in counts as. Empty accounts (no transactions) can also be cleaned up:
// the header "Clean up" button selects every empty account at once, and a bar Delete button
// removes a hand-picked subset — both open the same reviewable confirmation before deleting.
export default class extends Controller {
  static targets = [ "checkbox", "bar", "count", "message", "combineButton", "confirmation",
    "combineForm", "selectionSummary", "name", "moneyIn", "futureImports", "futureImportsNote",
    "importTextField", "importText", "outcome", "outcomeDetail", "deleteButton", "cleanupButton",
    "cleanupForm", "cleanupConfirmation", "cleanupList", "cleanupItemTemplate",
    "filter", "filterEmpty", "selectShownButton", "row", "group" ]

  connect() {
    // The browser restores checkbox state across a reload, so seed the selection from whatever
    // is already checked and reflect it in the action bar — otherwise the bar stays hidden while
    // boxes appear checked.
    this.selectedIds = this.checkboxTargets.filter(checkbox => checkbox.checked).map(checkbox => checkbox.dataset.accountId)
    this.filter()

    // The bar and panels are fixed over the foot of the page, so leave room to scroll the last
    // rows clear of whichever is open.
    this.panelObserver = new ResizeObserver(() => this.reservePanelSpace())
    this.panels().forEach(panel => this.panelObserver.observe(panel))
  }

  disconnect() {
    this.panelObserver.disconnect()
  }

  panels() {
    return [ ...this.barTargets, ...this.confirmationTargets, ...this.cleanupConfirmationTargets ]
  }

  reservePanelSpace() {
    const height = Math.max(0, ...this.panels().map(panel => panel.offsetHeight))
    this.element.style.paddingBottom = height > 0 ? `${height}px` : ""
  }

  // Every word typed must appear somewhere in the name, in any order. Selected accounts stay
  // selected while they are filtered out, so a selection can span several searches.
  filter() {
    if (this.hasFilterTarget) {
      const words = normalizeSearchText(this.filterTarget.value).split(" ")
      this.rowTargets.forEach(row => {
        const name = normalizeSearchText(row.dataset.accountName)
        row.hidden = !words.every(word => name.includes(word))
      })
      this.groupTargets.forEach(group => {
        group.hidden = !this.rowTargets.some(row => !row.hidden && group.contains(row))
      })
      this.filterEmptyTarget.textContent = this.rowTargets.some(row => !row.hidden) ? "" : "No matching accounts"
    }
    this.updateBar()
  }

  // Selects every expense and revenue account the filter shows, or deselects them when all of
  // them already are.
  toggleShown() {
    const shown = this.shownCheckboxes()
    const checked = shown.some(checkbox => !checkbox.checked)
    shown.forEach(checkbox => { checkbox.checked = checked })
    this.selectedIds = this.checkboxTargets.filter(checkbox => checkbox.checked).map(checkbox => checkbox.dataset.accountId)
    this.updateBar()
  }

  shownCheckboxes() {
    return this.checkboxTargets.filter(checkbox => !this.filteredOut(checkbox))
  }

  filteredOut(checkbox) {
    return checkbox.closest(".row").hidden
  }

  // Offered only while filtering: selecting every account there is helps no one.
  updateSelectShownButton() {
    if (!this.hasSelectShownButtonTarget) return

    const shown = this.shownCheckboxes()
    const verb = shown.every(checkbox => checkbox.checked) ? "Deselect" : "Select"
    this.selectShownButtonTarget.hidden = this.filterTarget.value.trim() === "" || shown.length === 0
    this.selectShownButtonTarget.textContent = `${verb} all ${shown.length} shown`
  }

  toggle(event) {
    const id = event.target.dataset.accountId

    if (event.target.checked) {
      this.selectedIds.push(id)
    } else {
      this.selectedIds = this.selectedIds.filter(selectedId => selectedId !== id)
    }

    this.updateBar()
  }

  updateBar() {
    this.updateSelectShownButton()
    // It deletes the current selection, so it can't stay open on a list made from another one.
    this.hideCleanupConfirmation()

    if (this.selectedIds.length < 1) {
      this.hideBar()
      this.hideConfirmation()
      return
    }

    this.countTarget.textContent = this.selectionSummary()

    const validation = this.validateSelection()
    this.combineButtonTarget.disabled = !validation.valid
    this.messageTarget.textContent = validation.valid ? "" : validation.reason

    // Delete is offered only when every checked account is empty — the per-row checkbox carries
    // its transaction count, and "0" means it can be destroyed (restrict_with_error otherwise).
    if (this.hasDeleteButtonTarget) {
      this.deleteButtonTarget.hidden = !this.selectedRows().every(row => row.dataset.transactionCount === "0")
    }

    // The list stays usable behind an open panel, so keep the panel on the current selection.
    if (!this.confirmationTarget.hidden && validation.valid) {
      this.refreshConfirmation()
      return
    }

    this.hideConfirmation()
    this.barTarget.hidden = false
  }

  selectionSummary() {
    const rows = this.selectedRows()
    const hidden = rows.filter(row => this.filteredOut(row)).length
    const summary = `${this.pluralize(rows.length, "account")} selected`
    return hidden > 0 ? `${summary}, ${hidden} hidden by the filter` : summary
  }

  // Combining requires two or more accounts that share one currency.
  validateSelection() {
    if (this.selectedIds.length < 2) {
      return { valid: false, reason: "Select two or more accounts to combine" }
    }

    if (new Set(this.selectedRows().map(row => row.dataset.currencyId)).size > 1) {
      return { valid: false, reason: "Selected accounts must use the same currency" }
    }
    return { valid: true }
  }

  selectedRows() {
    return this.checkboxesFor(this.selectedIds)
  }

  checkboxesFor(ids) {
    const checkboxes = new Map(this.checkboxTargets.map(checkbox => [ checkbox.dataset.accountId, checkbox ]))
    return ids.map(id => checkboxes.get(id)).filter(Boolean)
  }

  pluralize(count, noun) {
    return `${count} ${noun}${count === 1 ? "" : "s"}`
  }

  showConfirmation() {
    if (!this.validateSelection().valid) return

    this.combineFormTarget.reset()
    this.combineFormTarget.querySelector("#combine_errors").replaceChildren()
    this.nameEdited = false
    this.importTextEdited = false
    this.refreshConfirmation()

    this.confirmationTarget.hidden = false
    this.barTarget.hidden = true
    this.nameTarget.focus()
  }

  // Fits the panel to the selection and to the choices made in it. Text the user has typed is
  // left alone.
  refreshConfirmation() {
    const rows = this.selectedRows()
    const kinds = new Set(rows.map(row => row.dataset.kind))
    const bothKinds = kinds.size > 1
    const refunds = this.combineFormTarget.elements.money_in.value === "refund"
    const results = bothKinds && !refunds ? 2 : 1

    this.selectionSummaryTarget.textContent = this.selectionSummary()
    this.combineFormTarget.querySelectorAll("input[name='account_ids[]']").forEach(input => input.remove())
    this.appendAccountIds(this.combineFormTarget)

    if (!this.nameEdited) this.nameTarget.value = this.sharedName(rows)
    if (!this.importTextEdited) this.importTextTarget.value = this.nameTarget.value
    this.moneyInTarget.hidden = !bothKinds

    // An import rule has no direction, so it can feed only one account.
    this.futureImportsTarget.disabled = results > 1
    if (results > 1) this.futureImportsTarget.checked = false
    const future = this.futureImportsTarget.checked
    this.importTextFieldTarget.hidden = !future
    this.importTextTarget.disabled = !future

    if (results > 1) {
      this.futureImportsNoteTarget.textContent = "Only available when money in is treated as refunds"
    } else if (kinds.has("expense")) {
      this.futureImportsNoteTarget.textContent = "Adds an import rule. New money in will count as a refund"
    } else {
      this.futureImportsNoteTarget.textContent = "Adds an import rule. New money out will count as a clawback"
    }

    const transactions = rows.reduce((total, row) => total + Number(row.dataset.transactionCount), 0)
    this.outcomeTarget.textContent = results < rows.length
      ? `${rows.length} accounts become ${results}, with ${this.pluralize(transactions, "transaction")}.`
      : "Both accounts get this name."
    this.outcomeDetailTarget.textContent = [
      future ? "" : "New imports under other names still create their own accounts.",
      results < rows.length ? "This can't be undone." : ""
    ].filter(Boolean).join(" ")
  }

  editName() {
    this.nameEdited = true
    this.refreshConfirmation()
  }

  editImportText() {
    this.importTextEdited = true
  }

  // Treating money in as refunds makes a rule possible, and without one the next import would
  // start another account, so it is on until the user says otherwise.
  changeMoneyIn(event) {
    this.futureImportsTarget.checked = event.target.value === "refund"
    this.refreshConfirmation()
  }

  // The words the names start with in common, leaving out the memo each one ends in. Accounts
  // whose name starts with another word than the busiest account's have no say, so one odd name
  // doesn't spoil the suggestion. Falls back to the busiest account's name.
  sharedName(rows) {
    const busiest = rows.reduce((best, row) =>
      Number(row.dataset.transactionCount) > Number(best.dataset.transactionCount) ? row : best)
    const words = busiest.dataset.accountName.trim().split(/\s+/)
    const others = rows.map(row => row.dataset.accountName.trim().toLowerCase().split(/\s+/))
      .filter(other => other[0] === words[0].toLowerCase())
    if (others.length < 2) return busiest.dataset.accountName

    const differs = words.findIndex((word, index) => others.some(other => other[index] !== word.toLowerCase()))
    const shared = (differs === -1 ? words : words.slice(0, differs)).join(" ")
    // A word like "The" says nothing about who it is.
    return shared.length < 4 ? busiest.dataset.accountName : shared
  }

  // Keeps the panel open, with its error, when the server refuses.
  combined(event) {
    if (event.detail.success) this.cancel()
  }

  appendAccountIds(form) {
    this.selectedIds.forEach(id => {
      const input = document.createElement("input")
      input.type = "hidden"
      input.name = "account_ids[]"
      input.value = id
      form.appendChild(input)
    })
  }

  // Header "Clean up" affordance: check every empty account the server flagged, then open the
  // reviewable confirmation listing exactly what will be deleted.
  confirmCleanup() {
    const ids = JSON.parse(this.cleanupButtonTarget.dataset.emptyAccountIds || "[]").map(String)
    this.selectedIds = ids
    this.checkboxTargets.forEach(checkbox => { checkbox.checked = ids.includes(checkbox.dataset.accountId) })
    this.openCleanupConfirmation(ids)
  }

  // Bar Delete: confirm the hand-picked subset (only shown when every checked account is empty).
  confirmDeleteSelected() {
    this.openCleanupConfirmation(this.selectedIds)
  }

  openCleanupConfirmation(ids) {
    const rows = this.checkboxesFor(ids)

    this.cleanupListTarget.replaceChildren()
    rows.forEach(row => {
      const fragment = this.cleanupItemTemplateTarget.content.cloneNode(true)
      fragment.querySelector(".selection-confirmation__cleanup-name").textContent = row.dataset.accountName
      this.cleanupListTarget.appendChild(fragment)
    })

    const noun = rows.length === 1 ? "account" : "accounts"
    this.cleanupConfirmationTarget.querySelector(".selection-confirmation__preview").textContent =
      `${rows.length} empty expense/revenue ${noun} will be permanently deleted.`

    this.cleanupConfirmationTarget.hidden = false
    this.hideBar()
    // The header button replaces the selection an open Combine panel was filled from.
    this.hideConfirmation()
    this.updateSelectShownButton()
  }

  submitCleanup() {
    const form = this.cleanupFormTarget
    form.querySelectorAll("input[name='account_ids[]']").forEach(input => input.remove())
    this.appendAccountIds(form)
    form.requestSubmit()
  }

  // The header button can be present on a page whose selection bar isn't rendered (the empty
  // accounts state), so guard the bar/confirmation targets here.
  hideBar() {
    if (this.hasBarTarget) this.barTarget.hidden = true
  }

  hideConfirmation() {
    if (this.hasConfirmationTarget) this.confirmationTarget.hidden = true
  }

  hideCleanupConfirmation() {
    if (this.hasCleanupConfirmationTarget) this.cleanupConfirmationTarget.hidden = true
  }

  cancel() {
    this.selectedIds = []
    this.checkboxTargets.forEach(checkbox => { checkbox.checked = false })
    this.hideBar()
    this.hideConfirmation()
    this.hideCleanupConfirmation()
    this.updateSelectShownButton()
  }
}
