// The board, task, review and projects pages update themselves when an agent changes something: Turbo
// fetches the page again and morphs it in place. That must never take away what the person is in the middle of:
//   a field they changed            stays until its form has been sent
//   an open dialog, drawer or menu  stays as it is (each closes itself once its own form went through)
//   a section they (un)folded       stays that way, unless the server has changed its mind about it
//   a message that just appeared    stays until it leaves by itself
const FIELD = "input, select, textarea"
const OPEN = "dialog[open], .overlay:not(.hidden), details:is(.pop, .wq-merge, .wq-copy)[open]"
const changed = new WeakSet() // fields
const folds = new WeakMap() // <details> => open or not in the HTML the server last sent

const noteFolds = (root) => root.querySelectorAll("details").forEach((d) => folds.set(d, d.open))
noteFolds(document)
document.addEventListener("turbo:before-render", ({ detail }) => noteFolds(detail.newBody))

function noteChange({ target }) {
  if (!target.matches?.(FIELD)) return
  // Picking one radio button changes the others with it.
  const together = target.type === "radio" && target.form
    ? [...target.form.elements].filter((f) => f.name === target.name)
    : [target]
  together.forEach((f) => changed.add(f))
}
document.addEventListener("input", noteChange, true)
document.addEventListener("change", noteChange, true)

const release = (form) => [...form.elements].forEach((f) => changed.delete(f))
document.addEventListener("reset", ({ target }) => release(target), true)
document.addEventListener("turbo:submit-end", ({ target, detail }) => {
  if (detail.fetchResponse) release(target) // without a response (offline) the text is still theirs
})

const inUse = (el) =>
  changed.has(el) || el.matches(OPEN) ||
  (el.matches(".overlay") && [...el.querySelectorAll(FIELD)].some((f) => changed.has(f)))

document.addEventListener("turbo:before-morph-element", (event) => {
  const el = event.target
  const next = event.detail.newElement // missing when the new page no longer has this element
  if (next ? inUse(el) : el.matches(`${OPEN}, .toast`)) return event.preventDefault()

  if (el.tagName === "DETAILS" && next?.tagName === "DETAILS") {
    const server = next.open
    if (!folds.has(el) || folds.get(el) === server) next.open = el.open
    folds.set(el, server)
  }
})
