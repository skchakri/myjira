import { Controller } from "@hotwired/stimulus"

// Copies the source target, or the button's own data-clipboard-text-param, and says so on the button.
export default class extends Controller {
  static targets = ["source", "button"]

  async copy(event) {
    const text = event?.params?.text || this.sourceTarget.innerText
    this.say(await this.write(text) ? "Copied" : "Copy failed")
  }

  disconnect() { clearTimeout(this.timer) }

  // navigator.clipboard only exists on https and localhost. A phone on the LAN needs the old way.
  async write(text) {
    try {
      if (navigator.clipboard) { await navigator.clipboard.writeText(text); return true }
    } catch { /* fall through to the old way */ }
    const focused = document.activeElement
    const area = Object.assign(document.createElement("textarea"), { value: text, readOnly: true })
    area.style.cssText = "position:fixed;opacity:0"
    document.body.append(area)
    area.select()
    const copied = document.execCommand("copy")
    area.remove()
    focused?.focus()
    return copied
  }

  say(word) {
    if (!this.hasButtonTarget) return
    const button = this.buttonTarget
    this.label ??= button.innerHTML
    button.textContent = word
    clearTimeout(this.timer)
    this.timer = setTimeout(() => { button.innerHTML = this.label; this.label = null }, 1500)
  }
}
