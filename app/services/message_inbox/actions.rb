module MessageInbox
  # Every click that changes an item's status, whether made here or on Homey. Applied once per event id.
  class Actions
    KINDS = %w[ignore done reopen snooze go answer pause resume].freeze
    NEW_FOLDER = "none".freeze

    # From this app's pages: raises Invalid with words for the person.
    def self.click(item, kind, payload = {}) = new(item).apply(kind, payload, id: SecureRandom.uuid, source: "myjira")

    # From Homey: the click already happened there, so one that no longer fits is kept with its error,
    # and the status and reason sent back settle it.
    def self.replay(item, event)
      new(item).apply(event["kind"], event["payload"], id: event["id"], source: "homey")
    rescue Invalid => e
      MessageEvent.create_or_find_by!(id: event["id"]) { |row| row.assign_attributes(message_item: item, kind: event["kind"], source: "homey", error: e.message.truncate(250)) }
      item.update!(state_rev: item.reload.state_rev + 1, reason: e.message)
    end

    def initialize(item) = @item = item

    def apply(kind, payload, id:, source:)
      raise Invalid, "Unknown action" unless KINDS.include?(kind)
      return if MessageEvent.exists?(id: id)

      payload = payload.to_h.stringify_keys
      @item.with_lock do
        send(kind, payload)
        @item.events.create!(id: id, kind: kind, source: source, payload: payload)
      end
      Sessions.dispatch!
      @item
    end

    private

    def ignore(_) = finish("ignored")
    def done(_) = finish("done")

    def finish(status)
      Sessions.stop(@item)
      @item.update!(status: status, snoozed_until: nil, question: nil, waiting_since: nil, reason: nil)
    end

    def reopen(_)
      return unless MessageItem::HIDDEN.include?(@item.status)

      @item.update!(status: "new", snoozed_until: nil)
    end

    def snooze(payload)
      raise Invalid, "Pause or finish the session first" if @item.session?

      at = begin
        Time.zone.parse(payload["until"].to_s)
      rescue ArgumentError
        nil
      end
      raise Invalid, "Pick a time in the future" unless at&.future?

      @item.update!(status: "snoozed", snoozed_until: at)
    end

    # The only thing that starts a session.
    def go(payload)
      raise Invalid, "This item already has a session" if @item.session?
      raise Invalid, "Pick normal or full permissions" unless MessageItem::MODES.include?(payload["mode"])

      note = payload["note"].to_s.strip.first(4_000).presence
      @item.assign_attributes(permission_mode: payload["mode"], note: note, question: nil, reason: nil, pending_text: nil, snoozed_until: nil)
      choose_project(payload["project"].presence)
      @item.update!(status: "queued", queued_at: Time.current)
    end

    # An explicit choice wins; else the App label's project; no label outside Apps means a new folder.
    def choose_project(choice)
      return @item.assign_attributes(project: nil, no_project: true) if choice == NEW_FOLDER

      wanted = choice || @item.app
      if wanted.present?
        project = Projects.match(wanted) or raise Invalid, "There is no project folder called #{wanted.truncate(60)}. Pick one."
        return @item.assign_attributes(project: project, no_project: false)
      end
      return if @item.project || @item.no_project
      raise Invalid, "Pick a project first" if @item.project_unsure?

      @item.no_project = true
    end

    def answer(payload)
      text = text_of(payload) or raise Invalid, "Write an answer first"
      raise Invalid, "This item has no session to talk to" unless %w[needs_me working].include?(@item.status)
      raise Invalid, "Answer this permission in the Claude app or the terminal" if @item.question&.dig("kind") == "permission"

      return resume_with(text) unless @item.session_live

      @item.jobs.create!(kind: "say", text: "Reply from the item: #{text}")
      @item.update!(status: "working", question: nil, waiting_since: nil)
    end

    def pause(_)
      raise Invalid, "Nothing is running" unless %w[queued working needs_me].include?(@item.status)

      Sessions.pause(@item, "Paused by you.")
    end

    def resume(payload)
      raise Invalid, "This item isn't paused" unless @item.status == "paused"

      resume_with(text_of(payload))
    end

    def resume_with(text)
      @item.update!(status: "queued", queued_at: Time.current, pending_text: text, question: nil, waiting_since: nil, reason: nil)
    end

    def text_of(payload) = payload["text"].to_s.strip.first(4_000).presence
  end
end
