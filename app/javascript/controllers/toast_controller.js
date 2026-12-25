import { Controller } from "@hotwired/stimulus"

// A flash message in the layout. With an "after" value it leaves by itself (the clock
// stops while the pointer or focus is on it); without one it waits to be closed.
// The text is put back a moment after connecting because screen readers only announce
// a live region whose content changes once it is on the page. requestAnimationFrame
// also holds the clock while the tab is in the background, so no message is missed.
export default class extends Controller {
  static targets = ["message"]
  static values = { after: Number }

  connect() {
    const text = this.messageTarget.textContent
    this.messageTarget.textContent = ""
    this.frame = requestAnimationFrame(() => {
      this.frame = requestAnimationFrame(() => {
        this.messageTarget.textContent = text
        this.resume()
      })
    })
  }

  disconnect() {
    cancelAnimationFrame(this.frame)
    this.pause()
  }

  pause() { clearTimeout(this.timer) }

  resume() {
    this.pause()
    if (this.afterValue) this.timer = setTimeout(() => this.dismiss(), this.afterValue)
  }

  dismiss() { this.element.remove() }
}
