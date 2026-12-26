module MessageInbox
  # The Claude sessions behind items: at most MAX at once, closed after PAUSE_AFTER of waiting for the
  # person, resumable with the same session id. The relay on the laptop does the tmux work; every
  # ~15 s it posts to /api/v1/message_sessions/jobs what it did and which sessions run, and gets the
  # next jobs. `session_live` is true from the hand-out of a start until the window is known to be gone.
  module Sessions
    MAX = 2
    PAUSE_AFTER = 30.minutes
    SETTLE = 45.seconds   # a session just started may not be in the relay's list yet
    READY = 10.seconds    # how long claude needs before text can be typed into it
    SILENT_START = 3.minutes
    LOCK = 7_731_138
    SEEN_KEY = "message_inbox/relay_seen".freeze
    QUESTION_KINDS = %w[question access finished].freeze
    RESUMED = "The person pressed Resume on the item. Carry on. If you were waiting for an answer, ask again on the item.".freeze

    module_function

    def exchange(results:, alive:)
      Setting.set(SEEN_KEY, Time.current.to_i)
      Array(results).each { |r| file(r.to_h.stringify_keys) }
      check_alive(alive) if alive.is_a?(Array)
      pause_waiting
      dispatch!
      due_jobs
    end

    def relay_seen? = Setting.get(SEEN_KEY).to_i > 90.seconds.ago.to_i

    # Starts queued items while there is room. The lock keeps two requests from both taking the last place.
    def dispatch!
      MessageItem.transaction do
        MessageItem.connection.execute("SELECT pg_advisory_xact_lock(#{LOCK})")
        room = MAX - MessageItem.where(session_live: true).count
        MessageItem.where(status: "queued", session_live: false).order(:queued_at).limit([room, 0].max).lock.each { |item| launch(item) }
      end
    end

    def launch(item)
      item.session_id ||= SecureRandom.uuid
      item.folder ||= "#{CalendarJob.today.iso8601}-#{item.display_subject.parameterize.first(40).gsub(/\A-+|-+\z/, '').presence || 'message'}"
      kind = began?(item) ? "resume" : "start"
      placeholder_conversation(item) if kind == "start"
      item.jobs.create!(kind: kind, text: kind == "start" ? Prompt.new(item).to_s : (item.pending_text || RESUMED))
      item.update!(status: "working", session_live: true, session_begun_at: nil, pending_text: nil, waiting_since: nil, reason: nil, question: nil)
    end

    # Whether claude ever took the prompt: only then is there a conversation to resume.
    def began?(item)
      item.session_ready_at.present? || ConversationMessage.joins(:conversation).exists?(conversations: { session_id: item.session_id })
    end

    # So the session shows under Conversations, titled, before its first turn is captured.
    def placeholder_conversation(item)
      project = item.project || Project.find_or_create_by!(slug: "general") { |p| p.name = "general" }
      Conversation.find_or_create_by!(session_id: item.session_id) do |c|
        c.assign_attributes(project: project, source: "launched", title: "Message: #{item.display_subject}".truncate(80), started_at: Time.current, last_message_at: Time.current)
      end
    end

    def stop(item)
      item.jobs.queued.where(kind: "say").update_all(state: "canceled", updated_at: Time.current)
      item.jobs.create!(kind: "stop") if item.session_live && item.jobs.queued.where(kind: "stop").none?
    end

    # The question stays, so a paused item still says what it was asked.
    def pause(item, reason)
      stop(item)
      item.update!(status: "paused", waiting_since: nil, reason: reason)
    end

    # The clock only runs while the session waits for the person (waiting_since).
    def pause_waiting
      MessageItem.where(status: "needs_me", waiting_since: ..PAUSE_AFTER.ago).find_each do |item|
        item.with_lock { pause(item, "Closed after 30 minutes without your reply. Resume carries on the same session.") if item.status == "needs_me" }
      end
    end

    def ask(item, text, kind:, suggestions: [])
      item.update!(status: "needs_me", waiting_since: Time.current,
                   question: { "text" => text.to_s.strip.truncate(4_000), "kind" => kind, "suggestions" => suggestions, "asked_at" => Time.current.iso8601 })
    end

    # What Claude Code's hooks report about the session. Only watched, never answered: a permission
    # prompt is decided by the person in the Claude app or the terminal.
    def hook(item, event, payload)
      item.with_lock do
        next unless item.session_live && %w[working needs_me].include?(item.status)

        case event
        when "UserPromptSubmit" then item.update!(status: "working", question: nil, waiting_since: nil, session_ready_at: item.session_ready_at || Time.current, session_begun_at: item.session_begun_at || Time.current)
        when "Stop"
          next if item.status == "needs_me" || payload["background_tasks"].present?

          ask(item, payload["last_assistant_message"].presence || "Claude stopped and is waiting for you.", kind: "idle")
        when "PermissionRequest"
          input = payload["tool_input"].to_h
          ask(item, "Claude asks to use #{payload['tool_name']}: #{input['command'] || input['url'] || input['file_path'] || input.to_json}".truncate(1_000), kind: "permission")
        when "PostToolUse"
          item.update!(status: "working", question: nil, waiting_since: nil) if item.question&.dig("kind") == "permission"
        end
      end
    end

    def file(result)
      job = MessageJob.find_by(id: result["id"].to_s, state: "queued") or return
      item = job.message_item
      item.with_lock do
        ok = result["ok"] == true
        job.update!(state: ok ? "done" : "failed", error: result["error"].to_s.truncate(250).presence)
        case job.kind
        when "start", "resume"
          unless ok
            item.update!(session_live: false)
            item.update!(status: "paused", reason: "Couldn't start: #{job.error}") if item.status == "working"
          end
        when "stop" then item.update!(session_live: false) if ok
        when "say" then ask(item, "Your message didn't reach the session: #{job.error}", kind: "idle") if !ok && item.status == "working"
        end
      end
    end

    # alive: [{ tmux, url }], every inbox-* session on the laptop.
    def check_alive(alive)
      windows = alive.filter_map { |w| [w["tmux"], w["url"]] if w.is_a?(Hash) }.to_h
      MessageItem.where(session_live: true).find_each do |item|
        item.with_lock do
          if windows.key?(item.tmux)
            item.update!(session_url: windows[item.tmux]) if windows[item.tmux].present? && windows[item.tmux] != item.session_url
            silent_start(item)
          elsif gone?(item)
            item.update!(session_live: false)
            item.update!(status: "paused", waiting_since: nil, reason: "The session ended.") if %w[working needs_me].include?(item.status)
          end
        end
      end
    end

    def gone?(item)
      last = item.jobs.where(kind: %w[start resume]).order(:created_at).last
      item.jobs.queued.none? && (last.nil? || last.updated_at < SETTLE.ago)
    end

    # Nothing heard since the window opened: claude is probably at a dialog (such as "trust this folder?").
    def silent_start(item)
      last = item.jobs.where(kind: %w[start resume], state: "done").order(:created_at).last
      return unless item.status == "working" && item.session_begun_at.nil? && last && last.updated_at < SILENT_START.ago

      ask(item, "The session opened but hasn't begun. It may be waiting at a question of its own: run “tmux attach -t #{item.tmux}” on the laptop.", kind: "permission")
      item.update!(session_begun_at: Time.current)
    end

    # The oldest job per item, so a stop never overtakes a start; text waits until claude can take it.
    def due_jobs
      MessageJob.queued.includes(message_item: :project).group_by(&:message_item).filter_map do |item, jobs|
        job = jobs.first
        next if job.kind == "say" && (item.session_begun_at.nil? || item.session_begun_at > READY.ago)

        wire(item, job)
      end
    end

    def wire(item, job)
      base = { id: job.id, kind: job.kind, tmux: item.tmux, text: job.text }
      return base unless %w[start resume].include?(job.kind)

      place = item.project ? { path: item.project.repo_path } : { folder: item.folder }
      base.merge(place, session_id: item.session_id, mode: item.permission_mode, settings: SessionSettings.for(item))
    end
  end
end
