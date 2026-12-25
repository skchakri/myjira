class Task < ApplicationRecord
  include Searchable
  include Worklogged
  include Labelable

  # Legacy lifecycle (kept for the older task views + test-run propagation).
  STATUSES = %w[open in_progress implemented ready_for_test testing done blocked].freeze
  PRIORITIES = %w[low normal high urgent].freeze

  # --- Project Board ---------------------------------------------------------
  # What kind of work this is. issue = bug, feature = improvement, ask = question.
  ITEM_TYPES = %w[task feature issue ask].freeze
  # The board workflow. pending is the default a new item lands in; the planning
  # agent moves it to planned; an engineering/debugger agent works it (in_progress)
  # then opens a PR (in_review) or fails its tests (failed). waiting = needs input
  # from the human; hold = human parked it. done is terminal.
  BOARD_STATES = %w[pending planned in_progress waiting hold in_review failed done].freeze
  # Which agent works the item, decided by the planning agent. answer_only handles
  # "ask" questions with a written answer and no PR.
  AGENT_ROLES = %w[unassigned engineering debugger answer_only].freeze

  # Why an item sits in `waiting`: the agent posed questions (needs_input) or the
  # plan is ready and the human must Approve / Request changes (awaiting_approval).
  WAIT_REASONS = %w[needs_input awaiting_approval].freeze

  # States the autopilot orchestrator may pick up (a first-come-first-out queue).
  ACTIONABLE_STATES = %w[pending planned failed].freeze
  # After this many failed autopilot attempts the item is parked for a human
  # (moved to waiting) instead of burning the daily cap on one broken item.
  MAX_AUTOPILOT_ATTEMPTS = 2

  # Attachment guards for the rich board-item composer. The web create form has
  # no auth, so bound count and per-file size here. Type is intentionally open
  # ("files, images, video, and everything") — capped by size/count, not kind.
  MAX_ATTACHMENTS     = 20
  MAX_ATTACHMENT_SIZE = 100.megabytes

  ITEM_TYPE_GLYPHS = { "task" => "✔", "feature" => "✦", "issue" => "🐛", "ask" => "?" }.freeze
  BOARD_STATE_LABELS = {
    "pending" => "Pending", "planned" => "Planned", "in_progress" => "In progress",
    "waiting" => "Waiting", "hold" => "On hold", "in_review" => "In review",
    "failed" => "Failed", "done" => "Done"
  }.freeze
  # Ordered groups for the board (Kanban columns / collapsible table sections).
  BOARD_GROUP_ORDER = %w[in_progress planned pending waiting hold in_review failed done].freeze

  belongs_to :project
  belongs_to :environment, optional: true
  belongs_to :last_conversation, class_name: "Conversation", optional: true
  belongs_to :last_test_run, class_name: "TestRun", optional: true
  belongs_to :merged_into, class_name: "Task", optional: true
  has_many :merged_children, class_name: "Task", foreign_key: :merged_into_id, dependent: :nullify

  has_many :test_plan_tasks, dependent: :destroy
  has_many :test_plans, through: :test_plan_tasks
  has_many :test_cases, dependent: :nullify
  has_many :follow_up_tasks, dependent: :destroy
  has_many :session_launches, dependent: :nullify
  has_many :comments, -> { order(created_at: :asc) }, class_name: "TaskComment", dependent: :destroy

  # Rich context the author (or an agent) attaches to a board item: reference
  # screenshots, screen recordings, audio notes, PDFs, logs — anything that
  # explains the work. Surfaced on the item page and counted on the board row.
  has_many_attached :attachments

  validates :title, presence: true
  validates :status, inclusion: { in: STATUSES }
  validates :priority, inclusion: { in: PRIORITIES }, allow_blank: true
  validates :item_type,   inclusion: { in: ITEM_TYPES }
  validates :board_state, inclusion: { in: BOARD_STATES }
  validates :agent_role,  inclusion: { in: AGENT_ROLES }
  validates :wait_reason, inclusion: { in: WAIT_REASONS }, allow_blank: true
  validate :attachments_within_limits

  scope :recent, -> { order(created_at: :desc) }
  # Board display order: dragged items keep their explicit position (lowest first);
  # items the user hasn't repositioned have NULL position and default to newest-first
  # so the most recently added item appears at the top of each status group.
  # created_at is used (not updated_at) so the order is stable and doesn't reshuffle
  # on every attribute touch.
  scope :board_ordered, -> { order(Arel.sql("position ASC NULLS LAST, created_at DESC")) }
  # Autopilot work queue order — deliberately independent of the display `position`
  # so a human's drag-to-reorder (display only) never reshuffles what the agents
  # pick up next. Severity first (urgent→low), then oldest-first within a severity
  # (FIFO). This preserves the queue order the gap importer used to seed via
  # `position`, now decoupled from how the board renders.
  scope :board_queue_ordered, lambda {
    order(Arel.sql("CASE priority WHEN 'urgent' THEN 0 WHEN 'high' THEN 1 " \
                   "WHEN 'normal' THEN 2 WHEN 'low' THEN 3 ELSE 9 END ASC, created_at ASC"))
  }
  scope :unmerged, -> { where(merged_into_id: nil) }
  scope :actionable, -> { where(board_state: ACTIONABLE_STATES, merged_into_id: nil) }
  # Items parked waiting on the human — needs input or plan approval.
  scope :awaiting_human, -> { where(board_state: "waiting").where.not(wait_reason: nil) }
  scope :in_progress, -> { where(board_state: "in_progress") }
  scope :on_board, -> { where.not(board_state: "done") }
  # PR review reconciliation (run by the host daemon, which has GitHub access).
  # awaiting_merge = human clicked "Approve & merge"; the daemon runs `gh pr merge`.
  # pr_pollable    = in_review PRs to poll for an external (GitHub-side) merge/close.
  scope :awaiting_merge, lambda {
    where(board_state: "in_review").where.not(merge_requested_at: nil)
      .order(Arel.sql("review_ready_at ASC NULLS LAST, created_at ASC"))
  }
  scope :pr_pollable, lambda { |stale_before|
    where(board_state: "in_review", merge_requested_at: nil)
      .where.not(pr_url: [nil, ""])
      .where("pr_synced_at IS NULL OR pr_synced_at < ?", stale_before)
  }
  # "What's New" changelog: shipped items (done) that carry a plain-language blurb.
  # The blurb is the explicit publish gate — silent chores stay out of the feed.
  # Ordered newest-shipped first; legacy done items with no finished_at sort last.
  scope :changelog, lambda {
    where(board_state: "done").where.not(changelog_summary: [nil, ""])
      .order(Arel.sql("finished_at DESC NULLS LAST, updated_at DESC"))
  }

  # Fire a cheap Haiku triage call for new items so suggestion chips appear within
  # seconds — no manual autopilot session needed for the initial classification.
  after_create_commit -> { InstantTriageJob.perform_later(id) }, if: -> { board_state == "pending" }

  # Refresh the board whenever the lifecycle moves OR the auto-enrichment rewrites
  # the description / implementation_notes, so a ticket updates live as the
  # BoardTicketFromSessionJob lands its segmented asks + enrichment.
  # Deleting drops it live from every open board. One declaration for both: Rails keeps
  # only the last after_*_commit that names the same method.
  after_commit :broadcast_board, on: [:update, :destroy], if: -> { destroyed? || board_display_changed? }
  # Live-refresh the item page when the run's plan, direction, or status changes
  # so the ticket stays a current, reviewable record while an agent works it.
  after_update_commit :broadcast_activity,
                      if: -> { saved_change_to_plan? || saved_change_to_agent_notes? || saved_change_to_board_state? }
  after_update_commit :emit_board_worklog, if: :saved_change_to_board_state?
  # Re-render the projects landing page live so a project's "needs you" blink
  # appears/clears the moment an item enters or leaves the waiting state.
  after_update_commit :broadcast_projects_overview,
                      if: -> { saved_change_to_wait_reason? || saved_change_to_board_state? }
  # Push a desktop notification the moment an item parks waiting on the human.
  after_update_commit :notify_waiting_push,
                      if: -> { saved_change_to_board_state? && needs_human_now? }
  # `wait_reason` is only meaningful while parked in `waiting`; clear it on exit so
  # an approved/executing item never carries a stale reason.
  before_save :clear_wait_reason_off_waiting

  # Worklog status for a board_state: terminal states map to done/failed, parked
  # states to waiting, everything else is an active (running) step.
  BOARD_WORKLOG_STATUS = {
    "done" => "done", "failed" => "failed",
    "waiting" => "waiting", "hold" => "waiting"
  }.freeze

  def glyph
    ITEM_TYPE_GLYPHS[item_type] || "•"
  end

  # Is there enough dumped context for a triage agent to analyse and title this?
  def has_context?
    description.present? || attachments.attached?
  end

  def board_state_label
    BOARD_STATE_LABELS[board_state] || board_state.to_s.humanize
  end

  def actionable?
    ACTIONABLE_STATES.include?(board_state)
  end

  def needs_input?
    board_state == "waiting" && wait_reason == "needs_input"
  end

  def awaiting_approval?
    board_state == "waiting" && wait_reason == "awaiting_approval"
  end

  def needs_human_now?
    board_state == "waiting" && wait_reason.present?
  end

  def done?
    board_state == "done"
  end

  def merged?
    merged_into_id.present?
  end

  # --- De-duplication --------------------------------------------------------
  # Board items are created by several uncoordinated producers (the daily review
  # agent, the self-improve cycle, captured CLI sessions, the web composer) with
  # no shared identity key, so they pile up as near-identical "pending" rows. We
  # collapse the worst case — an exact restatement of a still-open item — by
  # normalising the title to a fingerprint and matching against the project's
  # open board items. Reworded variants are left to the review agent's judgment;
  # this guard kills the literal-repeat flood that no human ever intends.
  def self.dedup_fingerprint(title)
    title.to_s.downcase.gsub(/[^a-z0-9]+/, " ").squish
  end

  def dedup_fingerprint
    self.class.dedup_fingerprint(title)
  end

  # A shipped item with a published "What's New" blurb appears in the changelog.
  def changelog_entry?
    done? && changelog_summary.present?
  end

  # Display title with a leading "[tag]" prefix stripped (e.g. "[user-req] …").
  def humanized_title
    title.to_s.sub(/\A\s*\[[^\]]+\]\s*/, "").presence || title
  end

  # Attachments worth showing as a visual walkthrough in the changelog: the
  # image/video media captured during a relay test run (logs/PDFs excluded).
  def changelog_media
    return [] unless attachments.attached?
    attachments.select { |a| a.content_type.to_s.start_with?("image/", "video/") }
  end

  def pr?
    pr_url.present?
  end

  # Human approved the PR on the board — queued for the daemon to `gh pr merge`.
  def merge_requested?
    merge_requested_at.present?
  end

  # An in_review item with an open PR — eligible for the Approve/Reject controls.
  def reviewable?
    board_state == "in_review" && pr?
  end

  # The PR has diverged from its base (gh reports CONFLICTING) and no resolution is
  # yet in flight — show the ⚠ + [Resolve & merge] button. Only CONFLICTING is
  # actionable; UNKNOWN means GitHub is still recomputing mergeability after a push.
  def conflicting?
    reviewable? && pr_mergeable == "CONFLICTING" && conflict_resolution_at.nil?
  end

  # A resolve-conflicts agent session has been queued for this item (button hidden,
  # spinner shown) until it merges the PR (→ done) or gives up (→ failed, cleared).
  def resolving_conflicts?
    conflict_resolution_at.present?
  end

  # "Resolve & merge": stamp the in-flight guard BEFORE the session is launched so a
  # second poll or double-click can't re-show the button or queue a second agent.
  def request_conflict_resolution!
    return false unless conflicting?
    update!(conflict_resolution_at: Time.current)
  end

  # "Approve & merge": flag an in_review item for the daemon to merge its PR.
  def request_merge!
    return false unless reviewable?
    update!(merge_requested_at: Time.current)
  end

  # "Reject" on the board/PR modal: a human declined these changes. Move the item
  # to failed but leave the PR open on GitHub (the human may still inspect or fix
  # it). Unlike mark_failed!, this does NOT bump autopilot_attempts, so re-queuing
  # the item to pending lets autopilot pick it up again. An optional reason is
  # logged as a comment and shown on the board row via agent_notes.
  def reject_pr!(note: nil)
    return false unless reviewable?
    transaction do
      if note.present?
        comments.create!(author: "you", body: "Rejected: #{note}")
        self.agent_notes = "Rejected: #{note}".truncate(500)
      end
      update!(board_state: "failed", merge_requested_at: nil)
    end
  end

  # Daemon reports `gh pr merge` succeeded → close the item out as merged+done.
  def complete_merge!
    assign_attributes(pr_state: "merged", merge_requested_at: nil)
    mark_done!
  end

  # Daemon reports the merge failed (conflicts, failing checks, …) → stay in
  # review with a note so the human can resolve it on GitHub and retry.
  def fail_merge!(note)
    update!(merge_requested_at: nil, pr_synced_at: Time.current,
            agent_notes: "Auto-merge failed: #{note}".truncate(500))
  end

  def has_plan?
    plan.present?
  end

  # Did any launch on this item get killed (or flagged) for blowing its budget cap?
  # Drives the red "over budget" badge on the board + item page.
  def over_budget?
    session_launches.where(over_budget: true).exists?
  end

  # The Tests column / "Run test cases" button only lights up once an agent has
  # actually built something (the item has been worked at least once).
  def tests_enabled?
    finished_at.present? || %w[in_progress in_review failed done].include?(board_state)
  end

  # The conversation to open for "see the full session".
  def session_conversation
    last_conversation || session_launches.order(created_at: :desc).filter_map(&:conversation).first
  end

  # --- Board watch / resume helpers ------------------------------------------

  # Most recent board pipeline launch for this item (nil for plain ad-hoc launches).
  def latest_board_launch
    session_launches.where.not(pipeline_step: nil).order(created_at: :desc).first
  end

  # Live ttyd URL while this item is in_progress and the latest pipeline launch
  # has a tmux_target. Returns nil otherwise.
  def live_terminal_url
    lbl = latest_board_launch
    return nil unless lbl&.tmux_target.present? && board_state == "in_progress"

    lbl.live_terminal_url
  end

  # session_id of the most recent board pipeline launch — used to seed a resume
  # launch so the host daemon can tell `claude --resume` which session to re-attach.
  def resumable_session_id
    latest_board_launch&.session_id
  end

  # --- Per-session cost -------------------------------------------------------

  # Sum of cost_usd across all board pipeline conversations linked to this item.
  def session_cost_usd
    session_launches.where.not(pipeline_step: nil).filter_map { |l| l.conversation&.cost_usd }.sum
  end

  def latest_test_plan
    test_plans.order(created_at: :desc).first
  end

  # Convenience transitions used by the agent API + board UI. They assign and
  # save; callers may also just PATCH attributes directly.
  def mark_planned!(role:, plan: nil)
    self.plan = plan if plan.present?
    self.plan_updated_at = Time.current if plan.present?
    self.agent_role = role if role.present?
    update!(board_state: "planned")
  end

  # The planner finished and the plan is ready for the human. Parks the item in
  # `waiting:awaiting_approval` (NOT `planned` — `planned` now means "approved").
  def submit_plan!(role:, plan: nil)
    self.plan = plan if plan.present?
    self.plan_updated_at = Time.current if plan.present?
    self.agent_role = role if role.present?
    self.wait_reason = "awaiting_approval"
    update!(board_state: "waiting")
  end

  # The planner needs input before it can finish. Parks in `waiting:needs_input`
  # with structured questions for the human to answer in the browser.
  def ask_questions!(questions:, role: nil, plan: nil)
    self.plan = plan if plan.present?
    self.agent_role = role if role.present?
    self.pending_questions = Array(questions).map.with_index do |q, i|
      { "id" => "q#{i + 1}", "q" => q.to_s, "a" => nil }
    end
    self.wait_reason = "needs_input"
    update!(board_state: "waiting")
  end

  # Human clicked Approve: the plan is accepted, so the item becomes `planned`
  # (= approved & queued). The next orchestrator tick executes it. No-op unless the
  # item is actually awaiting approval.
  def approve_plan!
    return false unless awaiting_approval?
    update!(board_state: "planned", wait_reason: nil)
  end

  # Store the human's answers (keyed by question id) back into pending_questions.
  def record_answers!(answers)
    answers = answers.to_h.transform_keys(&:to_s)
    self.pending_questions = Array(pending_questions).map do |q|
      next q unless answers.key?(q["id"])
      q.merge("a" => answers[q["id"]].to_s)
    end
    save!
  end

  # Human asked for plan changes: log the note, bump the version, and keep the item
  # awaiting approval (the caller resumes the planner, which re-parks it).
  def request_changes!(note:)
    transaction do
      comments.create!(author: "you", body: "Requested changes: #{note}") if note.present?
      update!(plan_version: plan_version.to_i + 1)
    end
  end

  def mark_in_progress!
    update!(board_state: "in_progress", picked_up_at: picked_up_at || Time.current)
  end

  def mark_in_review!(pr_url: nil, pr_number: nil, pr_state: "open", branch_name: nil, pr_diff: nil)
    assign_attributes(
      pr_url: pr_url.presence || self.pr_url,
      pr_number: pr_number.presence || self.pr_number,
      pr_state: pr_state.presence || self.pr_state,
      branch_name: branch_name.presence || self.branch_name,
      pr_diff: pr_diff.presence || self.pr_diff,
      pr_synced_at: Time.current,
      finished_at: finished_at || Time.current,
      # Immutable finish-of-development order key — stamped once, never overwritten.
      review_ready_at: review_ready_at || Time.current
    )
    update!(board_state: "in_review")
  end

  def mark_failed!(note: nil)
    self.agent_notes = note if note.present?
    self.autopilot_attempts = autopilot_attempts.to_i + 1
    update!(board_state: "failed")
  end

  def mark_done!
    update!(board_state: "done", finished_at: finished_at || Time.current)
  end

  def autopilot_exhausted?
    autopilot_attempts.to_i >= MAX_AUTOPILOT_ATTEMPTS
  end

  # Append a result comment for an ad-hoc agent launch that finished on this item
  # (called from SessionLaunch when a task-bound, non-pipeline launch goes
  # terminal). The Comments card renders it as-is — no view change needed.
  def record_agent_result(launch)
    comments.create!(author: launch.agent&.name.presence || "agent",
                     body: agent_result_body(launch))
  end

  private

  def agent_result_body(launch)
    convo  = launch.conversation
    detail = convo&.title.present? ? " · session: #{convo.title}" : ""
    "Agent run #{launch.outcome}#{detail}"
  end

  def attachments_within_limits
    return unless attachments.attached?

    attached = attachments.attachments
    errors.add(:attachments, "too many files (max #{MAX_ATTACHMENTS})") if attached.size > MAX_ATTACHMENTS
    attached.each do |a|
      next if a.byte_size.to_i <= MAX_ATTACHMENT_SIZE
      errors.add(:attachments, "#{a.filename} exceeds #{MAX_ATTACHMENT_SIZE / 1.megabyte} MB")
    end
  end

  # New items append to the bottom of the project's priority queue.
  def assign_position
    return if position.present?
    self.position = (project&.tasks&.maximum(:position) || 0) + 1
  end

  def clear_wait_reason_off_waiting
    self.wait_reason = nil if board_state != "waiting"
  end

  def board_display_changed?
    saved_change_to_board_state? ||
      saved_change_to_description? ||
      saved_change_to_implementation_notes? ||
      saved_change_to_triage_suggestion?
  end

  def broadcast_board
    broadcast_refresh_to [project, :board]
  rescue StandardError => e
    Rails.logger.warn("[board] broadcast failed: #{e.message}")
  end

  def broadcast_activity
    broadcast_refresh_to [self, :activity]
  rescue StandardError => e
    Rails.logger.warn("[board] activity broadcast failed: #{e.message}")
  end

  def broadcast_projects_overview
    Turbo::StreamsChannel.broadcast_refresh_to(:projects_overview)
  rescue StandardError => e
    Rails.logger.warn("[board] overview broadcast failed: #{e.message}")
  end

  def notify_waiting_push
    WebPushNotifier.notify_waiting(self)
  end

  # One timeline node per real board_state transition (guarded by the
  # saved_change_to_board_state? callback, so a repeated PATCH never dupes it).
  def emit_board_worklog
    emit_worklog(
      "board.#{board_state}",
      status: BOARD_WORKLOG_STATUS[board_state] || "running",
      label: "→ #{board_state_label}"
    )
  end
end
