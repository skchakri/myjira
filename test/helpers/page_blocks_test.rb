require "test_helper"

# The page header, project tabs, empty state and headline numbers used across the app.
class PageBlocksTest < ActionView::TestCase
  setup { @project = Project.create!(name: "Blocks & co", slug: "blocks-#{SecureRandom.hex(3)}", repo_path: "/tmp/blocks") }

  test "page_header puts breadcrumbs, title, description and actions in one place" do
    doc = Nokogiri::HTML5.fragment(view.page_header("Edit", crumbs: [["Projects", "/projects"], "edit"], sub: "Why") { "<b>Go</b>".html_safe })
    assert_equal "Edit", doc.at("h1.page-title").text
    assert_equal "Why", doc.at(".page-sub").text
    assert_equal "Go", doc.at(".page-actions b").text
    crumbs = doc.at("nav[aria-label=Breadcrumb]")
    assert_equal ["/projects"], crumbs.css("a").map { |a| a["href"] }
    assert_equal "edit", crumbs.at("[aria-current=page]").text
    assert_nil Nokogiri::HTML5.fragment(view.page_header("Plain")).at("nav, .page-sub, .page-actions")
  end

  test "project_header marks the current tab, says where you are and tints the page" do
    doc = Nokogiri::HTML5.fragment(view.project_header(@project, :documents))
    assert_equal ["Documents"], doc.css("nav.tabs [aria-current=page]").map(&:text)
    assert_equal view.project_sections(@project).map(&:second), doc.css("nav.tabs a").map(&:text)
    assert_equal "Blocks & co · Documents", doc.at("h1").text
    assert_equal view.project_page_bg(@project), view.content_for(:page_bg)
  end

  test "project_crumbs start at the project and tint the page like its sections" do
    assert_equal [["Projects", projects_path], ["Blocks & co", board_path(@project)], "new"], view.project_crumbs(@project, "new")
    assert_equal view.project_page_bg(@project), view.content_for(:page_bg)
  end

  test "durations are in units people read" do
    { 45 => "45s", 60 => "1m", 846 => "14m", 3600 => "1h", 5400 => "1h 30m", 86_400 => "1d", 100_000 => "1d 3h" }.each do |secs, text|
      assert_equal text, view.short_duration(secs)
    end
  end

  test "a preview is the words of a markdown text, cut and escaped" do
    assert_equal "Problem: slow <b>search</b> on /tasks See docs (https://x.test)",
                 CGI.unescapeHTML(view.preview("**Problem:** slow <b>search</b> on `/tasks`\n\nSee [docs](https://x.test)"))
    assert_no_match(/<b>/, view.preview("<b>bold</b>"))
    assert_equal "abcdefg...", view.preview("abcdefghijklmnop", length: 10)
    assert_equal "", view.preview(nil)
  end

  test "headline numbers are only coloured when there is something to see" do
    doc = Nokogiri::HTML5.fragment(view.stat_strip([["Runs", 3], ["Failed", 0, :fail], ["Blocked", 2, :block]]))
    assert_equal %w[3 0 2], doc.css("dd").map(&:text)
    assert_equal [false, false, true], doc.css("dd").map { |dd| dd["class"].include?("text-[color") }
  end

  test "empty_state says what is missing and what to do" do
    doc = Nokogiri::HTML5.fragment(view.empty_state("No runs yet", "Start one.", icon: "play") { "<a>Start</a>".html_safe })
    assert_equal ["No runs yet", "Start one.", "Start"], [doc.at(".empty-t").text, doc.at(".empty-b").text, doc.at("a").text]
    assert doc.at(".empty-ico svg")
  end
end
