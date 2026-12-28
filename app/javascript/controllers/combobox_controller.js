import { Controller } from "@hotwired/stimulus"

// A type-to-filter picker in front of a <select> (transactions/_account_picker).
//
// The select stays in the form, hidden, as the source of truth: it is what
// submits, and other controllers read it, listen to its change event, and
// disable its options. This controller builds the list from its options each
// time it opens, so grouping and disabled options carry over.
//
// Focus never leaves the text field; the highlighted option is tracked with
// aria-activedescendant. The list is a manual popover: the top layer keeps the
// table from clipping it, and closing is decided here, because leaving the
// field also has to settle what the typed text meant.
export default class extends Controller {
  static targets = [ "select", "input", "popover", "list", "empty" ]

  // Gap between field and list, and the least room kept from the viewport edge.
  static OFFSET = 4
  static MAX_HEIGHT = 320
  static MIN_HEIGHT = 80

  connect() {
    this.form = this.selectTarget.form
    this.sync = this.sync.bind(this)
    this.syncAfterReset = () => queueMicrotask(this.sync)
    this.place = this.place.bind(this)
    this.placeOnScroll = (event) => { if (!this.popoverTarget.contains(event.target)) this.place() }

    // The form's own change handlers may clear this select when the other
    // side changes; they run first, on the select itself.
    this.form?.addEventListener("change", this.sync)
    this.form?.addEventListener("reset", this.syncAfterReset)
    this.close()
    this.sync()
  }

  disconnect() {
    this.form?.removeEventListener("change", this.sync)
    this.form?.removeEventListener("reset", this.syncAfterReset)
    this.stopTracking()
  }

  // Show the select's current choice in the field. While the list is open the
  // field holds what the user is typing, so leave it alone.
  sync() {
    if (this.isOpen) return

    const option = this.selectedOption
    const name = option?.value ? option.text : ""
    this.inputTarget.value = name
    this.inputTarget.title = name
  }

  // A press on fully selected text would drop the selection (after click, so
  // open() can't restore it) and typing would land inside the old name.
  keepSelection(event) {
    const { value, selectionStart, selectionEnd } = this.inputTarget
    const allSelected = value !== "" && selectionStart === 0 && selectionEnd === value.length
    if (!allSelected) return

    // The name stays selected after focus moves to a select, such as Type.
    event.preventDefault()
    this.inputTarget.focus()
  }

  // Wired to click. Selecting the name lets typing replace it.
  open() {
    if (this.isOpen) return

    this.typed = false
    this.buildOptions()
    this.popoverTarget.showPopover()
    this.inputTarget.setAttribute("aria-expanded", "true")
    this.inputTarget.select()
    this.filter("")
    this.startTracking()
  }

  input() {
    if (!this.isOpen) {
      const text = this.inputTarget.value
      this.open()
      this.inputTarget.value = text
      this.inputTarget.setSelectionRange(text.length, text.length)
    }
    this.typed = true
    this.filter(this.inputTarget.value)
  }

  navigate(event) {
    if (event.isComposing) return

    switch (event.key) {
      case "ArrowDown":
      case "ArrowUp":
        event.preventDefault()
        if (this.isOpen) this.move(event.key === "ArrowDown" ? 1 : -1)
        else this.open()
        break
      case "Enter":
        // With the list closed, Enter submits the form as in any text field.
        if (!this.isOpen) return
        event.preventDefault()
        if (this.active) this.choose(this.active)
        else if (!this.typed || this.query === "") this.settle()
        break
      case "Tab":
        if (!this.isOpen) return
        if (this.active) this.choose(this.active)
        else this.settle()
        break
      case "Escape":
        // Only closes the list; the next Escape reaches the row and cancels.
        if (!this.isOpen) return
        event.preventDefault()
        event.stopPropagation()
        this.close()
        this.sync()
        this.inputTarget.select()
        break
    }
  }

  // Keep focus in the field when the list is pressed, or blur would close it
  // before the click arrives.
  keepFocus(event) {
    event.preventDefault()
  }

  pick(event) {
    const item = event.target.closest("[role=option]")
    if (item && item.getAttribute("aria-disabled") !== "true") this.choose(item)
  }

  blur() {
    if (this.isOpen) this.settle()
  }

  // Leaving without choosing: an emptied field clears the choice, a name typed
  // out in full counts as choosing it, and anything else reverts.
  settle() {
    const query = this.query
    if (this.typed && query === "") return this.commit("")

    const exact = this.typed ? this.enabledItems.filter((item) => item.searchText === query) : []
    if (exact.length === 1) return this.choose(exact[0])

    this.close()
    this.sync()
  }

  choose(item) {
    this.commit(item.dataset.value)
    if (document.activeElement === this.inputTarget) this.inputTarget.select()
  }

  commit(value) {
    this.close()
    if (this.selectTarget.value === value) return this.sync()

    this.selectTarget.value = value
    this.selectTarget.dispatchEvent(new Event("change", { bubbles: true }))
    this.sync()
  }

  close() {
    if (this.isOpen) this.popoverTarget.hidePopover()
    this.inputTarget.setAttribute("aria-expanded", "false")
    this.highlight(null)
    this.stopTracking()
  }

  buildOptions() {
    this.items = []
    const groups = Array.from(this.selectTarget.querySelectorAll("optgroup")).map((optgroup, index) => {
      const heading = document.createElement("div")
      heading.className = "combobox__group"
      heading.id = `${this.listTarget.id}_group_${index}`
      heading.textContent = optgroup.label

      const group = document.createElement("div")
      group.setAttribute("role", "group")
      group.setAttribute("aria-labelledby", heading.id)
      group.append(heading, ...Array.from(optgroup.children, (option) => this.buildItem(option)))
      return group
    })
    this.listTarget.replaceChildren(...groups)
  }

  buildItem(option) {
    const item = document.createElement("div")
    item.className = "combobox__option"
    item.id = `${this.listTarget.id}_option_${option.value}`
    item.setAttribute("role", "option")
    item.setAttribute("aria-selected", String(option.selected))
    if (option.disabled) item.setAttribute("aria-disabled", "true")
    item.dataset.value = option.value
    item.textContent = option.text
    item.searchText = this.normalize(option.text)
    this.items.push(item)
    return item
  }

  // Every word typed must appear somewhere in the name, in any order.
  filter(text) {
    const query = this.normalize(text)
    const words = query.split(" ")
    for (const item of this.items) {
      item.hidden = !words.every((word) => item.searchText.includes(word))
    }
    for (const group of this.listTarget.children) {
      group.hidden = !group.querySelector("[role=option]:not([hidden])")
    }
    this.emptyTarget.textContent = this.items.some((item) => !item.hidden) ? "" : "No matching accounts"

    this.popoverTarget.scrollTop = 0
    this.place()
    // An emptied field highlights nothing, so Enter and Tab clear the choice
    // (settle) instead of picking the current account again.
    if (query !== "") this.highlight(this.bestMatch(query))
    else this.highlight(this.typed ? null : this.currentItem)
  }

  // The list keeps its grouped order, so the likeliest match may not be first.
  bestMatch(query) {
    const items = this.enabledItems
    return items.find((item) => item.searchText === query) ||
      items.find((item) => item.searchText.startsWith(query)) ||
      items.find((item) => item.searchText.includes(` ${query}`)) ||
      items[0]
  }

  move(step) {
    const items = this.enabledItems
    if (items.length === 0) return

    const index = items.indexOf(this.active)
    const next = index === -1 ? (step > 0 ? 0 : items.length - 1) : (index + step + items.length) % items.length
    this.highlight(items[next])
  }

  highlight(item) {
    this.active?.classList.remove("combobox__option--active")
    this.active = item || null
    if (!this.active) return this.inputTarget.removeAttribute("aria-activedescendant")

    this.active.classList.add("combobox__option--active")
    this.inputTarget.setAttribute("aria-activedescendant", this.active.id)
    this.reveal(this.active)
  }

  // scrollIntoView could scroll the page as well; only the list should move.
  reveal(item) {
    const popover = this.popoverTarget
    const box = popover.getBoundingClientRect()
    const { top, bottom } = item.getBoundingClientRect()
    // The group headings stick to the top and would cover the item.
    const heading = item.parentElement.firstElementChild.offsetHeight
    if (top < box.top + heading) popover.scrollTop -= box.top + heading - top
    else if (bottom > box.bottom) popover.scrollTop += bottom - box.bottom + this.constructor.OFFSET
  }

  // Under the field, or above it when there is more room there. Runs in the
  // same task as showPopover(), so the list never paints anywhere else. The
  // visual viewport leaves out a phone's on-screen keyboard.
  place() {
    const { OFFSET, MAX_HEIGHT, MIN_HEIGHT } = this.constructor
    const popover = this.popoverTarget
    const field = this.inputTarget.getBoundingClientRect()
    const viewportTop = window.visualViewport?.offsetTop ?? 0
    const viewportBottom = viewportTop + (window.visualViewport?.height ?? window.innerHeight)

    popover.style.minWidth = `${field.width}px`
    const borders = popover.offsetHeight - popover.clientHeight
    const wanted = Math.min(MAX_HEIGHT, popover.scrollHeight + borders)
    const below = viewportBottom - field.bottom - 2 * OFFSET
    const above = field.top - viewportTop - 2 * OFFSET
    const flip = wanted > below && above > below
    const maxHeight = Math.max(MIN_HEIGHT, Math.min(MAX_HEIGHT, flip ? above : below))
    popover.style.maxHeight = `${maxHeight}px`

    const { width, height } = popover.getBoundingClientRect()
    const rightmost = document.documentElement.clientWidth - width - OFFSET
    popover.style.top = `${flip ? field.top - OFFSET - height : field.bottom + OFFSET}px`
    popover.style.left = `${Math.max(OFFSET, Math.min(field.left, rightmost))}px`
  }

  startTracking() {
    window.addEventListener("scroll", this.placeOnScroll, { capture: true, passive: true })
    window.addEventListener("resize", this.place, { passive: true })
    window.visualViewport?.addEventListener("resize", this.place, { passive: true })
  }

  stopTracking() {
    window.removeEventListener("scroll", this.placeOnScroll, { capture: true })
    window.removeEventListener("resize", this.place)
    window.visualViewport?.removeEventListener("resize", this.place)
  }

  // Case, accents, and repeated spaces don't matter when matching.
  normalize(text) {
    return text.normalize("NFD").replace(/\p{Diacritic}/gu, "").toLowerCase().trim().replace(/\s+/g, " ")
  }

  get isOpen() {
    return this.popoverTarget.matches(":popover-open")
  }

  get query() {
    return this.normalize(this.inputTarget.value)
  }

  get selectedOption() {
    return this.selectTarget.options[this.selectTarget.selectedIndex]
  }

  get currentItem() {
    return this.items.find((item) => item.dataset.value === this.selectTarget.value)
  }

  get enabledItems() {
    return this.items.filter((item) => !item.hidden && item.getAttribute("aria-disabled") !== "true")
  }
}
