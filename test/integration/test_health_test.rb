require "test_helper"

# /c: the projects that have test plans, runs or gaps, worst first; the rest are only listed.
class TestHealthTest < ActionDispatch::IntegrationTest
  def project(name) = Project.create!(name: name, slug: "#{name.parameterize}-#{SecureRandom.hex(3)}", repo_path: "/tmp/#{name.parameterize}")

  test "worst project first, untested ones folded away" do
    calm = project("Aaa calm")
    calm.test_plans.create!(title: "Plan")
    gaps = project("Bbb gaps")
    gaps.follow_up_tasks.create!(title: "Slow", kind: "bug", severity: "low", status: "open")
    critical = project("Ccc critical")
    critical.follow_up_tasks.create!(title: "Down", kind: "bug", severity: "critical", status: "open")
    project("Ddd untested")

    get clients_path
    assert_response :success
    assert_select "h1", text: "Test health"
    rows = css_select("table tbody tr td:first-child .font-semibold").map { |n| n.text.strip }
    assert_equal ["Ccc critical", "Bbb gaps", "Aaa calm"], rows & ["Aaa calm", "Bbb gaps", "Ccc critical", "Ddd untested"]
    assert_select "details:not([open])", text: /with no test plans, runs or gaps.*Ddd untested/m
  end
end
