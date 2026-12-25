import { Controller } from "@hotwired/stimulus"

// A Work Queue message leaves by itself, unless it is an error or carries a command to copy.
// A "Copy command" button outside a message uses the same controller, and always stays.
export default class extends Controller {
  connect() {
    if (this.element.matches(".toast:not(.toast-error):not(:has([data-text]))")) this.timer = setTimeout(() => this.dismiss(), 4500)
  }

  disconnect() { clearTimeout(this.timer) }

  async copy(event) {
    const text = event.currentTarget.dataset.text
    try {
      await navigator.clipboard.writeText(text)
      event.currentTarget.textContent = "Copied"
    } catch (_) {
      event.currentTarget.textContent = "Select and copy"
    }
  }

  dismiss() { this.element.remove() }
}
