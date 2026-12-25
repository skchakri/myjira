class Project < ApplicationRecord
  has_many :environments, dependent: :destroy
  has_many :tasks, dependent: :destroy
  has_many :test_plans, dependent: :destroy
  has_many :follow_up_tasks, dependent: :destroy
  has_many :browser_tasks, dependent: :destroy
  has_many :conversations, dependent: :destroy
  has_many :session_launches, dependent: :destroy
  has_many :agents, dependent: :destroy
  has_many :agent_schedules, dependent: :destroy
  has_many :playbooks, dependent: :destroy
  has_many :mcp_servers, dependent: :destroy
  has_many :mcp_installs, dependent: :destroy
  has_many :knowledge_facts, dependent: :destroy
  has_many :documents, dependent: :destroy

  # Workspace grouping. pyr = per-client iCentris/pyr checkouts; skchakri =
  # personal apps; icentris = the iCentris platform; mobile = Ionic/Capacitor
  # mobile apps; other = anything else.
  CATEGORIES     = %w[pyr skchakri icentris mobile other].freeze
  CATEGORY_ORDER = %w[skchakri pyr icentris mobile other].freeze

  validates :name, presence: true
  validates :slug, presence: true, uniqueness: true,
    format: { with: /\A[a-z0-9][a-z0-9\-_]*\z/, message: "can only use lowercase letters, digits, - and _" }
  validates :category, inclusion: { in: CATEGORIES }, allow_blank: true

  before_validation :derive_slug, on: :create
  # A hand-typed worktree path (the web form) is saved as the repo it is a checkout of.
  before_validation :canonicalize_repo_path, if: :will_save_change_to_repo_path?
  # The form's "Auto" choice arrives as "". Filled in on save rather than before validation,
  # so a form that comes back with errors still says "Auto".
  before_save :assign_category, if: -> { category == "" || (new_record? && category.nil?) }
  after_create :ensure_default_environments!

  # A "client" is a project that is either explicitly pinned (listed) or has real
  # myjira work — tasks, test plans, gaps, or relay (browser) tickets. Projects
  # that exist only to group captured CLI conversations (the sync hook makes one
  # per working dir) are NOT clients; they stay out of the Clients sidebar /
  # projects index and live under Conversations instead. Self-correcting: add any
  # real artifact and it appears; or set listed to pin it in deliberately.
  scope :clients, lambda {
    where(
      "projects.listed = TRUE " \
      "OR EXISTS (SELECT 1 FROM tasks t WHERE t.project_id = projects.id) " \
      "OR EXISTS (SELECT 1 FROM test_plans tp WHERE tp.project_id = projects.id) " \
      "OR EXISTS (SELECT 1 FROM follow_up_tasks f WHERE f.project_id = projects.id) " \
      "OR EXISTS (SELECT 1 FROM browser_tasks b WHERE b.project_id = projects.id)"
    )
  }

  # Archive is an axis orthogonal to `clients`: chain them, e.g.
  # `Project.clients.active` for the sidebar / default index, and
  # `Project.clients.archived` for the "Show archived" view. Archive wins over
  # `listed` — an archived project is hidden from the nav even when pinned.
  scope :active,   -> { where(archived_at: nil) }
  scope :archived, -> { where.not(archived_at: nil) }

  DEFAULT_ENVIRONMENTS = [
    { name: "Development", base_url: nil },
    { name: "Stage",       base_url: nil },
    { name: "Prod",        base_url: nil }
  ].freeze

  # Derive a workspace category from a repo path (the bucketing rule, reused by
  # the backfill migration and on create).
  def self.category_for(repo_path)
    path = repo_path.to_s
    return "pyr"      if path.include?("/platform/clients")
    return "mobile"   if path.include?("/platform/icentris/ionic")
    return "icentris" if path.include?("/platform/icentris")
    return "skchakri" if path.match?(%r{/platform/skchakri|/platform/quapt|/pyr-docker|/platform/aws})
    "other"
  end

  # --- Agent worktrees -------------------------------------------------------

  # An agent's git worktree is a second checkout of a repo, not a project of its
  # own. Two layouts are recognised, by path alone (no git, no shelling out):
  #   <repo>/.claude/worktrees/<name>   Claude Code agent worktrees
  #   <repo>-wq-<n>                     Work Queue runner worktrees
  WORKTREE_INSIDE  = %r{\A(.+?)/\.claude/worktrees/[^/]+}
  WORKTREE_SIBLING = %r{\A(.+?)-wq-\d+(?:/.*)?\z}

  # The repo a path really belongs to: a worktree (or any folder inside one) maps
  # to its parent repo, any other path comes back unchanged (minus a trailing slash). The sibling form is
  # only trusted when the parent is a repo myjira already knows, or one on disk,
  # so a real repo that happens to be named "foo-wq-2" is left alone.
  def self.canonical_repo_path(path)
    return path if path.blank?

    repo = path.to_s.chomp("/")
    if (inside = repo.match(WORKTREE_INSIDE))
      repo = inside[1]
    end
    if (sibling = repo.match(WORKTREE_SIBLING)) && known_repo?(sibling[1])
      repo = sibling[1]
    end
    repo
  end

  def self.worktree_path?(path)
    path.present? && canonical_repo_path(path) != path.to_s.chomp("/")
  end

  def self.known_repo?(path)
    where(repo_path: path).exists? || File.directory?(File.join(path, ".git"))
  end

  # The project that owns a path (a repo root or one of its worktrees): the
  # oldest live project on the canonical repo, so a worktree's own leftover
  # project never wins over its parent.
  def self.for_repo_path(path)
    repo = canonical_repo_path(path)
    return nil if repo.blank?

    where(repo_path: repo).order(Arel.sql("archived_at IS NOT NULL"), :created_at).first
  end

  def self.slug_for_name(name)
    name.to_s.downcase.strip.gsub(/[^a-z0-9]+/, "-").squeeze("-").gsub(/\A-|-\z/, "")
  end

  def worktree?
    self.class.worktree_path?(repo_path)
  end

  def to_param
    slug
  end

  # Guarantee every project has Development / Stage / Prod envs. Development is
  # the default selection on the test-run form. Idempotent — safe to call on
  # existing projects for backfill.
  def ensure_default_environments!
    DEFAULT_ENVIRONMENTS.each do |row|
      next if environments.exists?(name: row[:name])
      base = row[:base_url] || default_base_url
      environments.create!(name: row[:name], base_url: base)
    end
  end

  def default_environment
    environments.find_by(name: "Development") || environments.order(:name).first
  end

  def archived?
    archived_at.present?
  end

  # Retire / restore a project. Archiving hides it from the nav and the default
  # projects index without touching its board or history; unarchiving brings it
  # straight back.
  def archive!
    update!(archived_at: Time.current)
  end

  def unarchive!
    update!(archived_at: nil)
  end

  # Triggerable agents shown for this folder: the ones discovered in its own
  # repo, plus every global skill/agent/command (available everywhere).
  def available_agents
    Agent.enabled.where("agents.project_id = :id OR agents.scope = 'global'", id: id).ordered
  end

  # MCP servers shown for this folder: the ones configured in its own repo
  # (project/local scope), plus every user-scope (global) server.
  def available_mcp_servers
    McpServer.enabled
             .where("mcp_servers.project_id = :id OR mcp_servers.scope = 'user'", id: id)
             .ordered
  end

  def rollup
    {
      tasks: tasks.count,
      open_tasks: tasks.where(status: %w[open in_progress]).count,
      test_plans: test_plans.count,
      open_follow_ups: follow_up_tasks.where(status: %w[open in_progress]).count,
      conversations: conversations.count
    }
  end

  # --- Project memory --------------------------------------------------------

  # How many learned facts ride along in a launch's prompt (the static preamble
  # is always included in full; facts are the most-recently-seen slice).
  MEMORY_FACT_LIMIT = 12

  # The combined "project memory" prepended into every agent launch: the
  # hand-written static preamble plus the top learned facts, as a labelled
  # bullet list. nil when there's nothing to inject (so launches with no memory
  # behave exactly as before — see SessionLaunch.queue!).
  def memory_block
    facts = knowledge_facts.current.limit(MEMORY_FACT_LIMIT).pluck(:body)
    return nil if memory_preamble.blank? && facts.empty?

    parts = ["# Project memory — #{name}"]
    parts << memory_preamble.strip if memory_preamble.present?
    if facts.any?
      parts << "Learned facts about this codebase:"
      parts << facts.map { |b| "- #{b}" }.join("\n")
    end
    parts.join("\n\n")
  end

  # --- Project Board / Autopilot ---------------------------------------------

  # A board launch is considered in flight while it is queued/launching, or while
  # its session is actively running — judged by recent conversation activity (a
  # quiet session is treated as finished) rather than a flat timeout, so the next
  # step starts promptly once an agent goes idle.
  BOARD_LAUNCH_BUSY_WINDOW = 8.minutes

  def board_items
    tasks.unmerged.with_attached_attachments.board_ordered
  end

  # Any board item parked waiting on the human (needs input or plan approval).
  def needs_attention?
    tasks.awaiting_human.exists?
  end

  def attention_count
    tasks.awaiting_human.count
  end

  # Branch agents fork from and target PRs at. Defaults to main when unset.
  def base_branch_or_default
    base_branch.presence || "main"
  end

  # Items grouped by board_state in the board's display order; empty groups dropped.
  # An optional `label:` narrows to items carrying that label (GIN-indexed scope).
  def board_groups(label: nil)
    scope = board_items
    scope = scope.with_label(label) if label.present?
    grouped = scope.group_by(&:board_state)
    Task::BOARD_GROUP_ORDER.filter_map do |state|
      items = grouped[state]
      # in_review is locked to finish-of-development order (oldest first), not the
      # display position — its order must mirror the merge order.
      items = items.sort_by { |t| t.review_ready_at || t.created_at } if state == "in_review" && items
      [state, items] if items.present?
    end
  end

  # Distinct labels across this project's board items — drives the filter chips.
  def board_labels
    tasks.all_labels
  end

  # Next item the autopilot orchestrator should act on. Uses the work-queue order
  # (severity then FIFO), independent of the display `position`, so manual
  # drag-to-reorder on the board never changes what the agents pick up next.
  def next_board_item
    tasks.actionable.board_queue_ordered.first
  end

  def autopilot_runs_today
    autopilot_runs_on == Date.current ? autopilot_runs_count.to_i : 0
  end

  def autopilot_under_cap?
    autopilot_runs_today < autopilot_daily_cap.to_i
  end

  # Autopilot may launch for this project only when enabled, not paused, not
  # globally stopped, and under the daily cap.
  def autopilot_active?
    autopilot_enabled? && !autopilot_paused? && !Setting.autopilot_stopped? && autopilot_under_cap?
  end

  # Returns the in-flight board pipeline launch record (the one currently being
  # actively worked on), or nil when no step is running. Used to identify which
  # specific board item the autopilot is processing right now.
  def current_board_launch
    board_launches = session_launches.where.not(pipeline_step: nil)
    record = board_launches.where(status: %w[pending launching]).order(created_at: :desc).first
    return record if record

    board_launches.where(status: "launched").joins(:conversation)
                  .where("COALESCE(conversations.last_message_at, session_launches.launched_at) >= ?",
                         BOARD_LAUNCH_BUSY_WINDOW.ago)
                  .order(created_at: :desc).first
  end

  # True while a board pipeline step is still running for this project (enforces
  # the one-item-at-a-time guardrail).
  def inflight_board_launch?
    current_board_launch.present?
  end

  # One-item-at-a-time guard: the autopilot picks the next item only when this is
  # false. A dead session's item is returned to the queue by the daemon's
  # session-sync leg (Board::SessionSync) and the launched window self-heals after
  # BOARD_LAUNCH_BUSY_WINDOW of silence, so this can't wedge.
  #
  # The project is busy while EITHER:
  #   1. An in_progress task exists — the agent claimed an item and is working it.
  #   2. Any board session is still live — pending/launching (queued, not yet
  #      spawned) OR launched and recently active (delegated to current_board_launch,
  #      which also bounds it to the busy window). This second leg is what stops a
  #      launched-but-not-in_progress session — most importantly the project-level
  #      review session, which owns no task — from looking idle and letting the next
  #      tick double-launch. Previously board_busy? ignored launched sessions, so
  #      review + a build step (and successive ticks) could run concurrently.
  def board_busy?
    tasks.in_progress.exists? || inflight_board_launch?
  end

  # The open (not-done) board item that is an exact, fingerprint-equal restatement
  # of `title`, or nil. Lets the task-create API collapse duplicate board items at
  # the boundary instead of appending yet another near-identical pending row.
  def open_board_duplicate(title)
    fp = Task.dedup_fingerprint(title)
    return nil if fp.blank?
    tasks.on_board.find { |t| t.dedup_fingerprint == fp }
  end

  # Today's total estimated API spend across this project's launches, in cents
  # (nil costs ignored by SUM). Drives the "$ spent today" board-header figure.
  def spend_today_cents
    session_launches.where(created_at: Time.zone.now.all_day).sum(:estimated_cost_cents)
  end

  # The per-run budget cap as dollars, for the board-header form (blank = uncapped).
  # Round-trips to autopilot_budget_cap_cents so the stored unit stays integer cents.
  def autopilot_budget_cap_dollars
    autopilot_budget_cap_cents && (autopilot_budget_cap_cents / 100.0)
  end

  def autopilot_budget_cap_dollars=(val)
    self.autopilot_budget_cap_cents = val.blank? ? nil : (val.to_f * 100).round
  end

  # Roll the daily counter forward, resetting it on a new day.
  def bump_autopilot_runs!
    today = Date.current
    if autopilot_runs_on == today
      increment!(:autopilot_runs_count)
    else
      update!(autopilot_runs_on: today, autopilot_runs_count: 1)
    end
  end

  private

  def canonicalize_repo_path
    self.repo_path = self.class.canonical_repo_path(repo_path) if repo_path.present?
  end

  def derive_slug
    return if slug.present?
    self.slug = self.class.slug_for_name(name)
  end

  def assign_category
    self.category = self.class.category_for(repo_path)
  end
end
