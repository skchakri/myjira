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

  # Read once per page: finding the real checkouts looks at the disk.
  def message_projects = @message_projects ||= MessageInbox::Projects.all

  # The item's own label first: Homey may write a project's name with other capitals ("Wanderply").
  def message_app_choices(item)
    [item.app, *MessageInbox::Projects.names].compact_blank.uniq(&:downcase).sort_by(&:downcase)
  end

  # Go never guesses: an app without a project, or a label no checkout matches, is asked about.
  def message_asks_project?(item)
    item.project_unsure? || (item.app.present? && MessageInbox::Projects.match(item.app, message_projects).nil?)
  end

  # Sent along with a click made on the list, so the person comes back to the same list (`draft`: with
  # that item's reply open).
  def message_list_params(list, **changes) = { list: { on: 1, **list.params(draft: list.draft, **changes) } }

  def message_list_fields(back)
    safe_join(back.to_h.fetch(:list, {}).map { |k, v| hidden_field_tag("list[#{k}]", v, id: nil) })
  end

  # Where the reply was opened from: that list, or the item's own page.
  def message_answer_word(item)
    { "finished" => "See the result", "permission" => "See what it asks" }.fetch(item.question&.dig("kind"), "Answer")
  end

  # Where it is read and answered: the app's admin, or the thread in Gmail.
  def message_out_link(item, **options)
    return message_gmail_link(item) unless item.in_app?
    return unless item.app_url

    link_to "Open in #{item.home_app}", item.app_url, target: "_blank", rel: "noopener", class: "msg-out", "aria-label": "Open in #{item.home_app}: #{item.display_subject}, in a new tab", **options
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
