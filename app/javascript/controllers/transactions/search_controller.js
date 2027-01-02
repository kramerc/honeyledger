import { Controller } from "@hotwired/stimulus"

const panelNames = ["period", "from_date", "to_date", "exact_amount", "min_amount", "max_amount", "currency"]
const filterNames = ["q", ...panelNames]

export default class extends Controller {
  static targets = ["input", "filters", "apply", "toggle", "conditions", "active"]

  connect() {
    // A history snapshot can contain the text typed just before navigation.
    const applied = this.applied
    for (const name of filterNames) this.fields[name].value = applied[name] || ""
    this.loaded()
  }

  disconnect() {
    this.stop()
  }

  get fields() {
    return this.inputTarget.form.elements
  }

  get applied() {
    return JSON.parse(this.conditionsTarget.dataset.params)
  }

  choosePeriod() {
    this.fields.from_date.value = ""
    this.fields.to_date.value = ""
  }

  customDates() {
    this.fields.period.value = ""
  }

  exactAmount() {
    this.fields.min_amount.value = ""
    this.fields.max_amount.value = ""
  }

  amountRange() {
    this.fields.exact_amount.value = ""
  }

  clearAll(event) {
    event.preventDefault()
    for (const name of filterNames) this.fields[name].value = ""
    this.inputTarget.focus()
    this.inputTarget.form.requestSubmit(this.applyTarget)
  }

  focus(event) {
    if (event.key !== "/" || event.defaultPrevented || event.ctrlKey || event.metaKey || event.altKey) return
    if (event.target.isContentEditable || event.target.closest("input, textarea, select, [role=combobox]")) return

    event.preventDefault()
    this.inputTarget.focus()
    this.inputTarget.select()
  }

  schedule(event) {
    this.stop()
    if (!event.isComposing) this.timer = setTimeout(() => this.inputTarget.form.requestSubmit(), 300)
  }

  stop() {
    clearTimeout(this.timer)
  }

  clear(event) {
    event.preventDefault()
    this.inputTarget.value = ""
    this.inputTarget.focus()
    this.inputTarget.form.requestSubmit()
  }

  // Enter would otherwise press Apply filters, the form's default button.
  search(event) {
    if (event.isComposing) return

    event.preventDefault()
    this.inputTarget.form.requestSubmit()
  }

  // Only Apply filters sends the panel fields. The form skips the browser's own
  // validation, so a half-typed date can't block a text search, and checks the
  // fields here instead.
  submit(event) {
    this.stop()
    this.removing = event.submitter?.dataset.remove?.split(" ") || []
    for (const name of this.removing) this.fields[name].value = ""
    if (this.removing.length) this.filtersTarget.focus()
    this.applyingFilters = event.submitter === this.applyTarget
    if (this.applyingFilters && !this.inputTarget.form.reportValidity()) event.preventDefault()
  }

  // Use the applied query, not a pending keystroke, for the composer,
  // inline edits, bulk forms and saved searches. Clear stale hidden values.
  // The saved search form lists every criterion it stores, not just the query.
  applyQuery(event) {
    const data = event.formData
    const criteria = event.target.dataset.searchCriteria
    if (criteria) {
      const applied = new URLSearchParams(location.search)
      for (const name of criteria.split(" ")) {
        if (applied.get(name)) data.set(name, applied.get(name))
        else data.delete(name)
      }
      return
    }

    const values = { ...this.applied }
    if (event.target === this.inputTarget.form) {
      values.q = this.inputTarget.value.trim()
      if (this.applyingFilters) for (const name of panelNames) values[name] = data.get(name)
      for (const name of this.removing || []) delete values[name]
    }
    for (const name of filterNames) {
      if (values[name]) data.set(name, values[name])
      else data.delete(name)
    }
  }

  // Different searches share row IDs and the end marker. Turbo waits for
  // a repaint after this event, so check the applied filters when the action actually
  // runs. The composer and unrelated streams still render normally.
  guardRow(event) {
    const { newStream, render } = event.detail
    const source = "transactionQuery" in newStream.dataset ? newStream :
      newStream.querySelector("template")?.content.querySelector("[data-transaction-query]")
    if (!source) return

    const { transactionQuery: query, transactionDates: dates } = source.dataset
    event.detail.render = stream => {
      const applied = this.conditionsTarget.dataset
      if (query !== applied.params) return
      // A preset keeps its parameters when it rolls over to later dates. A row
      // joining the list must match those dates. A removal only must not predate
      // them, so a list left open past month end still applies its own edits.
      if (newStream.action === "before" && dates !== applied.dates) return
      if (newStream.action === "remove" && dates < applied.dates) return
      return render(stream)
    }
  }

  loaded() {
    const url = new URL(this.toggleTarget.href)
    const applied = this.applied
    this.activeTarget.replaceChildren(this.conditionsTarget.content.cloneNode(true))
    for (const name of filterNames) {
      if (applied[name]) url.searchParams.set(name, applied[name])
      else url.searchParams.delete(name)
    }
    this.toggleTarget.href = url
  }
}
