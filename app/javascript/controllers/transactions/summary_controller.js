import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  // Turbo puts forms generated for menu links outside the list. Listen on
  // document so those actions refresh the same totals as inline and bulk edits.
  refresh({ detail: { success, formSubmission } }) {
    if (!success || formSubmission.isSafe) return

    if (this.element.src) this.element.reload()
    else this.element.src = this.element.dataset.url
  }
}
