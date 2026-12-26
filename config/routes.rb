Rails.application.routes.draw do
  get "up" => "rails/health#show", as: :rails_health_check

  # Home is the inbox: everything in the Work Queue that is waiting on the person.
  # The projects list stays at /projects ("All projects" under More in the sidebar).
  root "inbox#show"
  get "inbox", to: "inbox#show", as: :inbox

  # Email threads that need the person, shared with Homey (MessageInbox).
  resources :message_items, path: "messages", only: [:index, :show] do
    collection do
      get :skipped
      post :promote
    end
    member do
      post :act
      patch :labels
      post :sender
      post :draft
      patch :draft, action: :save_draft
      post :undo
      post :settle
    end
  end

  # Global full-text search across tasks, follow-ups, captured conversations and
  # test results. Optional ?project_id=<slug|uuid> scopes it to one folder.
  get "search", to: "search#index", as: :search

  # Single cross-project review queue — every in_review item, grouped by project,
  # with the same Approve & merge / Reject actions as the board.
  get "review", to: "reviews#index", as: :review

  # Cross-project approvals inbox — every item parked waiting on the human, split
  # into needs-input and awaiting-approval, with answer / Approve / Request-changes.
  get "approvals", to: "approvals#index", as: :approvals

  # Calendar of every recurring job (myjira schedules, Claude crons/routines,
  # system cron, systemd timers) plus suggestions mined from Claude sessions.
  get  "calendar", to: "calendar#show", as: :calendar
  get  "calendar/items/:type/:id", to: "calendar_jobs#show", as: :calendar_item,
       constraints: { type: /job|schedule/ }
  post "calendar/jobs/:id/promote", to: "calendar_jobs#promote", as: :promote_calendar_job
  post "calendar/jobs/:id/dismiss", to: "calendar_jobs#dismiss", as: :dismiss_calendar_job

  # Web Push subscription registration (one row per browser); DELETE on unsubscribe.
  post   "push_subscriptions", to: "push_subscriptions#create"
  delete "push_subscriptions", to: "push_subscriptions#destroy"

  # Short, stable per-client URLs — pyr-docker links to /c/<client-slug>.
  # Auto-provisions the matching Project on first GET so external callers
  # never hit a 404.
  get "/c",        to: "clients#index", as: :clients
  get "/c/:slug",  to: "clients#show",  as: :client

  resources :projects do
    member do
      patch :color
      patch :archive
      patch :unarchive
    end
    resources :environments, except: [:index]
    resources :tasks, except: [:index] do
      resources :follow_up_tasks, only: [:new, :create], controller: "follow_up_tasks", as: :follow_ups
    end
    resources :test_plans do
      resources :test_cases, except: [:index, :show]
      resources :test_runs, only: [:new, :create, :show]
    end
    resources :follow_up_tasks, only: [:index, :edit, :update, :destroy]
    resources :browser_tasks, only: [:index, :new, :create]
    resources :conversations, only: [:index]
    # Plans / specs / reports / notes — filed by CLI sessions or written here.
    resources :documents
    # Web → launch a new interactive Claude CLI session in this project's repo.
    resources :session_launches, only: [:create]
    # Web → trigger a discovered agent/skill/command (becomes a SessionLaunch),
    # or remove one from this folder's strip.
    resources :agents, only: [:index, :destroy], controller: "agent_triggers" do
      member { post :trigger }
    end
    # Web → have Claude author an agent (create) or analyse the repo and propose
    # several (suggest); each queues a SessionLaunch that writes .claude/agents/.
    resources :agent_builds, only: [:create] do
      collection { post :suggest }
    end
    # Web → schedule a recurring trigger in this project's repo.
    resources :agent_schedules, only: [:create]
    # Web → saved, reusable run recipes; trigger one now or put it on a cron.
    resources :playbooks do
      member do
        post :trigger
        post :schedule
      end
    end
    # Web → add an MCP server (one-click from the catalog, or a custom spec);
    # files an McpInstall the host daemon runs with `claude mcp add`.
    resources :mcp_installs, only: [:create]
    # Turbo-frame source for this folder's configured-server pills — auto-reloads
    # so added/removed servers appear without a full page reload.
    resources :mcp_servers, only: [:index]
  end

  # Project board — the priority queue of typed work items for a folder, plus its
  # autopilot controls. Defined with an explicit :project_id (rather than nested
  # in `resources :projects`) so the helpers are board_path(project) /
  # board_item_path(project, item), and item actions sit cleanly under board/items.
  scope "projects/:project_id" do
    get   "board",                     to: "boards#show",        as: :board
    post  "board/reorder",             to: "boards#reorder",     as: :board_reorder
    post  "board/tick",                to: "boards#tick_now",    as: :board_tick
    patch "board/autopilot",           to: "boards#autopilot",   as: :board_autopilot
    post   "board/items",              to: "boards#create_item",  as: :board_items
    patch  "board/items/:id",          to: "boards#update_item",  as: :board_item
    delete "board/items/:id",          to: "boards#destroy_item", as: :board_item_destroy
    post  "board/items/:id/pick_up",   to: "boards#pick_up",     as: :board_item_pick_up
    post  "board/items/:id/approve",          to: "boards#approve",          as: :board_item_approve
    post  "board/items/:id/request_changes",  to: "boards#request_changes",  as: :board_item_request_changes
    post  "board/items/:id/answer_questions", to: "boards#answer_questions", as: :board_item_answer_questions
    post  "board/items/:id/unmerge",          to: "boards#unmerge",          as: :board_item_unmerge
    post  "board/items/:id/steer",     to: "boards#steer",       as: :board_item_steer
    post  "board/items/:id/run_tests", to: "boards#run_tests",   as: :board_item_run_tests
    post  "board/items/:id/merge",     to: "boards#request_merge", as: :board_item_merge
    post  "board/items/:id/reject",    to: "boards#reject_pr",   as: :board_item_reject
    post  "board/items/:id/resolve_conflicts", to: "boards#resolve_conflicts", as: :board_item_resolve_conflicts
    post  "board/items/:id/continue_session",  to: "boards#continue_session", as: :board_item_continue_session
    post  "board/items/:id/comments",  to: "boards#add_comment", as: :board_item_comments
    get   "board/items/:id/plan",      to: "boards#plan",        as: :board_item_plan
    get   "board/items/:id/pr",        to: "boards#pr",          as: :board_item_pr
    post  "board/items/:id/apply_triage",   to: "boards#apply_triage_suggestion",  as: :board_item_apply_triage
    post  "board/items/:id/dismiss_triage", to: "boards#dismiss_triage_suggestion", as: :board_item_dismiss_triage
    # Per-project "What's New" — the plain-language feed of shipped changes.
    get   "changelog",                 to: "changelogs#show",    as: :project_changelog
    post "jira_imports", to: "jira_imports#create", as: :project_jira_imports
  end

  # Global Jira connection (singleton credentials for ticket import).
  get   "jira/connection/edit", to: "jira_connections#edit",   as: :edit_jira_connection
  patch "jira/connection",      to: "jira_connections#update", as: :jira_connection

  # Global autopilot kill switch — stop/resume every project's pipeline at once.
  post "autopilot/stop_all",   to: "boards#stop_all",   as: :autopilot_stop_all
  post "autopilot/resume_all", to: "boards#resume_all", as: :autopilot_resume_all

  # Schedule lifecycle (pause/resume, run once now, remove).
  resources :agent_schedules, only: [:destroy] do
    member do
      post :toggle
      post :run_now
    end
  end

  # Evaluate a playbook run — record passed/failed against its success criteria.
  resources :playbook_runs, only: [:update]

  # Remove a configured MCP server (files a `claude mcp remove` for the daemon).
  resources :mcp_servers, only: [:destroy]

  # Auto-reloading "Configuring MCP" strip (in-flight installs across projects).
  resources :mcp_installs, only: [] do
    collection { get :active }
  end

  # Launch lifecycle (cancel a queued one; auto-reloading "active launches" strip).
  resources :session_launches, only: [] do
    member { post :cancel }
    collection { get :active }
  end

  # Work Queue: live view of the CLI work-queue mod's items across projects.
  get  "work_queue", to: "work_queue#index", as: :work_queue
  post "work_queue/group", to: "work_queue#group", as: :work_queue_group
  post "work_queue/items", to: "work_queue#create", as: :work_queue_items
  post "work_queue/errands", to: "work_queue#mark_errands", as: :work_queue_errands
  get  "work_queue/projects/:slug", to: "work_queue#project", as: :work_queue_project
  get  "work_queue/settings", to: "work_queue#settings", as: :work_queue_settings
  get  "work_queue/costs", to: "work_queue#costs", as: :work_queue_costs
  get  "work_queue/releases", to: "work_queue_releases#index", as: :work_queue_releases
  post "work_queue/releases/deploy", to: "work_queue_releases#deploy", as: :work_queue_releases_deploy
  patch "work_queue/settings", to: "work_queue#update_settings"
  scope "work_queue/items/:id", constraints: { id: /[^\/]+/ }, as: :work_queue_item do
    post :run, to: "work_queue#run"
    post :run_in_chrome, to: "work_queue#run_in_chrome"
    post :browser, to: "work_queue#browser"
    post :answer, to: "work_queue#answer"
    post :instruct, to: "work_queue#instruct"
    post :follow_ups, to: "work_queue#follow_ups"
    post :errand, to: "work_queue#errand"
    post :merge_pr, to: "work_queue#merge_pr"
    post :merge_chain, to: "work_queue#merge_chain"
    post :ship, to: "work_queue#ship"
    post :deploy, to: "work_queue#deploy"
    post :stop, to: "work_queue#stop"
    post :retry, to: "work_queue#retry_run"
    post :resume, to: "work_queue#resume"
    post :close, to: "work_queue#close"
    post :close_relay_tabs, to: "work_queue#close_relay_tabs"
    post :model, to: "work_queue#model"
    get :detail, to: "work_queue#detail"
  end

  # Every project's documents in one list (the per-project pages stay nested above).
  get "documents", to: "document_library#index", as: :documents

  # Captured Claude CLI conversations (one thread per CLI session).
  resources :conversations, only: [:index, :show] do
    collection { get :live }
    member do
      patch :rename
      post :summarize
      post :command   # web → queue a command for the live session
      get :document   # open a file this session created (?path=…)
    end
  end

  resources :test_runs, only: [:show] do
    member do
      post :complete
      post :execute
      post :playwright_execute
    end
  end

  # Shared CLI ⇄ Claude-in-Chrome relay channel (usually under the "general" project).
  resources :browser_tasks, only: [:index, :show] do
    # Cancel every relay ticket with no activity for a day (optionally ?project_id=).
    collection { post :cancel_stale }
    member do
      post :kickoff
      post :run_in_chrome
      post :complete
      post :cancel
      post :humanize
    end
    resources :browser_messages, only: [:create]
  end

  # Public API (no authentication)
  namespace :api do
    namespace :v1 do
      get "ping", to: "ping#show"
      get "spec",  to: "spec#show"

      # Cross-client overview. Mirrors /c/:slug as JSON for pyr-docker.
      resources :clients, only: [:index, :show], param: :slug

      resources :projects, only: [:index, :show, :create, :update] do
        resources :environments, only: [:index, :show, :create, :update]
        resources :tasks,        only: [:index, :show, :create, :update] do
          member { post :finish } # agent signals "coding done" → fire the test leg
          resources :follow_up_tasks, only: [:index, :create], path: "follow_ups"
          resources :comments, only: [:index, :create]
          # Relay/Claude-in-Chrome uploads screenshots / GIFs captured during a
          # real browser test as base64 (or multipart) → surfaces in changelog.
          resources :attachments, only: [:create], controller: "task_attachments"
        end
        resources :test_plans, only: [:index, :show, :create, :update] do
          resources :test_cases, only: [:index, :create, :update] do
            collection { post :bulk }
          end
          resources :test_runs, only: [:index, :show, :create]
        end
        resources :follow_up_tasks, only: [:index, :create, :update], path: "follow_ups"
        resources :browser_tasks, only: [:index, :create]
        resources :conversations, only: [:index]
        # Plans / specs / reports filed by CLI sessions (POST upserts by slug).
        resources :documents, only: [:index, :show, :create, :update]
      end

      # Same upsert, but the project is resolved from repo_path (any cwd inside
      # the repo) — what `relay doc` calls from an arbitrary project directory.
      post "documents", to: "documents#upsert"

      # Claude CLI conversation capture. The Stop hook posts new turns to sync.
      resources :conversations, only: [:index, :show] do
        collection do
          post :sync
          get :name   # statusline looks up a session's name by session_id
        end
      end

      # Web → live session command channel, keyed by CLI session_id. The
      # `myjira-listen` listener long-polls index and PATCHes back the result.
      # Live sessions (+ recent turns, commands, listener state) for Homey.
      get   "sessions/live",                     to: "live_sessions#index"
      get   "sessions/:session_id/commands",     to: "session_commands#index"
      post  "sessions/:session_id/commands",     to: "session_commands#create"
      patch "sessions/:session_id/commands/:id", to: "session_commands#update"

      # Claude Code HTTP hook receiver — Stop/SubagentStop/PostToolUse payloads
      # from daemon-launched board sessions arrive here in real time.
      post "agent_events", to: "agent_events#create"

      # Slim task lookup for the myjira_block_guard.py PreToolUse hook.
      get "sessions/:session_id/task", to: "session_tasks#show"

      # Host-side launcher daemon: poll for queued launches, report status back.
      resources :session_launches, only: [:update] do
        collection do
          get :pending
          get :to_cancel
          get :to_reap
        end
      end

      # Host-side daemon pushes the .claude agent/skill/command catalogue here.
      resources :agents, only: [] do
        collection { post :sync }
      end

      # Host daemon pushes system cron / systemd timers / Claude crons; a CLI
      # session pushes Claude routines and repetitive-task suggestions.
      resources :calendar_jobs, only: [] do
        collection do
          post :sync
          post :suggestions
        end
      end

      # Host-side daemon ticks this each loop; myjira fires any due schedules.
      resources :agent_schedules, only: [] do
        collection { post :tick }
      end

      # Host-side daemon ticks this each loop; myjira advances each autopilot
      # project's board pipeline by one step (one item at a time). GET status is
      # a read-only snapshot for the board header / debugging.
      post "autopilot/tick",   to: "autopilot#tick"
      get  "autopilot/status", to: "autopilot#status"

      # Host-side daemon: reconcile in_review PRs. GET = what to merge/poll;
      # POST = apply the gh outcomes (merge done, externally merged/closed).
      get  "board/pr_sync", to: "board#pr_sync"
      post "board/pr_sync", to: "board#pr_sync_apply"

      # Host-side daemon: reconcile in_progress items with their CLI tmux session.
      # GET = which items to check; POST = apply `tmux has-session` liveness.
      get  "board/session_sync", to: "board#session_sync"
      post "board/session_sync", to: "board#session_sync_apply"

      # Host-side daemon: poll for queued MCP add/remove requests, report back.
      resources :mcp_installs, only: [:update] do
        collection { get :pending }
      end

      # Host-side daemon pushes the current `claude mcp list` catalogue here.
      resources :mcp_servers, only: [] do
        collection { post :sync }
      end

      resources :test_runs, only: [:show, :update] do
        member do
          patch :complete
        end
        resources :test_results, only: [:index, :update], path: "results"
      end

      # The message inbox: the laptop relay syncs items with Homey and runs their sessions; a session
      # reads its email (brief), asks (question) and is watched through Claude Code's hooks (hook).
      post "message_items/sync", to: "message_items#sync"
      post "message_sessions/jobs", to: "message_sessions#jobs"
      get  "message_items/:id/brief", to: "message_items#brief"
      post "message_items/:id/question", to: "message_items#question"
      post "message_items/:id/hook", to: "message_items#hook"

      # CLI ⇄ Claude-in-Chrome relay. Both sides watch the same thread.
      resources :browser_tasks, only: [:index, :show, :update] do
        member do
          post :kickoff
          patch :complete
          post :cancel
        end
        resources :messages, only: [:index, :create], controller: "browser_messages"
      end
      get "inbox", to: "browser_tasks#inbox"
    end
  end
end
