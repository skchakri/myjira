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
