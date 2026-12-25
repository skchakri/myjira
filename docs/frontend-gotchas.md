# Frontend gotchas

## Tailwind v4 build

Config is CSS-based in `app/assets/tailwind/application.css`; the output `app/assets/builds/tailwind.css` is gitignored. The container entrypoint runs `tailwindcss:watch` in the background and it can die silently; then new classes (arbitrary values, `sm:` variants, `line-clamp-*`) no-op and layouts collapse. Rebuild with `docker exec pyr-myjira bin/rails tailwindcss:build` and refresh (Propshaft recomputes digests per request in development). v4 escapes brackets in the build (`.w-\[480px\]`), so escape them when grepping.

- Tailwind only compiles classes it finds as literal tokens in scanned source. Classes that appear only in Stimulus JS strings (`innerHTML`, `classList.add`) are not compiled. In JS-generated HTML use inline `style="...var(--color-...)"` for colours and only layout utilities that also appear in an `.erb`.
- Unlayered custom CSS (e.g. `.hair-all`) outranks `@layer utilities`, so a utility like `border-dashed` will not override it. Give the element its own full border utilities instead.

## Theme tokens and dark mode

Everything styles through `--color-*` tokens in the `@theme` block; dark mode redefines them under `html[data-theme="dark"]`. The preference (`light|dark|auto`) is in `localStorage["myjira-theme"]`; an inline head script in `application.html.erb` sets `data-theme` before first paint, and `theme_controller.js` drives the toggle. A dark-only layer remaps views that still use raw `bg-white`/`slate-*`.

Server-computed inline colour washes mixed toward white stay light in dark mode (light-on-light text). Emit the raw accent as a CSS custom property and mix against a themed token instead, e.g. `color-mix(in srgb, var(--card-accent) 10%, var(--color-paper-raised))` (see `.conv-card-tinted` and `project_card_bg` / `project_page_bg` in `ui_helper.rb`).

## Lazy turbo frames

A `turbo_frame_tag` with `loading: "lazy"` and `class: "contents"` never loads: `display: contents` has a 0x0 box, so the IntersectionObserver never fires (an empty lazy frame is 0x0 too). Eager frames are fine with `contents`. Render cheap content inline, or drive the load from the `<details>` `toggle` event with Stimulus.

## Pages that update themselves

The board, task, review and projects pages call `turbo_refreshes_with method: :morph, scroll: :preserve`: when an agent changes something, Turbo fetches the page again and morphs it. `app/javascript/live_refresh.js` keeps what the person is in the middle of: changed fields until their form is sent, open dialogs and menus, folded sections, messages. Three rules follow from it:

- A dialog closes itself once its form went through (`turbo:submit-end->modal#sent`, `item-form#sent`); the refresh will not do it.
- Turbo ignores a refresh broadcast in the tab that caused it. An action must send that tab back to its page (`redirect_back_or_to`); `head :no_content` plus a broadcast leaves it showing the old state.
- State that a controller writes into the page (`aria-pressed`, `inert`, filtered rows) is reset by the morph. Put it back with `turbo:morph@document->controller#method`, or keep it on `<html>`.

Rails keeps only the last `after_*_commit` that names the same method, so declare `after_commit :x, on: [:update, :destroy]` once instead of two separate lines.

## Times and days

The server runs in UTC; the person reading does not. Print times with `format_time`, `clock` or `ago`, which use the zone the calendar sync reports, and never call `strftime` on a stored time in a view. For "today", "tomorrow" or "overdue" use `CalendarJob.today`: `Time.zone.today` is already tomorrow in the evening. A cron without a zone is on that same clock (`CalendarJob.parse_cron`); `cron_humanize` puts it in words. Daily spend and autopilot caps still count UTC days.

## UI building blocks

Use these instead of repeating utility strings. The CSS is the last part of `application.css` (`@layer components`, so a utility on the same element still wins).

| Need | Use |
|---|---|
| Page title, breadcrumbs, actions | `page_header "Title", crumbs: [["Projects", projects_path], "new"], sub: "One line" do … end`. One `h1` per page, one `btn-primary`. |
| Any section page of a project | `project_header @project, :documents do … end` adds the tabs and the project's background tint. Deeper pages use `page_header` with `project_crumbs(@project, …)`. |
| Buttons | `btn` with `btn-primary`, `btn-secondary`, `btn-quiet`, `btn-danger`; `btn-sm`; `btn-icon` (needs an `aria-label`). |
| Icons | `icon("trash")`, `icon_text("plus", "New plan")`. Decorative unless given `label:`. Never emoji or arrows in labels. |
| Nothing to show | `empty_state "No runs yet", "What to do about it.", icon: "play"` |
| Headline numbers | `stat_strip [["Runs", 12], ["Failed", 2, :fail]]`. Zero is never coloured. |
| Forms | Button and field names come from `config/locales/en.yml`: `f.submit` says "Create follow-up" or "Save changes". `render "shared/form_errors", record: r` on top, `render "shared/field", form: f, attribute: :name, hint: "…"` per field (label, hint and error tied to the control). |
| Are you sure? | `data: { turbo_confirm: "Delete X? This can't be undone.", confirm_label: "Delete" }`. `confirm_dialog.js` shows it in the page; never `confirm()` or `window.open`. |
| Menu | `<details class="pop"><summary>…</summary><div class="pop-panel">…</div></details>`. `popovers.js` closes it; on a phone it is a bottom sheet. |
| Dialog | `.overlay > .modal[role=dialog] > .modal-h`, with the `modal` controller when it arrives in a turbo-frame. |
| Message after an action | `notice:` leaves by itself, `alert:` stays until dismissed. |
| Messages from a page's own script or stream | Put their container in `content_for :live_toasts` and use the `.toast` classes, so they share one stack with flash messages. |
| Markdown in a list or search result | `preview(text)`: plain words, cut to length. `markdown(text)` is for the full thing. |
| Table | `table-wrap` around it; `stack-table` plus `data-label` on the cells turns rows into cards on a phone. |
| List row | `tap-row` on the row and `tap-link` on its title link make the whole row tappable on touch screens. |
