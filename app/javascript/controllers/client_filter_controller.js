import { Controller } from "@hotwired/stimulus"

// Live-filter the client list in the sidebar.
// Cmd/Ctrl-K focuses the input from anywhere on the page; the "open" event first asks
// the sidebar to show itself, since it may be collapsed or a closed drawer.
export default class extends Controller {
  static targets = ["input", "row", "empty", "count", "cathead", "hint"]

  connect() {
    this._onKey = (e) => {
      if ((e.metaKey || e.ctrlKey) && e.key.toLowerCase() === "k") {
        e.preventDefault()
        this.dispatch("open")
        // The filter lives inside the sidebar's "More" group; open it first.
        this.inputTarget.closest("details")?.setAttribute("open", "")
        this.inputTarget.focus()
        this.inputTarget.select()
      }
    }
    document.addEventListener("keydown", this._onKey)
    this.sync()
  }

  // On load, and again after a live refresh has put the server's list back.
  sync() {
    if (this.hasHintTarget && !/mac|iphone|ipad/i.test(navigator.platform)) this.hintTarget.textContent = "Ctrl K"
    this.filter()
  }

  disconnect() {
    document.removeEventListener("keydown", this._onKey)
  }

  filter() {
    const q = (this.inputTarget.value || "").trim().toLowerCase()
    let shown = 0
    for (const row of this.rowTargets) {
      const hay = (row.dataset.hay || "").toLowerCase()
      const match = !q || hay.includes(q)
      row.dataset.hidden = match ? "false" : "true"
      if (match) shown += 1
    }
    // Hide a category header when every project under it is filtered out.
    for (const head of this.catheadTargets) {
      let el = head.nextElementSibling
      let anyShown = false
      while (el && !this.catheadTargets.includes(el)) {
        if (el.dataset.hidden === "false") { anyShown = true; break }
        el = el.nextElementSibling
      }
      head.hidden = !anyShown
    }
    if (this.hasEmptyTarget) this.emptyTarget.hidden = shown !== 0
    if (this.hasCountTarget) this.countTarget.textContent = String(shown)
  }

  clear(e) {
    if (e.key === "Escape") {
      // The first Escape only clears the text; it must not also close the drawer around it.
      if (this.inputTarget.value) e.stopPropagation()
      this.inputTarget.value = ""
      this.filter()
      this.inputTarget.blur()
    }
  }
}
