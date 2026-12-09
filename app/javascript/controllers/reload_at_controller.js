import { Controller } from "@hotwired/stimulus"

// Seconds between further tries once the deadline has passed. A morph refresh
// keeps this element when the server still renders it queued (a browser clock
// ahead of the server's, or a refresh Turbo ignored mid-visit), so the
// controller stays connected and tries again rather than leaving the page stuck.
const RETRY_MS = 10_000

// Reloads the page at a given moment. A "Refresh queued" button uses it to
// come back to life when its refresh job never reports in, since no
// broadcast will arrive to do it.
export default class extends Controller {
  static values = { time: String }

  // Stimulus calls this on connect too, and again if a morph changes the time.
  timeValueChanged() {
    // One second past the server's cutoff, so the reloaded page renders the
    // live button rather than the queued one again.
    this.schedule(Date.parse(this.timeValue) - Date.now() + 1000)
  }

  disconnect() {
    clearTimeout(this.timeoutId)
  }

  schedule(delay) {
    clearTimeout(this.timeoutId)
    this.timeoutId = setTimeout(() => {
      Turbo.session.refresh(window.location.href)
      this.schedule(RETRY_MS)
    }, Math.max(delay, 0))
  }
}
