require "test_helper"

# The server runs in UTC. What a person reads or types is on their own clock, whose zone the
# calendar sync reports. Late in the evening the two are on different days.
class HostClockTest < ActionView::TestCase
  helper UiHelper
  EVENING = Time.utc(2026, 12, 25, 3, 28) # Thursday 24 December, 20:28 in Denver

  setup do
    CalendarJob.sync!("system_cron", [{ "external_id" => "a", "title" => "t", "cron" => "0 7 * * *", "meta" => { "tz" => "America/Denver" } }])
    travel_to EVENING
  end

  test "times are printed on that clock" do
    assert_equal "Dec 24, 2026 · 20:28", view.format_time(EVENING)
    assert_equal "8:28 PM", view.clock(EVENING)
    assert_equal "Sep 24", view.ago(Time.utc(2026, 9, 25, 3))
    assert_equal ["—", "—", nil], [view.format_time(nil), view.ago(nil), view.clock(nil)]
  end

  test "today is that clock's day" do
    assert_equal Date.new(2026, 12, 24), CalendarJob.today
    assert_equal "Yours · due today", errand(due: Date.new(2026, 12, 24)).label
    assert_equal "Yours · overdue 1d", errand(due: Date.new(2026, 12, 23)).label
  end

  test "a snooze ends at eight in that clock's morning" do
    till = WorkQueue::Errands.snooze_until("1d")
    assert_equal Time.utc(2026, 12, 25, 15), till
    assert_equal "Snoozed until tomorrow", errand(snoozed_until: till).label
  end

  test "a schedule without a zone runs on that clock, and the calendar agrees" do
    project = Project.create!(name: "Clock", slug: "clock", repo_path: "/tmp/clock")
    schedule = project.agent_schedules.create!(prompt: "Sweep", cron: "0 9 * * *")
    assert_equal Time.utc(2026, 12, 25, 16), schedule.next_run_at
    shown = CalendarOccurrences.new(from: EVENING, to: EVENING + 1.day).all.select { |o| o.item == schedule }
    assert_equal ["Fri 09:00"], shown.map { |o| o.at.strftime("%a %H:%M") }
    assert_equal Time.utc(2026, 12, 25, 9), project.agent_schedules.create!(prompt: "UTC", cron: "0 9 * * * UTC").next_run_at
  end

  test "crons in words leave that clock's zone out" do
    assert_equal ["daily · 09:00", "weekdays · 18:30", "Sundays · 00:00", "hourly"],
                 ["0 9 * * * America/Denver", "30 18 * * 1-5", "0 0 * * 0", "0 * * * *"].map { |c| view.cron_words(c) }
    assert_nil view.cron_words("0 9 * * * Asia/Tokyo")
    assert_equal "0 9 8,22 * *", view.cron_humanize("0 9 8,22 * *")
  end

  private

  def errand(**attrs)
    WorkQueue::Flow.new(WorkQueue::Store::Item.new(slug: "app", n: 1, title: "T", status: "blocked", questions: [], log: [], kind: "yours", **attrs))
  end
end
