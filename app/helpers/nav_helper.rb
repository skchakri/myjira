# The page shell: document title, sidebar rows, page headers and a project's section tabs.
module NavHelper
  APP_NAME = "myjira".freeze
  NAV_TONES = {
    quiet: "text-[color:var(--color-ink-faint)]", fail: "text-[color:var(--color-fail-ink)]",
    pass: "text-[color:var(--color-pass-ink)]", amber: "text-[color:var(--color-amber-ink)]"
  }.freeze

  # "Inbox · myjira". Views may set the full form themselves; the app name is added only when missing.
  def page_title
    title = content_for(:title)
    return APP_NAME if title.blank? || title == APP_NAME
    return title if title.end_with?(" · #{APP_NAME}")
    safe_join([title, APP_NAME], " · ")
  end

  # One sidebar row: icon, label and, when there is something to count, the number.
  #   status: [dot class, spoken label] puts a dot on the icon's corner, for rows that have a state
  #   count:  { n:, tone:, id: } with tone one of NAV_TONES
  def nav_row(label, path, icon:, active: false, status: nil, count: nil, **options)
    current = (current_page?(path) ? "page" : "true") if active
    link_to path, class: class_names("clink", "clink-active": active), "aria-current": current, **options do
      safe_join([nav_icon(icon, status), tag.span(label, class: "truncate"), (nav_count(**count) if count && count[:n].to_i.positive?)].compact)
    end
  end

  # Page header: breadcrumb, the page's one <h1>, a line about it, small print, and the actions (the block).
  #   page_header "Rollout plan", crumbs: [["Projects", projects_path], "rollout-plan"] do … end
  # A crumb is [label, path]; a plain string is where you are.
  def page_header(title, crumbs: [], sub: nil, meta: nil, &actions)
    tag.header(class: "page-head") do
      safe_join([
        tag.div(safe_join([
          breadcrumb(crumbs),
          tag.h1(title, class: "page-title"),
          (tag.p(sub, class: "page-sub") if sub.present?),
          (tag.div(meta, class: "page-meta") if meta.present?)
        ].compact)),
        (tag.div(capture(&actions), class: "page-actions") if actions)
      ].compact)
    end
  end

  def breadcrumb(crumbs)
    return if crumbs.blank?
    items = crumbs.map { |label, path| path ? link_to(label, path) : tag.span(label, "aria-current": "page") }
    tag.nav(safe_join(items, tag.span("/", "aria-hidden": "true")), class: "crumbs", "aria-label": "Breadcrumb")
  end

  # The crumbs every page inside a project starts with; add the page's own after them.
  # They also tint the page in the project's colour, like the project's section pages.
  def project_crumbs(project, *rest)
    tint_page(project)
    [["Projects", projects_path], [project.name, board_path(project)], *rest]
  end

  # A project's sections in tab order: [key, label, path].
  def project_sections(project)
    [
      [:board, "Board", board_path(project)],
      [:overview, "Overview", client_path(project.slug)],
      [:tasks, "Tasks", project_path(project)],
      [:documents, "Documents", project_documents_path(project)],
      [:test_plans, "Test plans", project_test_plans_path(project)],
      [:sessions, "Sessions", project_conversations_path(project)],
      [:relay, "Relay", project_browser_tasks_path(project)],
      [:follow_ups, "Follow-ups", project_follow_up_tasks_path(project)],
      [:playbooks, "Playbooks", project_playbooks_path(project)],
      [:changelog, "What's New", project_changelog_path(project)]
    ]
  end

  # The same header and tabs on every section page of a project, so moving between them
  # never moves the header. section is a key of project_sections.
  def project_header(project, section, sub: nil, &actions)
    tint_page(project)
    here = project_sections(project).assoc(section)[1]
    title = safe_join([
      project.name, tag.span(" · #{here}", class: "sr-only"),
      (tag.span("Archived", class: "pill pill-quiet ml-2 align-middle") if project.archived?)
    ].compact)
    safe_join([
      page_header(title, crumbs: [["Projects", projects_path], project.slug], meta: render("projects/repo_path", project: project), &actions),
      project_tabs(project, section),
      (tag.p(sub, class: "page-sub mb-4") if sub.present?)
    ].compact)
  end

  def project_tabs(project, section)
    tag.nav(class: "tabs", "aria-label": "#{project.name} sections") do
      safe_join(project_sections(project).map do |key, label, path|
        link_to label, path, class: "tab", "aria-current": ("page" if key == section)
      end)
    end
  end

  private

  def tint_page(project)
    content_for(:page_bg, project_page_bg(project), flush: true)
  end

  def nav_icon(name, status)
    dot = tag.span(class: "dot #{status[0]}", role: "img", "aria-label": status[1], title: status[1]) if status
    tag.span(safe_join([icon(name, size: 17), dot].compact), class: "clink-ico")
  end

  def nav_count(n:, tone: :quiet, id: nil)
    tag.span(n, id: id, class: "clink-n #{NAV_TONES.fetch(tone)}")
  end
end
