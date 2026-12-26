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

  test "a message from an app opens in that app's admin and can't be answered from Gmail" do
    @item.update!(source: "app", area: "apps", app: "OwnSites", url: "https://ownsites.io/admin?tab=inbox&thread=c1")
    get message_items_path(draft: @item.id)
    assert_select "#message_item_#{@item.id}" do
      assert_select "a[target=_blank][href='https://ownsites.io/admin?tab=inbox&thread=c1']", text: "Open in OwnSites"
      assert_select "form[action$='/draft']", 0
    end
    get message_item_path(@item)
    assert_select "#reply", text: /Answer it in OwnSites/
    assert_select "#reply textarea", 0
    post draft_message_item_path(@item)
    patch draft_message_item_path(@item), params: { draft_id: "d1", text: "Hi", send: 1 }
    assert_match "Answer this one in OwnSites", flash[:alert]
    assert_empty commands
    assert_match "the person sends it from the admin of OwnSites", MessageInbox::Prompt.new(@item).to_s
  end

  test "an app message with an address elsewhere is no link" do
    ["https://ownsites.io.evil.example/admin", "https://evil.example/", "javascript:alert(1)", "https://ownsites.io@evil.example/"].each do |url|
      @item.update!(source: "app", url: url)
      get message_item_path(@item)
      assert_response :success
      assert_select "a.msg-out, #reply a", { count: 0 }, url
    end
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

  test "a Send with a blank still in it is stopped, and the text is kept" do
    patch draft_message_item_path(@item), params: { draft_id: "d1", text: "See you [day]. [Name]", send: 1 }
    assert_equal %w[save_draft], commands
    assert_equal "Not sent. Fill in or remove [day] and [Name], then press Send again.", flash[:alert]
    get message_item_path(@item)
    assert_select "textarea[name=text]", text: "See you [day]. [Name]"
    assert_select ".msg-hint strong", text: "[day] and [Name]"
    patch draft_message_item_path(@item), params: { draft_id: "d1", text: "See you Tuesday [1].", send: 1 }
    assert_equal %w[save_draft send], commands
  end

  test "the App list has a name once, whatever its capitals" do
    MessageInbox::Projects.stub(:names, %w[homey wanderply]) do
      @item.update!(app: "Wanderply")
      get message_item_path(@item)
    end
    assert_equal %w[homey Wanderply], css_select("select[name=app] option").map(&:text) - %w[None]
    assert_select "select[name=app] option[selected]", text: "Wanderply"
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

  def row_actions
    get message_items_path(q: "dental")
    css_select("#message_item_#{@item.id} .msg-acts .btn").map { |b| b.text.strip } - MessageItemsHelper::SNOOZES.values - ["Another time"]
  end

  test "each row offers what fits its status, outside the part that opens the item" do
    @item.update!(draft: nil)
    row = "#message_item_#{@item.id}"
    assert_equal ["Go", "Draft", "Ignore", "Remind me later"], row_actions
    assert_select "#{row} .msg-open form, #{row} .msg-open button", 0
    assert_select "#{row} .msg-acts .tap-link", 0
    @item.update!(status: "working")
    assert_equal ["Draft"], row_actions
    @item.update!(status: "needs_me", question: { "text" => "Which day?", "kind" => "question", "suggestions" => %w[Tue Wed] })
    assert_equal ["Answer", "Draft"], row_actions
    assert_select "#{row}.msg-row-needs .pill", text: "Needs me"
    assert_select "#{row} a[href='#{message_item_path(@item, anchor: 'session')}']", text: "Answer"
    get message_item_path(@item)
    assert_select "#session.msg-card-needs button[name=choice]", 2
    @item.update!(status: "paused", question: nil)
    assert_equal ["Resume", "Draft", "Ignore"], row_actions
    @item.update!(status: "done")
    assert_equal ["Put back in the list"], row_actions
  end

  test "a row's button comes back to the list as it was filtered, and Go from it has normal permissions" do
    get message_items_path(area: "personal", group: "client")
    assert_select "#message_item_#{@item.id} form[action='#{act_message_item_path(@item)}'] input[name='list[area]'][value=personal]"
    act "go", list: { on: 1, area: "personal", group: "client", evil: "x" }
    assert_redirected_to message_items_path(area: "personal", group: "client")
    assert_equal %w[working normal], @item.reload.values_at(:status, :permission_mode)
  end

  test "Go on a row asks which project when it isn't certain" do
    unlabelled = MessageItem.create!(key: "gmail:t3", area: "apps", subject: "Something broke", received_at: Time.current)
    unmatched = MessageItem.create!(key: "gmail:t4", area: "apps", app: "No Such App", subject: "Also broke", received_at: Time.current)
    [unlabelled, unmatched].each do |item|
      get message_items_path
      assert_select "#message_item_#{item.id} details form select[name=project][required]"
      assert_select "#message_item_#{item.id} .msg-acts > form input[name=kind][value=go]", 0
      post act_message_item_path(item), params: { kind: "go", list: { on: 1 } }
      assert_redirected_to message_items_path
      assert_match(/project/, flash[:alert])
      assert_equal "new", item.reload.status
    end
  end

  test "Draft on a row opens the reply under it, with Send and Undo there" do
    list = { on: 1, area: "personal", draft: @item.id }
    row = "#message_item_#{@item.id}"
    get message_items_path(list.except(:on))
    assert_select "#{row} button[name=send]", text: "Send"
    assert_select "#{row} .msg-acts a", text: "Close reply"
    patch draft_message_item_path(@item), params: { draft_id: "d1", text: "Tuesday at 9", send: 1, list: list }
    assert_redirected_to message_items_path(list.except(:on))
    follow_redirect!
    assert_select "#{row} form[action='#{undo_message_item_path(@item)}'] input[name='list[draft]']"
    post undo_message_item_path(@item), params: { list: list }
    assert_redirected_to message_items_path(list.except(:on))

    @item.update!(draft: nil)
    MessageCommand.delete_all
    post draft_message_item_path(@item), params: { list: list }
    follow_redirect!
    assert_select "#{row} #reply [role=status]", text: /writing a draft/
  end
end
