module MessageInbox
  # The reply on an item as this app shows it: Homey's draft, plus clicks made here that haven't
  # reached Homey yet. Homey sends the mail and enforces that one Send is at most one email.
  class Draft
    LOST_AFTER = 3.minutes
    WRITE_WITHIN = 10.minutes # the same limits as Homey's MessageDraft
    EDITABLE = %w[ready failed draft_failed].freeze
    BLANK = /\[[^\[\]]*[[:alpha:]][^\[\]]*\]/ # what Claude leaves to fill in, "[date]"; Homey refuses to send it too

    def initialize(item)
      @item = item
      @data = item.draft || {}
    end

    %w[id text to note error].each { |f| define_method(f) { @data[f] } }

    def held = defined?(@held) ? @held : (@held = @item.held_send)
    def sent_at = time("sent_at")

    # holding (Undo works) and leaving (on its way to Homey) exist only here; the rest is Homey's.
    def status
      return (held.release_at.future? ? "holding" : "leaving") if held
      return "requested" if @item.waiting_command?("draft")
      return if @data.empty?
      return "unknown" if @data["status"] == "sending" && time("sending_at")&.before?(LOST_AFTER.ago)
      return "draft_failed" if @data["status"] == "requested" && time("requested_at")&.before?(WRITE_WITHIN.ago)

      @data["status"]
    end

    def self.blanks(text) = text.to_s.scan(BLANK).map { |b| b.squish.truncate(60) }.uniq
    def blanks = self.class.blanks(text_shown)

    def editable? = EDITABLE.include?(status)
    def text_shown = held ? held.payload["text"] : (unsent_edit || text)

    private

    def unsent_edit = @item.commands.where(kind: "save_draft", acked_at: nil, canceled_at: nil).order(:created_at).last&.payload&.dig("text")
    def time(field) = @data[field].presence && Time.zone.parse(@data[field])
  end
end
