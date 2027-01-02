import { Controller } from "@hotwired/stimulus"
import { normalizeSearchText } from "search_text"

const dateNames = ["period", "from_date", "to_date"]
const filterNames = ["q", ...dateNames]

export default class extends Controller {
  static targets = ["input", "filters", "apply", "toggle", "conditions", "active"]

  connect() {
    // A history snapshot can contain the text typed just before navigation.
    const applied = this.applied
    for (const name of filterNames) this.fields[name].value = applied[name] || ""
    this.restoreChoices(applied)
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

  get groups() {
    return this.inputTarget.form.querySelectorAll("[data-filter-name]")
  }

  restoreChoices(values) {
    for (const group of this.groups) {
      const ids = values[group.dataset.filterName] || []
      for (const box of group.querySelectorAll("[type=checkbox]")) box.checked = ids.includes(box.value)
    }
  }

  findOptions({ target }) {
    const words = normalizeSearchText(target.value).split(" ")
    for (const option of target.closest("fieldset").querySelectorAll("label")) {
      const name = normalizeSearchText(option.textContent)
      option.hidden = !words.every(word => name.includes(word))
    }
  }

  choosePeriod() {
    this.fields.from_date.value = ""
    this.fields.to_date.value = ""
  }

  customDates() {
    this.fields.period.value = ""
  }

  clearAll(event) {
    event.preventDefault()
    this.choosePeriod()
    this.customDates()
    this.restoreChoices({})
    for (const group of this.groups) {
      const target = group.querySelector("[type=search]")
      target.value = ""
      this.findOptions({ target })
    }
    this.inputTarget.value = ""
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

  // Chip removal changes only that condition, even with unfinished panel edits.
  submit(event) {
    this.stop()
    this.submitter = event.submitter
    if (this.submitter === this.applyTarget && !this.inputTarget.form.reportValidity()) event.preventDefault()
    if (this.submitter?.hasAttribute("data-clear-dates")) {
      this.choosePeriod()
      this.customDates()
    }
    if (this.submitter && this.submitter !== this.applyTarget) this.filtersTarget.focus()
  }

  replaceChoices(data, values) {
    for (const group of this.groups) {
      const name = group.dataset.filterName
      data.delete(name + "[]")
      for (const id of values[name] || []) data.append(name + "[]", id)
    }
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
        data.delete(name)
        data.delete(name + "[]")
        const value = applied[name]
        if (Array.isArray(value)) {
          for (const id of value) data.append(name + "[]", id)
        } else if (value) data.set(name, value)
      }
      return
    }

    const values = { ...this.applied }
    if (event.target === this.inputTarget.form) {
      values.q = this.inputTarget.value.trim()
      if (this.submitter === this.applyTarget) {
        for (const name of dateNames) values[name] = data.get(name)
        for (const group of this.groups) {
          const name = group.dataset.filterName
          values[name] = data.getAll(name + "[]")
        }
      } else if (this.submitter?.dataset.filter) {
        const { filter, id } = this.submitter.dataset
        values[filter] = values[filter].filter(value => value !== id)
        for (const box of this.inputTarget.form.querySelectorAll(`[name="${filter}[]"]`)) {
          if (box.value === id) box.checked = false
        }
      } else if (this.submitter?.hasAttribute("data-clear-dates")) {
        for (const name of dateNames) delete values[name]
      }
    }
    this.replaceChoices(data, values)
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
    this.replaceChoices(url.searchParams, applied)
    this.toggleTarget.href = url
  }
}
