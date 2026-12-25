module UiHelper
  STATUS_CLASS = {
    # task statuses
    "open"             => "pill-quiet",
    "in_progress"      => "pill-accent",
    "implemented"      => "pill-accent",
    "ready_for_test"   => "pill-accent",
    "testing"          => "pill-accent",
    "done"             => "pill-pass",
    "blocked"          => "pill-block",
    # plan statuses
    "draft"            => "pill-quiet",
    "active"           => "pill-accent",
    "archived"         => "pill-quiet",
    # run statuses
    "running"          => "pill-accent",
    "passed"           => "pill-pass",
    "failed"           => "pill-fail",
    "partial"          => "pill-block",
    "aborted"          => "pill-quiet",
    # result statuses
    "pending"          => "pill-quiet",
    "pass"             => "pill-pass",
    "fail"             => "pill-fail",
    "skipped"          => "pill-skip",
    # follow-up statuses
    "resolved"         => "pill-pass",
    "wontfix"          => "pill-quiet",
    # browser relay statuses (in_progress / done / failed already mapped above)
    "queued"           => "pill-quiet",
    "dispatched"       => "pill-accent",
    "needs_input"      => "pill-block",
    "responded"        => "pill-pass",
    "cancelled"        => "pill-quiet",
    # session-launch statuses (pending / failed already mapped above)
    "launching"        => "pill-accent",
    "launched"         => "pill-pass",
    "canceled"         => "pill-quiet",
    # mcp server / install statuses (pending / failed / canceled already mapped)
    "connected"        => "pill-pass",
    "installing"       => "pill-accent",
    "installed"        => "pill-pass"
  }.freeze

  SEVERITY_CLASS = {
    "low"      => "pill-quiet",
    "medium"   => "pill-accent",
    "high"     => "pill-block",
    "critical" => "pill-fail"
  }.freeze

  def status_pill(value)
    klass = STATUS_CLASS[value.to_s] || "pill-quiet"
    content_tag :span, value.to_s.tr("_", " "), class: "pill #{klass}"
  end

  # --- Project Board ---------------------------------------------------------
  BOARD_STATE_CLASS = {
    "pending" => "pill-quiet", "planned" => "pill-accent", "in_progress" => "pill-accent",
    "waiting" => "pill-block", "hold" => "pill-skip", "in_review" => "pill-pass",
    "failed" => "pill-fail", "done" => "pill-pass"
  }.freeze

  ITEM_TYPE_CLASS = {
    "task" => "pill-quiet", "feature" => "pill-accent", "issue" => "pill-fail", "ask" => "pill-block"
  }.freeze

  AGENT_ROLE_LABELS = {
    "engineering" => "Engineering", "debugger" => "Debugger",
    "answer_only" => "Answer", "unassigned" => "—"
  }.freeze

  def board_state_pill(state)
    klass = BOARD_STATE_CLASS[state.to_s] || "pill-quiet"
    label = Task::BOARD_STATE_LABELS[state.to_s] || state.to_s.tr("_", " ")
    live = state.to_s == "in_progress"
    content_tag :span, class: "pill #{klass}" do
      (live ? content_tag(:span, "", class: "live-dot", style: "width:6px;height:6px") : "".html_safe) + label
    end
  end

  ITEM_TYPE_ICON = { "task" => "check-square", "feature" => "star", "issue" => "bug", "ask" => "help" }.freeze

  def item_type_chip(item_type)
    klass = ITEM_TYPE_CLASS[item_type.to_s] || "pill-quiet"
    tag.span(icon_text(ITEM_TYPE_ICON[item_type.to_s] || "check-square", item_type, size: 12), class: "pill #{klass}")
  end

  def agent_role_label(role)
    AGENT_ROLE_LABELS[role.to_s] || role.to_s.tr("_", " ")
  end

  # Pill for the Tests column from the latest run's status (nil → not run yet).
  def test_run_chip(run)
    return content_tag(:span, "—", class: "text-[color:var(--color-ink-faint)]") if run.nil?
    status_pill(run.status)
  end

  def severity_pill(value)
    klass = SEVERITY_CLASS[value.to_s] || "pill-quiet"
    content_tag :span, value.to_s, class: "pill #{klass}"
  end

  # Icon for a session highlight bullet ({ "kind" => ... } from Conversation).
  HIGHLIGHT_ICON = {
    "commit" => "check", "edit" => "pencil", "test" => "flask",
    "run" => "terminal", "task" => "list-checks", "web" => "external"
  }.freeze
  def highlight_icon(kind, size: 13)
    icon(HIGHLIGHT_ICON[kind.to_s] || "chevron-right", size: size)
  end

  # Pill colour for a pull-request state badge (drafts read as quiet).
  def pr_pill_class(state, draft = false)
    return "pill-quiet" if draft
    case state.to_s
    when "open"   then "pill-pass"
    when "merged" then "pill-accent"
    when "closed" then "pill-fail"
    else "pill-quiet"
    end
  end

  # Empty state: what is missing, why, and the one thing to do next (the block).
  def empty_state(title, body = nil, icon: nil, compact: false, &action)
    tag.div(class: class_names("empty", "!py-6": compact)) do
      safe_join([
        (tag.span(icon(icon, size: 20), class: "empty-ico") if icon),
        tag.p(title, class: "empty-t"),
        (tag.div(body, class: "empty-b") if body.present?),
        (tag.div(capture(&action), class: "mt-3 flex flex-wrap justify-center gap-2") if action)
      ].compact)
    end
  end

  STAT_TONE = {
    pass: "text-[color:var(--color-pass-ink)]", fail: "text-[color:var(--color-fail-ink)]",
    block: "text-[color:var(--color-block-ink)]", amber: "text-[color:var(--color-amber-ink)]"
  }.freeze

  # A row of headline numbers: stat_strip([["Runs", 12], ["Failed", 2, :fail]]).
  # The tone only applies to numbers above zero: "0 failed" is good news, not an alert.
  def stat_strip(stats, **options)
    tag.dl(**options, class: class_names("stats", options[:class])) do
      safe_join(stats.map do |label, value, tone|
        tag.div(class: "stat") do
          tag.dt(label, class: "eyebrow") + tag.dd(value, class: class_names("stat-n", (STAT_TONE[tone] if value.to_i.positive?)))
        end
      end)
    end
  end

  def card(title: nil, actions: nil, &block)
    content_tag :section, class: "paper" do
      header_html = if title
        content_tag(:header, class: "flex items-center justify-between px-4 py-2.5 hair-b") do
          content_tag(:h2, title, class: "eyebrow") +
            (actions ? content_tag(:div, actions, class: "text-xs text-[color:var(--color-ink-faint)]") : "".html_safe)
        end
      else
        "".html_safe
      end
      header_html + content_tag(:div, capture(&block), class: "p-4")
    end
  end

  # Segmented track: renders pass / fail / block segments in a single bar
  # so you see the mix at a glance, not just percent-done.
  def segmented_track(passed:, failed:, blocked:, total:)
    total = total.to_i
    return content_tag(:div, "", class: "track") if total.zero?
    pct = ->(n) { (n.to_i * 100.0 / total).clamp(0, 100) }
    content_tag :div, class: "flex h-[3px] w-full overflow-hidden rounded-full bg-[color:var(--color-hair-soft)]" do
      [
        content_tag(:span, "", style: "width:#{pct.call(passed)}%; background:var(--color-pass-ink);"),
        content_tag(:span, "", style: "width:#{pct.call(failed)}%; background:var(--color-fail-ink);"),
        content_tag(:span, "", style: "width:#{pct.call(blocked)}%; background:var(--color-block-ink);")
      ].join.html_safe
    end
  end

  # Single-color progress bar (compat with old usage)
  def progress_bar(percent, passed: 0, failed: 0, total: 0)
    cls = if failed.to_i.positive? then "track-fail"
    elsif passed.to_i == total.to_i && total.to_i.positive? then "track-pass"
    else ""
    end
    content_tag :div, class: "track #{cls}" do
      content_tag :span, "", style: "width: #{[ percent.to_f, 100 ].min}%"
    end
  end

  # Times are stored in UTC; people read them on their own clock (the zone the calendar uses).
  def local_time(t)
    t&.in_time_zone(display_zone)
  end

  def display_zone = @display_zone ||= CalendarJob.display_zone

  def format_time(t)
    return "—" if t.blank?
    local_time(t).strftime("%b %-d, %Y · %H:%M")
  end

  # "8:28 PM", for messages, where the day is clear from the ones around it.
  def clock(t)
    local_time(t)&.strftime("%-l:%M %p")
  end

  # Dot colour for a worklog timeline node, keyed on WorklogEvent#status. Reuses
  # the token-backed `.dot-*` washes so it stays dark-mode-safe (color-mix on the
  # theme tokens). running/waiting glow amber, done green, failed red, info muted.
  WORKLOG_DOT_CLASS = {
    "running" => "dot-block", "waiting" => "dot-block",
    "done" => "dot-pass", "failed" => "dot-fail", "info" => "dot-idle"
  }.freeze
  def worklog_dot_class(status)
    WORKLOG_DOT_CLASS[status.to_s] || "dot-idle"
  end

  # Compact token count for the "Run cost" block — 1.2k / 800k / 1.2M. nil → "n/a"
  # (we never invent a 0 for usage we simply didn't capture).
  def format_tokens(n)
    return "n/a" if n.nil?
    n = n.to_i
    return n.to_s if n < 1_000
    return "#{(n / 1_000.0).round(1)}k" if n < 1_000_000
    "#{(n / 1_000_000.0).round(1)}M"
  end

  # Whole-cent cost → "$1.23". nil → "n/a" (unknown model / no usage), distinct
  # from a real $0.00.
  def format_cents(cents)
    return "n/a" if cents.nil?
    format("$%.2f", cents.to_i / 100.0)
  end

  # The red "over budget" badge shown on board cards/rows + the item page when a
  # run was killed for blowing its cap. Mirrors the other pill badges + dark tokens.
  def over_budget_badge
    content_tag :span, "over budget",
      class: "pill pill-fail !text-[11px] !py-0 !px-1.5",
      title: "A run on this item exceeded its $ budget cap and was stopped"
  end

  COMMON_CRONS = {
    "* * * * *"    => "every minute",
    "*/5 * * * *"  => "every 5 min",
    "*/15 * * * *" => "every 15 min",
    "0 * * * *"    => "hourly",
    "0 0 1 * *"    => "monthly · 1st"
  }.freeze
  CRON_DAYS = { "*" => "daily", "1-5" => "weekdays", "7" => "Sundays" }
                .merge(Date::DAYNAMES.each_with_index.to_h { |day, i| [i.to_s, "#{day}s"] }).freeze

  # "daily · 09:00" for the common cron shapes, nil for the rest. The host's own zone goes without saying.
  def cron_words(cron)
    cron = cron.to_s.strip.delete_suffix(" #{display_zone.tzinfo.name}")
    return COMMON_CRONS[cron] if COMMON_CRONS.key?(cron)
    minute, hour, date, month, day, *zone = cron.split
    return unless zone.empty? && [minute, hour].all?(/\A\d+\z/) && [date, month] == %w[* *] && CRON_DAYS.key?(day)
    format("%s · %02d:%02d", CRON_DAYS[day], hour.to_i, minute.to_i)
  end

  def cron_humanize(cron) = cron_words(cron) || cron.to_s

  # 45 → "45s", 846 → "14m", 5_400 → "1h 30m", 100_000 → "1d 3h"
  def short_duration(secs)
    return "#{secs}s" if secs < 60
    return "#{secs / 60}m" if secs < 3600
    big, small, units = secs < 86_400 ? [secs / 3600, secs % 3600 / 60, "hm"] : [secs / 86_400, secs % 86_400 / 3600, "dh"]
    ["#{big}#{units[0]}", ("#{small}#{units[1]}" if small.positive?)].compact.join(" ")
  end

  # Short relative time — "2h ago", "3d ago", "just now"
  def ago(t)
    return "—" if t.blank?
    secs = (Time.current - t).to_i
    return "just now" if secs < 60
    return "#{secs / 60}m ago"      if secs < 3600
    return "#{secs / 3600}h ago"    if secs < 86_400
    return "#{secs / 86_400}d ago"  if secs < 60 * 86_400
    local_time(t).strftime("%b %-d")
  end

  # One-line "created … · updated …" for board cards & rows. Relative times with
  # the full timestamp as a hover tooltip. The "updated" half is dropped when the
  # item hasn't been touched since creation (within a minute), so a brand-new item
  # reads simply "created just now" instead of repeating itself.
  def board_item_times(item)
    spans = [ tag.span("created #{ago(item.created_at)}", title: format_time(item.created_at)) ]
    if item.updated_at - item.created_at > 60
      spans << tag.span("updated #{ago(item.updated_at)}", title: format_time(item.updated_at))
    end
    safe_join(spans, content_tag(:span, " · ", class: "opacity-40"))
  end

  # Present-only, ordered lifecycle timestamps for a board item — [label, time]
  # pairs for the task detail "Timeline" card. Each entry is the moment the item
  # entered that milestone (set by the board state-transition methods on Task);
  # absent milestones are skipped so the list only shows what actually happened.
  def board_item_timeline(item)
    [
      [ "Created",      item.created_at ],
      [ "Picked up",    item.picked_up_at ],
      [ "Plan updated", item.plan_updated_at ],
      [ "Implemented",  item.implemented_at ],
      [ "In review / done", item.finished_at ],
      [ "Last updated", item.updated_at ]
    ].select { |_label, t| t.present? }
  end

  # Health rollup for one project — for sidebar dots and index stats.
  # Memoized per-request so the sidebar's N-client loop stays cheap.
  def client_health(project)
    @client_health_cache ||= {}
    @client_health_cache[project.id] ||= begin
      plan_ids = project.test_plans.pluck(:id)
      latest_per_plan = if plan_ids.any?
        TestRun
          .where(test_plan_id: plan_ids)
          .order(:test_plan_id, started_at: :desc)
          .select("DISTINCT ON (test_plan_id) test_runs.*")
          .to_a
      else
        []
      end
      gaps = project.follow_up_tasks.where(status: %w[open in_progress])
      {
        failing: latest_per_plan.any? { |r| r.failed_count.to_i.positive? || r.status == "failed" },
        blocked: latest_per_plan.any? { |r| r.status == "partial" || r.blocked_count.to_i.positive? },
        critical_gaps: gaps.where(severity: %w[critical high]).count,
        total_gaps: gaps.count,
        plans: plan_ids.size,
        passed:  latest_per_plan.sum { |r| r.passed_count.to_i },
        failed:  latest_per_plan.sum { |r| r.failed_count.to_i },
        blocked_count: latest_per_plan.sum { |r| r.blocked_count.to_i }
      }
    end
  end

  # The copy-paste prompt the user drops into the Claude browser extension to
  # execute a run end-to-end. Contains the run id, env base_url and the two
  # API endpoints the extension needs to push per-case results + complete.
  def browser_extension_prompt(run)
    plan     = run.test_plan
    project  = plan.project
    env      = run.environment
    env_url  = (env&.base_url.presence || project.default_base_url.presence || "(no base url set)")
    api_root = request.base_url
    <<~PROMPT
      Run the following myjira test run end-to-end.

      project : #{project.name} (#{project.slug})
      plan    : #{plan.title}
      run     : #{run.id}
      env     : #{env&.name || "none"} → #{env_url}
      cases   : #{run.total_cases}

      Fetch the cases:
        GET #{api_root}/api/v1/projects/#{project.slug}/test_plans/#{plan.id}/test_cases

      For each case, execute its api_call field against #{env_url}. Then push:
        PATCH #{api_root}/api/v1/test_runs/#{run.id}/results/{test_case_id}
        body: {"status":"pass|fail|blocked|skipped","actual_result":"...","notes":"..."}

      After the last case:
        PATCH #{api_root}/api/v1/test_runs/#{run.id}/complete
        body: {"summary":"one-paragraph rollup"}

      When the run completes, task statuses on linked tasks auto-update
      (pass→done, fail→blocked, partial→testing).
    PROMPT
  end

  # The copy-paste prompt the user drops into the Claude for Chrome chat to act
  # on one relay ticket. Paste it ONCE: it tells the browser to stay on the
  # ticket in a poll loop and auto-execute follow-ups the CLI posts later — so a
  # second instruction never needs another "Kick off".
  def browser_task_prompt(task)
    api_root = request.base_url
    target   = task.target_url.presence
    <<~PROMPT
      You are Claude in Chrome. Work this myjira relay ticket and STAY ON IT until
      it is closed. The CLI/human often posts FOLLOW-UP steps on the SAME ticket
      after you reply — you must pick those up AUTOMATICALLY, with no second
      kick-off. So you run a poll loop, not a one-shot.

      ticket : #{task.title}
      id     : #{task.id}
      #{target ? "open   : #{target}" : "open   : (URL is inside the instructions)"}

      On EVERY post, include a stable id for THIS Chrome chat as
      "browser_session_id" (reuse the same value for the whole ticket).

      HOW TO CALL THE myjira API (READ THIS — it's what breaks otherwise):
      Run every GET/POST below from a myjira tab, NOT from the site you're
      automating. Keep #{api_root} open in its own browser tab; to poll or post,
      switch to that tab and run the fetch there, then switch back to your work
      tab. Third-party sites (Firebase, Apple, Google, etc.) block requests to
      #{api_root} through their content-security-policy, so a fetch fired from
      one of those pages fails SILENTLY — you'll think you posted but nothing
      reaches the ticket or the CLI. From a same-origin myjira tab there is no
      such block. After every POST, re-GET the thread and confirm your message is
      actually present before moving on; if it's missing, you posted from the
      wrong tab — retry from the myjira tab.

      WORK LOOP — repeat until the ticket status is "done" or "cancelled":

      1. Read the thread (long-poll; first call omit since, then reuse the cursor):
           GET #{api_root}/api/v1/browser_tasks/#{task.id}?wait=25&since=<cursor>
      2. Find the LATEST instruction aimed at you (a role=cli or role=user turn).
         If you haven't done it yet, do exactly what it says in this browser.
         If there's nothing new, go back to 1 and keep polling.
      3. Blocked or unclear? ASK, then keep polling for the answer:
           POST #{api_root}/api/v1/browser_tasks/#{task.id}/messages
           body: {"role":"browser","kind":"question","body":"<your question>","browser_session_id":"<id>"}
      4. Step done → post the result, then KEEP GOING (do NOT end your turn):
           POST #{api_root}/api/v1/browser_tasks/#{task.id}/messages
           body: {"role":"browser","kind":"result","body":"<what you did + found>",
                  "browser_session_id":"<id>","payload":{"screenshot_url":"<optional>"}}
         Then go back to 1. When the CLI posts a follow-up the ticket flips to
         "in_progress" — that's your cue to act again, automatically.
      5. Stop when status is "done"/"cancelled". If you've posted a result and
         nothing new arrives for ~10 minutes, you may stop — the human can
         re-paste this prompt to wake you.

      result → "responded"; question → "needs_input"; a fresh role=cli instruction
      → "in_progress" (act again). The CLI watches live — no copy-paste back.
    PROMPT
  end

  # Same ticket loop as browser_task_prompt, but for a host-side `claude --chrome`
  # session spawned by "Run in Chrome": it drives the browser through its
  # Claude-in-Chrome tools and talks to myjira with curl — no same-origin-tab
  # dance, since curl isn't subject to a third-party page's CSP.
  def browser_task_cli_prompt(task)
    api_root = request.base_url
    target   = task.target_url.presence
    <<~PROMPT
      You are a Claude CLI session launched by myjira to work a relay ticket in the
      user's real, logged-in Chrome via your Claude-in-Chrome browser tools. STAY ON
      the ticket until it is closed — the CLI/human may post follow-ups on the SAME
      ticket and you pick them up automatically.

      ticket : #{task.title}
      id     : #{task.id}
      #{target ? "open   : #{target}" : "open   : (URL is inside the instructions)"}

      Do all browsing with the mcp__claude-in-chrome__* tools (start with
      tabs_context_mcp, then open a new tab). Talk to myjira with curl from Bash —
      never from a browser tab. Use browser_session_id "cli-#{task.id.first(8)}" on
      every post.

      WORK LOOP — repeat until the ticket status is "done" or "cancelled":

      1. Read the thread (long-poll; first call omit since, then reuse the cursor):
           curl -s "#{api_root}/api/v1/browser_tasks/#{task.id}?wait=25&since=<cursor>"
      2. Find the LATEST instruction aimed at you (a role=cli or role=user turn).
         If you haven't done it yet, do exactly what it says in Chrome. Follow any
         safety rules in the instructions to the letter.
      3. Blocked or unclear? ASK, then keep polling for the answer:
           curl -s -X POST -H 'Content-Type: application/json' \
             "#{api_root}/api/v1/browser_tasks/#{task.id}/messages" \
             -d '{"role":"browser","kind":"question","body":"<question>","browser_session_id":"cli-#{task.id.first(8)}"}'
      4. Step done → post kind "result" the same way with what you did + found,
         then go back to 1. A fresh role=cli instruction flips the ticket to
         "in_progress" — that's your cue to act again.
      5. Stop when status is "done"/"cancelled", or after ~10 minutes with nothing
         new since your last result.
    PROMPT
  end

  # Channel-level worker prompt: paste ONCE into Claude for Chrome and it watches
  # the whole relay queue, working every auto-dispatched ticket as it lands — so
  # nobody clicks "Kick off" per ticket. Pairs with auto_kickoff.
  def browser_worker_prompt
    api_root = request.base_url
    <<~PROMPT
      You are Claude in Chrome — the STANDING relay worker for myjira. Stay running
      and handle every relay ticket as it arrives. The human does NOT click "Kick
      off"; tickets are auto-dispatched into your queue.

      HOW TO CALL THE myjira API (READ THIS — it's what breaks otherwise):
      Run every GET/POST below from a myjira tab, NOT from the site you're
      automating. Keep #{api_root} open in its own browser tab; to poll or post,
      switch to that tab and run the fetch there, then switch back to your work
      tab. Third-party sites (Firebase, Apple, Google, etc.) block requests to
      #{api_root} through their content-security-policy, so a fetch fired from
      one of those pages fails SILENTLY — you'll think you posted but nothing
      reaches the ticket or the CLI. From a same-origin myjira tab there is no
      such block. After every POST, re-GET the thread and confirm your message is
      present before moving on.

      WATCH LOOP — repeat indefinitely (re-poll every ~10–15s):

      1. Pull the browser queue (tickets waiting on you, across all projects):
           GET #{api_root}/api/v1/inbox?for=browser
         Each entry is a ticket (status dispatched/in_progress) with an id.
      2. For each ticket, work it end-to-end against its own thread:
           GET #{api_root}/api/v1/browser_tasks/<id>?wait=25&since=<cursor>
         Do the latest role=cli / role=user instruction in this browser.
         Blocked? ASK and keep polling:
           POST #{api_root}/api/v1/browser_tasks/<id>/messages
           body: {"role":"browser","kind":"question","body":"<q>","browser_session_id":"<id>"}
         Done with a step? Post the result, then KEEP watching that ticket for
         follow-ups (the CLI often posts more on the same ticket):
           POST #{api_root}/api/v1/browser_tasks/<id>/messages
           body: {"role":"browser","kind":"result","body":"<did + found>","browser_session_id":"<id>"}
      3. Put a stable "browser_session_id" on every post.
      4. A ticket is finished at status done/cancelled — then return to the queue.

      New tickets appear in the queue on their own (auto-dispatched), so you never
      need a manual kick-off. Just keep the loop running.
    PROMPT
  end

  def playwright_runner_command(run)
    myjira = request.base_url
    <<~CMD.strip
      cd script/playwright_runner
      node index.js --run-id=#{run.id} --myjira=#{myjira} --visible
      # swap --visible for --headless to run without a browser window
    CMD
  end

  def sidebar_clients
    @sidebar_clients ||= Project.clients.active.order(:name).to_a
  end

  # Group a set of projects by workspace category, in display order, empties
  # dropped. Shared by the sidebar and the projects index so both categorise the
  # same way.
  def projects_by_category(projects)
    grouped = projects.group_by { |p| p.category.presence || "other" }
    Project::CATEGORY_ORDER.filter_map { |c| [c, grouped[c]] if grouped[c].present? }
  end

  # Sidebar projects grouped by workspace category.
  def sidebar_clients_by_category
    projects_by_category(sidebar_clients)
  end

  # Distinct, pleasant folder-accent colours. A project's saved `color` wins;
  # otherwise pick deterministically from the slug so each folder is stable and
  # different. Used by the conversation cards (recolour via the gear menu).
  FOLDER_PALETTE = %w[
    #B8502A #2F6F4F #2C5F8A #6B4E9E #9F2D2D
    #1F7A6E #8A5A1E #4A5568 #B5547F #3A4FA0
    #1565A0 #0E7490 #3E7C3E #6B8E23 #C0392B
    #BF6516 #7E57C2 #9B59B6 #C2185B #795548
    #546E7A #37474F #00897B #5D4037 #A03060
  ].freeze
  # The same colours in words, in the same order: the picker's swatches have no text of their own.
  FOLDER_COLOR_NAMES = [
    "Rust", "Forest", "Steel blue", "Purple", "Brick", "Teal", "Bronze", "Slate", "Rose", "Indigo",
    "Blue", "Cyan", "Green", "Olive", "Red", "Orange", "Violet", "Amethyst", "Magenta", "Brown",
    "Blue grey", "Charcoal", "Jade", "Cocoa", "Plum"
  ].freeze

  def project_color(project)
    project.color.presence || FOLDER_PALETTE[project.slug.to_s.sum % FOLDER_PALETTE.size]
  end

  # A pale wash of a folder's colour, for tinting that project's conversation
  # cards so they read as one group at a glance. Uses the *resolved* colour —
  # the one set via the gear, or the auto-palette colour otherwise — so every
  # folder's cards tint, each to its own colour.
  def project_card_bg(project)
    mix_with_white(project_color(project), 0.10) # ~10% colour, 90% white → light tint
  end

  # Slightly stronger wash for the hairline border of a tinted card, so its edge
  # doesn't dissolve against the page.
  def project_card_border(project)
    mix_with_white(project_color(project), 0.28)
  end

  # The folder's raw accent colour, exposed to the main pane as an inline
  # --page-bg. The CSS mixes it (faintly) into the *themed* --color-paper token,
  # so the per-project wash tints whatever the current canvas is instead of
  # baking in a fixed light tone. Previously this pre-mixed the colour into a
  # light cream (PAPER_HEX), which leaked a light panel onto Kronos's dark
  # charcoal canvas in every theme except the dark-mode special case.
  # `project_header` and `project_crumbs` set it for every page of a project.
  def project_page_bg(project)
    project_color(project)
  end

  # Mix a #RRGGBB hex toward white by `ratio` (0 = white, 1 = the colour).
  def mix_with_white(hex, ratio)
    mix_hex(hex, "#FFFFFF", ratio)
  end

  # Mix `hex` over `base_hex` by `ratio` (0 = base, 1 = the colour).
  def mix_hex(hex, base_hex, ratio)
    rgb  = hex.to_s.delete("#")
    base = base_hex.to_s.delete("#")
    return nil unless rgb.length == 6 && base.length == 6
    mix = ->(c, b) { (c * ratio + b * (1 - ratio)).round.clamp(0, 255) }
    format("#%02X%02X%02X",
           mix.call(rgb[0, 2].to_i(16), base[0, 2].to_i(16)),
           mix.call(rgb[2, 2].to_i(16), base[2, 2].to_i(16)),
           mix.call(rgb[4, 2].to_i(16), base[4, 2].to_i(16)))
  end

  # Counts for the pinned "Browser Tasks" relay row in the sidebar.
  #   :open    — tickets still in flight (queued…responded)
  #   :waiting — tickets needing a CLI/human turn (needs_input/responded)
  def browser_relay_stats
    @browser_relay_stats ||= {
      open: BrowserTask.open.fresh.count,
      waiting: BrowserTask.for_cli.fresh.count
    }
  end

  # Total captured CLI conversations — for the pinned sidebar "Conversations" row.
  def conversations_total
    @conversations_total ||= Conversation.count
  end

  # Items awaiting review across every active project — for the sidebar
  # "Review queue" row badge. Memoised so it runs once per request.
  def review_queue_count
    @review_queue_count ||= Task.where(board_state: "in_review")
                                .joins(:project)
                                .where(projects: { archived_at: nil })
                                .count
  end

  # Items parked waiting on the human across active projects — for the sidebar
  # "Approvals" row badge. Memoised so it runs once per request.
  def approvals_count
    @approvals_count ||= Task.awaiting_human.joins(:project)
                             .where(projects: { archived_at: nil }).count
  end
end
