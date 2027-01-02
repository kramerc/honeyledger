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
  // inline edits and bulk forms that Turbo submits from this list.
  applyQuery(event) {
    const data = event.formData
    if (event.target === this.inputTarget.form) {
      const query = this.inputTarget.value.trim()
      if (query) data.set("q", query)
      else data.delete("q")
    } else if (this.query) {
      data.set("q", this.query)
    }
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

  // Turbo keeps its page snapshots after a form answered with streams, so
  // going back to an earlier search would show its old rows and totals.
  forgetSnapshots({ detail: { success, formSubmission } }) {
    if (success && !formSubmission.isSafe) Turbo.cache.clear()
  }

  loaded() {
    const url = new URL(this.toggleTarget.href)
    if (this.query) url.searchParams.set("q", this.query)
    else url.searchParams.delete("q")
    this.toggleTarget.href = url
  }
}
