require "test_helper"

# Verifies that the shared/_field partial renders required markers, inline
# per-field errors, and consistent input styling across the core CRUD forms.
class SharedFieldPartialTest < ActionDispatch::IntegrationTest
  setup do
    @project = Project.create!(
      name: "Field Partial Test",
      slug: "field-partial-#{SecureRandom.hex(3)}",
      repo_path: "/tmp/field-partial-test"
    )
  end

  # --- Projects form ---

  test "GET new project form shows required asterisk on name field" do
    get new_project_path
    assert_response :success
    assert_select "span[class*=?]", "color-fail-ink", minimum: 1
  end

  test "POST project with blank name re-renders with inline field error" do
    post projects_path, params: { project: { name: "", slug: "", description: "" } }
    assert_response :unprocessable_entity
    # Inline per-field error message (from errors[:name], not the summary)
    assert_select "p[class*=?]", "color-fail-ink"
    assert_match "can&#39;t be blank", response.body
  end

  test "a rejected form names the problem, ties it to the field and keeps the other answers" do
    post projects_path, params: { project: { name: "Kept", slug: "Bad Slug!", category: "" } }
    assert_response :unprocessable_entity
    assert_select "[role=alert]", text: /Not saved\. 1 thing to fix/
    assert_select "input[name='project[name]'][value='Kept']:not([aria-invalid])"
    slug = css_select("input[name='project[slug]'][autofocus][aria-invalid='true']").first
    error, hint = slug["aria-describedby"].split
    assert_select "##{error}", text: /Can only use lowercase letters, digits/
    assert_select "##{hint}", text: /Used in URLs/
    assert_select "select[name='project[category]'] option[selected]", { count: 0 }, "Category must still say Auto"
  end

  test "a new project left on Auto gets its category from the repo path" do
    post projects_path, params: { project: { name: "Auto", slug: "auto-#{@project.slug}", category: "", repo_path: "/home/kalyan/platform/icentris/etl" } }
    assert_response :redirect
    assert_equal "icentris", Project.find_by!(slug: "auto-#{@project.slug}").category
  end

  test "labels and buttons are words, not model and column names" do
    get new_project_environment_path(@project)
    assert_select "label[for='environment_base_url']", text: "Base URL"
    assert_select "main form input[type=submit][value='Create environment']"
    follow_up = @project.follow_up_tasks.create!(title: "Slow", kind: "bug", severity: "low", status: "open")
    get edit_project_follow_up_task_path(@project, follow_up)
    assert_select "main form input[type=submit][value='Save changes']"
    get new_project_playbook_path(@project)
    assert_select "main form input[type=submit][value='Create playbook']"
  end

  test "POST project with valid data succeeds" do
    assert_difference -> { Project.count }, 1 do
      post projects_path, params: { project: { name: "Valid Project #{SecureRandom.hex(3)}" } }
    end
    assert_response :redirect
  end

  # --- Environments form ---

  test "GET new environment form shows required asterisk on name field" do
    get new_project_environment_path(@project)
    assert_response :success
    assert_select "span[class*=?]", "color-fail-ink", minimum: 1
  end

  test "POST environment with blank name re-renders with inline field error" do
    post project_environments_path(@project), params: { environment: { name: "" } }
    assert_response :unprocessable_entity
    assert_select "p[class*=?]", "color-fail-ink"
    assert_match "can&#39;t be blank", response.body
  end

  test "POST environment with valid name succeeds" do
    assert_difference -> { @project.environments.count }, 1 do
      post project_environments_path(@project), params: {
        environment: { name: "Staging-#{SecureRandom.hex(3)}" }
      }
    end
    assert_response :redirect
  end

  # --- Tasks form ---

  test "GET new task form shows required asterisk on title field" do
    get new_project_task_path(@project)
    assert_response :success
    assert_select "span[class*=?]", "color-fail-ink", minimum: 1
  end

  test "POST task with blank title re-renders with inline field error" do
    post project_tasks_path(@project), params: { task: { title: "" } }
    assert_response :unprocessable_entity
    assert_select "p[class*=?]", "color-fail-ink"
    assert_match "can&#39;t be blank", response.body
  end

  test "POST task with valid title succeeds" do
    assert_difference -> { @project.tasks.count }, 1 do
      post project_tasks_path(@project), params: { task: { title: "A valid task title" } }
    end
    assert_response :redirect
  end
end
