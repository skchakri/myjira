// Popover menus are <details class="pop"> holding a .pop-panel (the Work Queue's have their own names).
// Clicking elsewhere or pressing Escape closes them, a panel that would run off the screen is nudged back
// in, and an [autofocus] field gets focus.
const POP = "details:is(.pop, .wq-merge, .wq-copy)"
const PANEL = ".pop-panel, .wq-merge-panel, .wq-copy-menu"
const EDGE = 8
const openPops = () => document.querySelectorAll(`${POP}[open]`)

function place(panel) {
  panel.style.translate = ""
  if (getComputedStyle(panel).position === "fixed") return // a bottom sheet on phones
  const box = panel.getBoundingClientRect()
  const left = (document.getElementById("main")?.getBoundingClientRect().left || 0) + EDGE
  const right = document.documentElement.clientWidth - EDGE
  const shift = box.left < left ? left - box.left : Math.min(0, right - box.right)
  if (shift) panel.style.translate = `${Math.round(shift)}px 0`
}

document.addEventListener("toggle", ({ target: pop }) => {
  const panel = pop.open && pop.matches?.(POP) && pop.querySelector(PANEL)
  if (!panel) return
  openPops().forEach((other) => { if (!other.contains(pop)) other.open = false })
  place(panel)
  panel.querySelector("[autofocus]")?.focus({ preventScroll: true })
}, true)

document.addEventListener("click", ({ target }) => {
  if (target.closest?.("dialog")) return
  openPops().forEach((pop) => { if (!pop.contains(target)) pop.open = false })
})

document.addEventListener("keydown", (event) => {
  if (event.key !== "Escape" || document.querySelector("dialog[open]")) return
  openPops().forEach((pop) => {
    const hadFocus = pop.contains(document.activeElement)
    pop.open = false
    if (hadFocus) pop.querySelector("summary").focus()
  })
})

// A menu that holds a form is done once that form went through.
document.addEventListener("turbo:submit-end", ({ target, detail }) => {
  if (detail.success) target.closest?.(`${POP}[open]`)?.removeAttribute("open")
})

document.addEventListener("turbo:before-cache", () => openPops().forEach((pop) => { pop.open = false }))
