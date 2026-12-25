require "test_helper"

# Adding, editing and removing a test case from the plan page.
class TestCasesTest < ActionDispatch::IntegrationTest
  setup do
    @project = Project.create!(name: "Cases", slug: "cases-#{SecureRandom.hex(3)}", repo_path: "/tmp/cases")
    @plan = @project.test_plans.create!(title: "Checkout")
  end

  test "a case can be added, edited and removed" do
    get project_test_plan_path(@project, @plan)
    assert_select "a[href='#{new_project_test_plan_test_case_path(@project, @plan)}']"
    get new_project_test_plan_test_case_path(@project, @plan)
    assert_response :success

    post project_test_plan_test_cases_path(@project, @plan), params: { test_case: { title: "Pays by card", position: 1 } }
    assert_redirected_to project_test_plan_path(@project, @plan)
    kase = @plan.test_cases.find_by!(title: "Pays by card")

    get edit_project_test_plan_test_case_path(@project, @plan, kase)
    assert_response :success
    assert_select "input[name='test_case[title]'][value='Pays by card']"
    patch project_test_plan_test_case_path(@project, @plan, kase), params: { test_case: { title: "Pays by bank" } }
    assert_equal "Pays by bank", kase.reload.title

    assert_difference(-> { @plan.test_cases.count }, -1) { delete project_test_plan_test_case_path(@project, @plan, kase) }
  end

  test "a run of a plan without cases says so instead of showing an empty table" do
    run = @plan.test_runs.create!(status: "running", started_at: Time.current)
    get test_run_path(run)
    assert_select ".empty-t", text: "No cases in this run"
    assert_select "table", 0

    run.test_results.create!(test_case: @plan.test_cases.create!(title: "Pays by card"), status: "pending")
    get test_run_path(run)
    assert_select "table tbody tr", 1
    assert_select ".empty-t", 0
  end

  test "a case without a title comes back with the reason" do
    post project_test_plan_test_cases_path(@project, @plan), params: { test_case: { title: "" } }
    assert_response :unprocessable_entity
    assert_select "input[name='test_case[title]'][aria-invalid='true']"
  end
end
