import { Turbo } from "@hotwired/turbo-rails"

// In-page replacement for the browser's confirm(). Turbo calls it for every
// data-turbo-confirm, so views keep using that attribute. The text up to the first
// "?" becomes the heading and the rest the explanation. Optional, on the button or its form:
//   data-confirm-label="Delete document"   the action button (default: the text of the pressed button)
//   data-confirm-cancel="Keep ticket"      the way out (default: Cancel)
//   data-confirm-tone="danger" | "normal"  default: danger for DELETE forms, otherwise normal
Turbo.config.forms.confirm = (message, form, submitter) => {
  const option = (name) => submitter?.dataset[name] ?? form?.dataset[name]
  const method = form?.querySelector("input[name='_method']")?.value || form?.method || ""
  const danger = (option("confirmTone") ?? (method.toLowerCase() === "delete" ? "danger" : "normal")) === "danger"
  const [, heading, detail] = message.trim().match(/^([^?]*\?)\s*([\s\S]*)$/) || [null, message, ""]

  const dialog = document.createElement("dialog")
  dialog.className = "cdialog"
  dialog.setAttribute("role", "alertdialog")
  dialog.setAttribute("aria-labelledby", "cdialog_title")
  dialog.setAttribute("aria-describedby", "cdialog_detail")
  dialog.innerHTML = `
    <h2 class="cdialog-t" id="cdialog_title"></h2>
    <p class="cdialog-b" id="cdialog_detail"></p>
    <div class="cdialog-a">
      <button type="button" class="btn btn-secondary" data-cancel></button>
      <button type="button" class="btn ${danger ? "btn-danger-solid" : "btn-primary"}" data-ok></button>
    </div>`
  const cancel = dialog.querySelector("[data-cancel]")
  const ok = dialog.querySelector("[data-ok]")
  dialog.querySelector(".cdialog-t").textContent = heading
  dialog.querySelector(".cdialog-b").textContent = detail
  cancel.textContent = option("confirmCancel") || "Cancel"
  ok.textContent = option("confirmLabel") || submitter?.textContent?.trim() || submitter?.value || "Continue"

  return new Promise((resolve) => {
    const abandon = () => dialog.close()
    cancel.addEventListener("click", abandon)
    ok.addEventListener("click", () => dialog.close("ok"))
    dialog.addEventListener("click", (e) => {
      const box = dialog.getBoundingClientRect()
      const inside = e.clientX >= box.left && e.clientX <= box.right && e.clientY >= box.top && e.clientY <= box.bottom
      if (e.target === dialog && !inside) abandon()
    })
    dialog.addEventListener("close", () => {
      document.removeEventListener("turbo:before-cache", abandon)
      dialog.remove()
      resolve(dialog.returnValue === "ok")
    })
    document.addEventListener("turbo:before-cache", abandon)
    document.body.append(dialog)
    dialog.showModal()
    // Escape and a stray Enter must both be safe when the action destroys something.
    ;(danger ? cancel : ok).focus()
  })
}
