module MessageInbox
  # This app's half of the exchange with Homey (docs/message-inbox.md in the homey repo). The relay
  # brings what Homey sent and takes the answer back. Each side sends only what the other hasn't
  # acknowledged, applying anything twice changes nothing, and {} means there is nothing to say.
  class Sync
    SKIPPED_KEY = "message_inbox/skipped".freeze
    PROJECTS_KEY = "message_inbox/projects_acked".freeze
    OUTBOX_KEY = "message_inbox/outbox".freeze # whether Homey may send: ready, permission or silent
    SEEN_KEY = "message_inbox/homey_seen".freeze
    BATCH = 50
    CONTENT = %w[source client app unlabelled muted subject summary sender sender_address url messages draft].freeze

    def self.skipped = JSON.parse(Setting.get(SKIPPED_KEY) || "[]")

    def self.outbox = Setting.get(OUTBOX_KEY)
    def self.last_heard = Setting.get(SEEN_KEY)&.then { |at| Time.zone.at(at.to_i) }

    def exchange(body)
      Setting.set(SEEN_KEY, Time.current.to_i)
      Setting.set(OUTBOX_KEY, body["outbox"]) if body["outbox"].present?
      item_acks = rows(body["items"]).filter_map { |row| take_item(row) }.to_h
      event_acks = rows(body["events"]).filter_map { |event| take_event(event) }
      MessageCommand.where(id: Array(body["command_acks"]).map(&:to_s), acked_at: nil).update_all(acked_at: Time.current, updated_at: Time.current)
      body["state_acks"].to_h.each { |key, rev| MessageItem.where(key: key).where("state_acked_rev < ?", rev.to_i).update_all(state_acked_rev: rev.to_i) }
      Setting.set(PROJECTS_KEY, body["projects_ack"]) if body["projects_ack"].present?
      skipped_ack = take_skipped(body["skipped"])
      { item_acks: item_acks, event_acks: event_acks, skipped_ack: skipped_ack, outbox_ack: body["outbox"], states: states, commands: commands, projects: projects }.compact_blank
    end

    private

    def rows(list) = Array(list).grep(Hash)

    # Saved when newer than what is here; acknowledged either way.
    def take_item(row)
      key, rev = row["key"].to_s, row["rev"].to_i
      return if key.blank?

      item = MessageItem.find_or_create_by!(key: key) { |i| i.received_at = row["received_at"] || Time.current }
      item.with_lock do
        next if rev <= item.content_rev

        item.assign_attributes(row.slice(*CONTENT).merge("content_rev" => rev, "received_at" => row["received_at"] || item.received_at))
        item.area = row["area"] if MessageItem::AREAS.key?(row["area"])
        item.priority = row["priority"] if MessageItem::PRIORITIES.include?(row["priority"])
        item.save!
      end
      [key, rev]
    end

    def take_event(event)
      return unless event["id"].to_s.match?(/\A\h{8}(-\h{4}){3}-\h{12}\z/)

      item = MessageItem.find_by(key: event["key"])
      Actions.replay(item, event) if item
      event["id"]
    end

    def take_skipped(skipped)
      return unless skipped.is_a?(Hash) && skipped["digest"].present?

      Setting.set(SKIPPED_KEY, rows(skipped["rows"]).first(300).to_json)
      skipped["digest"]
    end

    def states
      MessageItem.unsent.includes(:project).limit(BATCH).map do |i|
        { key: i.key, rev: i.state_rev, status: i.status, snoozed_until: i.snoozed_until&.iso8601, project: i.project_choice,
          permission_mode: i.permission_mode, session_url: i.safe_session_url, question: i.question, reason: i.reason }
      end
    end

    def commands = MessageCommand.due.limit(BATCH).map(&:as_wire)

    def projects
      names = Projects.names
      digest = Digest::SHA256.hexdigest(names.to_json)
      { digest: digest, names: names } unless digest == Setting.get(PROJECTS_KEY)
    end
  end
end
