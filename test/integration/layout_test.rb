require "test_helper"

# What every page gets from the layout: a way in for keyboards and screen readers, a way
# around on a phone, messages, and the in-page replacements for browser popups.
class LayoutTest < ActionDispatch::IntegrationTest
  setup do
    @project = Project.create!(name: "Layout", slug: "layout-#{SecureRandom.hex(3)}", repo_path: "/tmp/layout", listed: true)
  end

  test "every page has a language, a title, a skip link and one main heading" do
    [root_path, projects_path, board_path(@project), project_path(@project), documents_path, browser_tasks_path].each do |path|
      get path
      assert_response :success, path
      assert_select "html[lang='en']"
      assert_select "title", text: /\S.* · myjira\z/
      assert_select "body > a.skip-link[href='#main']"
      assert_select "main#main[tabindex='-1']", 1
      assert_select "h1", 1, "#{path} needs exactly one h1"
    end
  end

  test "the menu marks the page you are on" do
    get documents_path
    assert_select "#app-sidebar [aria-current='page']", 1
    assert_select "#app-sidebar a.clink-active[aria-current='page'][href='#{documents_path}']"
  end

  test "phones get a top bar whose button opens the menu" do
    get projects_path
    assert_select "header.sb-topbar" do
      assert_select "button[data-action='sidebar#openDrawer'][aria-controls='app-sidebar'][aria-expanded='false'][aria-label]"
      assert_select "a[href='#{search_path}'][aria-label]"
      assert_select "a[href='#{inbox_path}'][aria-label]"
    end
  end

  test "good news leaves by itself, bad news waits to be read" do
    patch archive_project_path(@project)
    follow_redirect!
    assert_select ".toasts .toast-ok[data-turbo-temporary][role='status'][id][data-toast-after-value='6000']", text: /archived/ do
      assert_select "button[aria-label='Dismiss message']"
    end

    done = @project.tasks.create!(title: "Done already", board_state: "done")
    post board_item_pick_up_path(@project, done)
    follow_redirect!
    assert_select ".toast-error[role='alert']:not([data-toast-after-value])", text: /Nothing to do/
  end

  test "pages that update themselves morph in place instead of jumping to the top" do
    task = @project.tasks.create!(title: "Live")
    [board_path(@project), project_task_path(@project, task), projects_path, review_path].each do |path|
      get path
      assert_select "meta[name='turbo-refresh-method'][content='morph']", 1, path
      assert_select "meta[name='turbo-refresh-scroll'][content='preserve']", 1, path
    end
  end

  test "the shared page scripts are loaded" do
    get projects_path
    pins = JSON.parse(css_select("script[type='importmap']").first.text)["imports"].keys
    %w[confirm_dialog popovers live_refresh].each do |name|
      assert_includes pins, name
      assert_match(/^import "#{name}"$/, Rails.root.join("app/javascript/application.js").read)
    end
  end

  # Browsers block or restyle these, and a blocked one fails silently.
  test "no native popups anywhere in the app" do
    native = /\bwindow\.(?:open|alert|confirm|prompt)\b|(?<![\w.$"'-])(?:alert|confirm|prompt)\(\s*["'`]|\bon(?:click|submit|change)=/
    files = Rails.root.glob("app/{javascript,views}/**/*.{js,erb}")
    found = files.flat_map { |f| f.readlines.grep(native).map { |line| "#{f.relative_path_from(Rails.root)}: #{line.strip}" } }
    assert_empty found
  end
end
