import { Controller } from "@hotwired/stimulus"

const root = document.documentElement

// The global sidebar.
// From 1024px up: expanded = in the layout; collapsed = a slim rail, with the full
// sidebar sliding over the content while the pointer is on the rail's edge. State is
// remembered per page section in localStorage; a page can default to collapsed
// (data-sidebar-default-value).
// Below 1024px: an off-canvas drawer opened from the top bar. It is modal (the page
// behind it is inert) and is never remembered as open.
// "[" toggles whichever applies; Escape closes the drawer or a peeking sidebar.
export default class extends Controller {
  static targets = ["aside", "toggle", "menu", "pane"]
  static values = { default: String, page: String }

  connect() {
    this.narrow = window.matchMedia("(max-width: 1023.98px)")
    this.widthHandler = () => { this.closeDrawer({ refocus: false }); this.sync() }
    // A live refresh of the page is a visit too ("replace"); only going somewhere closes the drawer.
    this.leaveHandler = ({ detail }) => { if (detail?.action !== "replace") this.closeDrawer({ refocus: false }) }
    this.keyHandler = (e) => this.onKey(e)
    this.narrow.addEventListener("change", this.widthHandler)
    document.addEventListener("turbo:visit", this.leaveHandler)
    document.addEventListener("turbo:before-cache", this.leaveHandler)
    document.addEventListener("keydown", this.keyHandler)
    root.classList.remove("sb-open")
    this.apply(this.stored() || this.defaultValue || "expanded", false)
  }

  disconnect() {
    this.narrow.removeEventListener("change", this.widthHandler)
    document.removeEventListener("turbo:visit", this.leaveHandler)
    document.removeEventListener("turbo:before-cache", this.leaveHandler)
    document.removeEventListener("keydown", this.keyHandler)
    root.classList.remove("sb-open", "sb-peek")
  }

  storageKey() { return `myjira-sidebar:${this.pageValue || "default"}` }

  stored() {
    try { return localStorage.getItem(this.storageKey()) } catch (_) { return null }
  }

  save(state) {
    try { localStorage.setItem(this.storageKey(), state) } catch (_) {}
  }

  get collapsed() { return root.classList.contains("sb-collapsed") }
  get drawerOpen() { return root.classList.contains("sb-open") }
  get peeking() { return root.classList.contains("sb-peek") }

  apply(state, persist = true) {
    root.classList.toggle("sb-collapsed", state === "collapsed")
    root.classList.remove("sb-peek")
    this.sync()
    if (persist) this.save(state)
  }

  // Keep inert, labels and aria-expanded in step with whichever mode is on screen.
  sync() {
    const narrow = this.narrow.matches
    const shown = narrow ? this.drawerOpen : !this.collapsed
    this.asideTarget.inert = !shown && !(this.peeking && !narrow)
    this.paneTargets.forEach((pane) => { pane.inert = this.drawerOpen })
    this.menuTargets.forEach((b) => b.setAttribute("aria-expanded", String(this.drawerOpen)))
    const label = narrow ? "Close menu" : shown ? "Collapse sidebar ([)" : "Expand sidebar ([)"
    this.toggleTargets.forEach((b) => {
      b.setAttribute("aria-expanded", String(shown))
      b.setAttribute("aria-label", label)
      b.title = label
    })
  }

  toggle(event) {
    if (this.narrow.matches) return this.drawerOpen ? this.closeDrawer() : this.openDrawer()
    const next = this.collapsed ? "expanded" : "collapsed"
    this.apply(next)
    const visible = this.toggleTargets.find((b) => !!b.closest(".sb-rail") === (next === "collapsed"))
    if (event?.type !== "click" || !visible?.contains(document.activeElement)) visible?.focus()
  }

  openDrawer() {
    if (!this.narrow.matches || this.drawerOpen) return
    root.classList.add("sb-open")
    this.sync()
    this.toggleTargets.find((b) => this.asideTarget.contains(b))?.focus()
  }

  closeDrawer({ refocus = true } = {}) {
    if (!this.drawerOpen) return
    root.classList.remove("sb-open")
    this.sync()
    if (refocus && this.hasMenuTarget) this.menuTarget.focus()
  }

  peek() {
    if (!this.collapsed || this.narrow.matches) return
    root.classList.add("sb-peek")
    this.sync()
  }

  unpeek() {
    if (!this.peeking) return
    root.classList.remove("sb-peek")
    this.sync()
  }

  // The project filter (⌘K / Ctrl K) is about to take focus: make sure it is on screen.
  reveal() {
    if (this.narrow.matches) this.openDrawer()
    else this.peek()
  }

  // A click inside the peeking sidebar pins it open again.
  pin(event) {
    if (!this.collapsed || !this.peeking) return
    if (event.target.closest("[data-sidebar-target='toggle']")) return
    this.apply("expanded")
  }

  onKey(e) {
    if (document.querySelector("dialog[open]")) return
    if (e.key === "Escape") {
      if (this.drawerOpen) this.closeDrawer()
      else this.unpeek()
      return
    }
    if (e.key !== "[" || e.metaKey || e.ctrlKey || e.altKey) return
    const t = e.target
    if (["INPUT", "TEXTAREA", "SELECT"].includes(t.tagName) || t.isContentEditable) return
    e.preventDefault()
    this.toggle(e)
  }
}
