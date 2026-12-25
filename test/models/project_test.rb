require "test_helper"

class ProjectTest < ActiveSupport::TestCase
  test "clients scope includes a project that has work but is not listed" do
    p = Project.create!(name: "Worked", slug: "worked-proj", repo_path: "/tmp/worked")
    p.tasks.create!(title: "do thing")
    assert_includes Project.clients, p
  end

  test "clients scope includes a listed project with no work" do
    p = Project.create!(name: "Pinned", slug: "pinned-proj", repo_path: "/tmp/pinned", listed: true)
    assert_includes Project.clients, p
  end

  test "clients scope excludes an unlisted project with no work" do
    p = Project.create!(name: "Quiet", slug: "quiet-proj", repo_path: "/tmp/quiet")
    refute_includes Project.clients, p
  end

  test "a blank category is worked out from the repo path, a chosen one is kept" do
    p = Project.create!(name: "Cat", slug: "cat-proj", repo_path: "/home/kalyan/platform/skchakri/x", category: "")
    assert_equal "skchakri", p.category
    p.update!(category: "pyr")
    assert_equal "pyr", p.category
    p.update!(repo_path: "/tmp/elsewhere")
    assert_equal "pyr", p.reload.category
    p.update!(category: "")
    assert_equal "other", p.category
    refute p.update(category: "nonsense")
  end

  test "active and archived scopes partition projects by archived_at" do
    live = Project.create!(name: "Live", slug: "live-proj", repo_path: "/tmp/live", listed: true)
    gone = Project.create!(name: "Gone", slug: "gone-proj", repo_path: "/tmp/gone", listed: true)
    gone.archive!

    assert_includes Project.active, live
    refute_includes Project.active, gone
    assert_includes Project.archived, gone
    refute_includes Project.archived, live
  end

  test "clients.active excludes an archived project even when listed" do
    p = Project.create!(name: "Pinned but gone", slug: "pinned-gone", repo_path: "/tmp/pg", listed: true)
    assert_includes Project.clients.active, p
    p.archive!
    refute_includes Project.clients.active, p
    assert_includes Project.clients.archived, p
  end

  test "next_board_item picks the highest-severity, oldest actionable item, ignoring display position" do
    p = Project.create!(name: "Queue", slug: "queue-proj", repo_path: "/tmp/queue")
    # A newer, display-pinned normal item must NOT jump the queue ahead of an urgent one.
    urgent = p.tasks.create!(title: "Urgent", item_type: "task", board_state: "pending",
                             priority: "urgent", created_at: 1.hour.ago)
    normal = p.tasks.create!(title: "Normal pinned", item_type: "task", board_state: "pending",
                             priority: "normal", created_at: 1.minute.ago)
    normal.update_column(:position, 1) # dragged to top of the display

    assert_equal urgent.id, p.next_board_item.id,
                 "the work queue follows severity/FIFO, not the dragged display order"
  end

  test "archive! and unarchive! flip archived_at and archived?" do
    p = Project.create!(name: "Toggle", slug: "toggle-proj", repo_path: "/tmp/toggle")
    refute_predicate p, :archived?

    p.archive!
    assert_predicate p, :archived?
    assert_not_nil p.archived_at

    p.unarchive!
    refute_predicate p, :archived?
    assert_nil p.archived_at
  end

  test "board_busy? is true only when an in_progress item exists" do
    p = Project.create!(name: "P", slug: "p-#{SecureRandom.hex(3)}", repo_path: "/tmp/p")
    assert_not p.board_busy?, "no items → not busy"
    item = p.tasks.create!(title: "Pend", item_type: "task", board_state: "pending")
    assert_not p.board_busy?, "a pending item is not in progress"
    item.update!(board_state: "in_progress")
    assert p.board_busy?, "an in_progress item makes the project busy"
    item.update!(board_state: "in_review")
    assert_not p.board_busy?, "leaving in_progress frees the project"
  end

  test "a waiting item does not make the project busy" do
    p = Project.create!(name: "P", slug: "p-#{SecureRandom.hex(3)}", repo_path: "/tmp/p")
    p.tasks.create!(title: "Wait", item_type: "task", board_state: "waiting")
    assert_not p.board_busy?
  end

  test "board_busy? is true while a launched board session is live even with no in_progress item" do
    p = Project.create!(name: "P", slug: "p-#{SecureRandom.hex(3)}", repo_path: "/tmp/p")
    convo = p.conversations.create!(session_id: "s-#{SecureRandom.hex(4)}", last_message_at: Time.current)
    # A project-level review session owns no task and never flips anything to
    # in_progress — the exact case the old guard missed and double-launched.
    p.session_launches.create!(prompt: "/board-review", status: "launched",
                               session_id: SecureRandom.uuid, repo_path: "/tmp/p",
                               conversation: convo, pipeline_step: "review", launched_at: Time.current)
    assert_not p.tasks.in_progress.exists?, "no in_progress item"
    assert p.board_busy?, "a live launched board session keeps the project busy"
  end

  test "board_busy? frees once a launched session falls outside the busy window" do
    p = Project.create!(name: "P", slug: "p-#{SecureRandom.hex(3)}", repo_path: "/tmp/p")
    stale = Project::BOARD_LAUNCH_BUSY_WINDOW.ago - 1.minute
    convo = p.conversations.create!(session_id: "s-#{SecureRandom.hex(4)}", last_message_at: stale)
    p.session_launches.create!(prompt: "/board-review", status: "launched",
                               session_id: SecureRandom.uuid, repo_path: "/tmp/p",
                               conversation: convo, pipeline_step: "review", launched_at: stale)
    assert_not p.board_busy?, "a long-silent launched session self-heals and no longer wedges the board"
  end

  test "open_board_duplicate matches an exact restatement of an open item and ignores done items" do
    p = Project.create!(name: "P", slug: "p-#{SecureRandom.hex(3)}", repo_path: "/tmp/p")
    p.tasks.create!(title: "Investigate autopilot running three board items at once",
                    item_type: "issue", board_state: "pending")
    dup = p.open_board_duplicate("investigate  autopilot running  THREE board-items at once!!")
    assert_not_nil dup, "punctuation/case/spacing differences still match"

    assert_nil p.open_board_duplicate("Add server-side dedup for board items"), "a genuinely new title is not a dup"
    assert_nil p.open_board_duplicate("   "), "a blank title never matches"

    p.tasks.update_all(board_state: "done")
    assert_nil p.open_board_duplicate("Investigate autopilot running three board items at once"),
               "a done item does not block re-filing"
  end

  # --- memory_block ----------------------------------------------------------
  test "memory_block is nil when there is no preamble and no facts" do
    p = Project.create!(name: "Empty", slug: "empty-mem", repo_path: "/tmp/empty-mem")
    assert_nil p.memory_block
  end

  test "memory_block includes the preamble and the learned facts" do
    p = Project.create!(name: "Mem", slug: "mem-block", repo_path: "/tmp/mem-block",
                        memory_preamble: "Lint with bin/rubocop.")
    KnowledgeFact.record!(project: p, body: "tests in test/ with Minitest")
    block = p.memory_block
    assert_includes block, "Project memory — Mem"
    assert_includes block, "Lint with bin/rubocop."
    assert_includes block, "- tests in test/ with Minitest"
  end

  test "memory_block caps facts at MEMORY_FACT_LIMIT, most recent first" do
    p = Project.create!(name: "Cap", slug: "cap-mem", repo_path: "/tmp/cap-mem")
    base = Time.current
    (Project::MEMORY_FACT_LIMIT + 3).times do |i|
      KnowledgeFact.record!(project: p, body: "fact #{i}")
      p.knowledge_facts.find_by(fingerprint: KnowledgeFact.fingerprint("fact #{i}"))
       .update_column(:last_seen_at, base + i.seconds)
    end
    lines = p.memory_block.scan(/^- /).length
    assert_equal Project::MEMORY_FACT_LIMIT, lines
  end
end
