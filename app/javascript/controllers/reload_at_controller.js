import { Controller } from "@hotwired/stimulus"

// Reloads the page at a given moment. A "Refresh queued" button uses it to
// come back to life when its refresh job never reports in, since no
// broadcast will arrive to do it.
export default class extends Controller {
  static values = { time: String }

  connect() {
    const delay = Math.max(Date.parse(this.timeValue) - Date.now(), 0)
    // One second past the server's cutoff, so the reloaded page renders the
    // live button rather than the queued one again.
    this.timeoutId = setTimeout(() => Turbo.session.refresh(window.location.href), delay + 1000)
  }

  disconnect() {
    clearTimeout(this.timeoutId)
  }
}
