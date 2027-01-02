import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["input", "toggle"]

  connect() {
    // A history snapshot can contain the text typed just before navigation.
    this.inputTarget.value = this.query
    this.loaded()
  }

  disconnect() {
    this.stop()
  }

  get query() {
    return new URLSearchParams(location.search).get("q") || ""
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

    const query = event.target === this.inputTarget.form ? this.inputTarget.value.trim() : this.query
    if (query) data.set("q", query)
    else data.delete("q")
  }

  // Different searches share row IDs and the end marker. Turbo waits for
  // a repaint after this event, so check the URL when the action actually
  // runs. The composer and unrelated streams still render normally.
  guardRow(event) {
    const { newStream, render } = event.detail
    const query = newStream.dataset.transactionQuery ??
      newStream.querySelector("template")?.content.querySelector("[data-transaction-query]")?.dataset.transactionQuery
    if (query === undefined) return

    event.detail.render = stream => {
      if (query === this.query) return render(stream)
    }
  }

  loaded() {
    const url = new URL(this.toggleTarget.href)
    if (this.query) url.searchParams.set("q", this.query)
    else url.searchParams.delete("q")
    this.toggleTarget.href = url
  }
}
