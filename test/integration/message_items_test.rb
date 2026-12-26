require "test_helper"

class MessageItemsTest < ActionDispatch::IntegrationTest
  setup do
    @item = MessageItem.create!(key: "gmail:t1", area: "personal", client: "Dentist", priority: "medium", subject: "Move your <b>appointment</b>", summary: "Asks for a new time",
                                sender: "Bright Dental", sender_address: "desk@dental.example", url: "https://mail.google.com/mail/u/0/#all/t1", received_at: 1.hour.ago,
                                messages: [{ "id" => "m1", "from_email" => "desk@dental.example", "received_at" => 1.hour.ago.iso8601, "body" => "<script>x</script> https://evil.example" }],
                                draft: { "id" => "d1", "status" => "ready", "text" => "Tuesday works", "to" => "desk@dental.example" })
    MessageItem.create!(key: "gmail:t2", area: "apps", app: "Homey", client: "Dr. Rao", priority: "critical", subject: "Site down", received_at: 2.hours.ago)
  end

  def act(kind, **params) = post(act_message_item_path(@item), params: { kind: kind, **params })
  def commands = MessageCommand.order(:created_at).pluck(:kind)

  test "the list: status in words, labels, Gmail link, filters, groups, search" do
    get message_items_path
    assert_select ".msg-row", 2
    assert_select ".msg-row:first-of-type .msg-title", text: "Site down"
    assert_select "#message_item_#{@item.id}" do
      assert_select ".pill", text: "New"
      assert_select "a[target=_blank][href^='https://mail.google.com/']"
    end
    get message_items_path(area: "apps", priority: "critical")
    assert_select ".msg-row", 1
    get message_items_path(group: "app")
    assert_select ".msg-group h2", text: /Homey\s+1/
    act "done"
    get message_items_path
    assert_select ".msg-row", 1
    get message_items_path(q: "dental")
    assert_select ".msg-row .pill", text: "Done"
  end

  test "email text is escaped and its links aren't clickable" do
    get message_item_path(@item)
    assert_response :success
    assert_select ".msg-body script", 0
    assert_select "a[href*='evil.example']", 0
    assert_match "&lt;script&gt;", response.body
  end

  test "ignore offers always ignoring; remind me later hides until due" do
    act "ignore"
    follow_redirect!
    assert_select "form[action='#{sender_message_item_path(@item)}']"
    post sender_message_item_path(@item), params: { mute: 1 }
    assert_equal %w[mute], commands
    act "reopen"
    act "snooze", at: "hour"
    assert_equal "snoozed", @item.reload.status
    travel 61.minutes
    get message_items_path
    assert_select "#message_item_#{@item.id} .pill", text: "New"
  end

  test "a Send can be undone for ten seconds, and pressed only once" do
    get message_item_path(@item)
    assert_select "textarea[name=text]", text: "Tuesday works"
    2.times { patch draft_message_item_path(@item), params: { draft_id: "d1", text: "Tuesday at 9", send: 1 } }
    assert_equal 1, MessageCommand.where(kind: "send").count
    get message_item_path(@item)
    assert_select "form[action='#{undo_message_item_path(@item)}']"
    post undo_message_item_path(@item)
    assert_not_nil MessageCommand.find_by(kind: "send").canceled_at
    get message_item_path(@item)
    assert_select "textarea[name=text]", text: "Tuesday at 9"

    patch draft_message_item_path(@item), params: { draft_id: "d1", text: "Tuesday at 9", send: 1 }
    travel 11.seconds
    post undo_message_item_path(@item)
    assert_match "Too late", flash[:alert]
    assert_equal 1, MessageCommand.due.where(kind: "send").count
  end

  test "sending says when permission is missing, and an unknown outcome is never sendable" do
    Setting.set(MessageInbox::Sync::OUTBOX_KEY, "permission")
    get message_item_path(@item)
    assert_select "button[name=send][disabled]"
    assert_match "Permission needed", response.body
    @item.update!(draft: @item.draft.merge("status" => "sending", "sending_at" => 5.minutes.ago.iso8601))
    get message_item_path(@item)
    assert_match "may or may not have been sent", response.body
    patch draft_message_item_path(@item), params: { draft_id: "d1", text: "x", send: 1 }
    assert_equal 0, MessageCommand.count
  end

  test "labels are corrected here and sent to Homey to remember" do
    patch labels_message_item_path(@item), params: { area: "personal", client: "Bright", priority: "low", app: "" }
    assert_equal %w[Bright low], @item.reload.values_at(:client, :priority)
    assert_equal({ "area" => "personal", "client" => "Bright", "app" => "", "priority" => "low" }, MessageCommand.sole.payload)
    patch labels_message_item_path(@item), params: { area: "work", priority: "low" }
    assert_equal "personal", @item.reload.area
  end

  test "go, a question over the API, the answer, pause and resume" do
    act "go", mode: "normal"
    @item.reload
    assert_equal "working", @item.status
    api = "/api/v1/message_items/#{@item.id}"
    get "#{api}/brief"
    assert_match "https://evil.example", response.body
    post "#{api}/question", params: { kind: "question", text: "Which day?", suggestions: ["Tue"] }, as: :json
    assert_response :unprocessable_entity
    post "#{api}/question", params: { kind: "access", what: "the calendar" }, as: :json
    assert_response :unprocessable_entity
    post "#{api}/question", params: { kind: "question", text: "Which day?", suggestions: %w[Tue Wed] }, as: :json
    assert_response :success

    get message_item_path(@item)
    assert_select ".msg-card-needs button[name=choice][value=Tue]", text: /recommended/
    act "answer", choice: "Wed"
    assert_equal "Reply from the item: Wed", @item.jobs.order(:created_at).last.text
    act "pause"
    get message_item_path(@item)
    assert_select "button", text: "Resume"
    assert_select ".pill", text: "Paused"
  end

  test "the relay's endpoints answer, and hooks from another session are ignored" do
    post "/api/v1/message_items/sync", params: { items: [] }, as: :json
    assert_response :success
    act "go", mode: "normal"
    post "/api/v1/message_sessions/jobs", params: { results: [], alive: [] }, as: :json
    assert_equal "start", response.parsed_body["jobs"].sole["kind"]
    post "/api/v1/message_items/#{@item.id}/hook", params: { hook_event_name: "Stop", session_id: "other" }, as: :json
    assert_equal [{}, "working"], [response.parsed_body, @item.reload.status]
    post "/api/v1/message_items/#{@item.id}/hook", params: { hook_event_name: "Stop", session_id: @item.session_id, last_assistant_message: "Done?" }, as: :json
    assert_equal "needs_me", @item.reload.status
    post "/api/v1/message_items/#{@item.id}/question", params: {}, headers: { "Origin" => "https://evil.example" }, as: :json
    assert_response :forbidden
  end

  test "skipped mail can be added" do
    Setting.set(MessageInbox::Sync::SKIPPED_KEY, [{ id: "s1", from: "Shop", subject: "Sale", summary: "20% off", at: Time.current.iso8601 }].to_json)
    get skipped_message_items_path
    assert_select ".msg-row", text: /Sale/
    post promote_message_items_path, params: { message_id: "s1" }
    assert_equal %w[promote], commands
  end
end
