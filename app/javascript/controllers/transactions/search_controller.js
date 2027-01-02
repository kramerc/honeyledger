import { Controller } from "@hotwired/stimulus"

const dateNames = ["period", "from_date", "to_date"]
const amountNames = ["exact_amount", "min_amount", "max_amount"]
const filterNames = ["q", ...dateNames, ...amountNames, "currency", "transaction_type", "cleared_status"]

function setSources(data, sources = []) {
  data.delete("sources[]")
  for (const source of sources) data.append("sources[]", source)
}

export default class extends Controller {
  static targets = ["input", "filters", "apply", "toggle", "conditions", "active"]

  connect() {
    // A history snapshot can contain the text typed just before navigation.
    this.restore(this.applied)
    this.loaded()
  }

  restore(values) {
    for (const name of filterNames) this.fields[name].value = values[name] || ""
    for (const field of this.fields["sources[]"]) field.checked = values.sources?.includes(field.value) || false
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

  remove(event) {
    const { name, value } = event.currentTarget.dataset
    const applied = this.applied
    const values = { ...(this.pending || applied) }
    // A chip can still show the old value while Apply replaces it.
    const group = name === "dates" ? dateNames : name === "amounts" ? amountNames : null
    if (group) {
      if (group.some(key => (values[key] || "") !== (applied[key] || ""))) return
      for (const key of group) {
        this.fields[key].value = ""
        delete values[key]
      }
    } else if (name === "sources") {
      values.sources = (values.sources || []).filter(source => source !== value)
      for (const field of this.fields["sources[]"]) if (field.value === value) field.checked = false
    } else {
      if (values[name] !== value) return
      delete values[name]
      this.fields[name].value = ""
    }
    // The button just pressed goes away with the filter it removes.
    this.filtersTarget.focus()
    this.pending = values
    this.inputTarget.form.requestSubmit()
  }

  clearAll(event) {
    event.preventDefault()
    this.restore({})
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

  // Only Apply filters sends panel drafts. The form skips the browser's own
  // validation, so a half-typed date can't block a text search, and checks the
  // fields here instead.
  submit(event) {
    this.stop()
    // Turbo cancels a superseded request. Compose searches from the latest
    // submission while the frame still describes the previous results.
    if (event.submitter === this.applyTarget) {
      if (!this.inputTarget.form.reportValidity()) return event.preventDefault()

      this.pending = {}
      for (const name of filterNames) this.pending[name] = this.fields[name].value
      this.pending.sources = Array.from(this.fields["sources[]"]).filter(field => field.checked).map(field => field.value)
    } else {
      this.pending ||= this.applied
    }
    this.submission = null
    this.pending.q = this.inputTarget.value.trim()
  }

  started(event) {
    this.submission = event.detail.formSubmission
  }

  finished(event) {
    if (event.detail.formSubmission !== this.submission || event.detail.success) return

    this.pending = null
    this.restore(this.applied)
  }

  // Use the applied query, not a pending keystroke, for the composer,
  // inline edits, bulk forms and saved searches. Clear stale hidden values.
  // The saved search form lists every criterion it stores, not just the query.
  applyQuery(event) {
    const data = event.formData
    const criteria = event.target.dataset.searchCriteria
    if (criteria) {
      const applied = this.applied
      applied.show_excluded = new URLSearchParams(location.search).get("show_excluded")
      for (const name of criteria.split(" ")) {
        if (name === "sources") setSources(data, applied.sources)
        else if (applied[name]) data.set(name, applied[name])
        else data.delete(name)
      }
      return
    }

    const values = event.target === this.inputTarget.form && this.pending ? this.pending : this.applied
    setSources(data, values.sources)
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
    this.pending = null
    this.submission = null
    const url = new URL(this.toggleTarget.href)
    const applied = this.applied
    this.activeTarget.replaceChildren(this.conditionsTarget.content.cloneNode(true))
    for (const name of filterNames) {
      if (applied[name]) url.searchParams.set(name, applied[name])
      else url.searchParams.delete(name)
    }
    setSources(url.searchParams, applied.sources)
    this.toggleTarget.href = url
  }
}
