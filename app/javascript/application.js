// Configure your import map in config/importmap.rb. Read more: https://github.com/rails/importmap-rails
import "@hotwired/turbo-rails"
import "controllers"

// Turbo Stream responses can leave cached search rows and totals stale.
// A write can happen on a transaction's own page, away from the index.
document.addEventListener("turbo:submit-end", ({ detail: { success, formSubmission, fetchResponse } }) => {
  if (success && !formSubmission.isSafe && fetchResponse.contentType?.includes("text/vnd.turbo-stream.html")) {
    Turbo.cache.clear()
  }
})
