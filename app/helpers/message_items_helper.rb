module MessageItemsHelper
  STATUS_PILL = { "new" => "pill-quiet", "queued" => "pill-quiet", "working" => "pill-run", "needs_me" => "pill-needs", "paused" => "pill-skip",
                  "snoozed" => "pill-skip", "done" => "pill-pass", "ignored" => "pill-skip" }.freeze
  SNOOZES = { "hour" => "In 1 hour", "tonight" => "Tonight", "tomorrow" => "Tomorrow", "monday" => "Monday" }.freeze
  FILTER_WORDS = { "area" => "Area", "client" => "Client", "app" => "App", "priority" => "Priority" }.freeze

  # Always in words; the colour only repeats it.
  def message_status(item) = tag.span(item.status_label, class: "pill #{STATUS_PILL.fetch(item.shown_status)}")

  def message_labels(item)
    safe_join([
      tag.span(item.priority.capitalize, class: "pill #{{ 'critical' => 'pill-fail', 'high' => 'pill-accent' }.fetch(item.priority, 'pill-quiet')}"),
      tag.span(MessageItem::AREAS.fetch(item.area), class: "pill pill-quiet"),
      (tag.span(item.client, class: "pill pill-quiet", title: "Client") if item.client.present?),
      (tag.span(item.app, class: "pill pill-quiet", title: "App") if item.app.present?),
      (tag.span("Which project?", class: "pill pill-accent") if item.project_unsure?),
      (tag.span("Not labelled yet", class: "pill pill-accent") if item.unlabelled)
    ].compact)
  end

  def message_gmail_link(item)
    return unless item.gmail_url

    link_to "Open in Gmail", item.gmail_url, target: "_blank", rel: "noopener", class: "msg-out", "aria-label": "#{item.display_subject}, open in Gmail in a new tab"
  end

  def message_filter_word(field, value)
    return "No #{field}" if value == MessageInbox::List::NONE

    { "area" => MessageItem::AREAS, "priority" => MessageItem::PRIORITIES.index_with(&:capitalize) }.dig(field, value) || value
  end

  # On the person's clock, not the server's UTC.
  def message_snooze_time(choice, custom = nil)
    now = Time.current.in_time_zone(display_zone)
    case choice
    when "hour" then now + 1.hour
    when "tonight" then now.hour < 19 ? now.change(hour: 20) : now + 2.hours
    when "tomorrow" then now.tomorrow.change(hour: 8)
    when "monday" then now.next_occurring(:monday).change(hour: 8)
    when "custom" then begin
      display_zone.parse(custom.to_s)
    rescue ArgumentError
      nil
    end
    end
  end

  def messages_waiting = @messages_waiting ||= MessageItem.listed.group(:status).count
end
