# The project board: a per-folder priority queue of typed work items (task /
# feature / issue / ask) moving through the 8-state board workflow, plus the
# autopilot controls. Live updates ride on Turbo refresh broadcasts to
# [project, :board]; drag-to-reorder and inline edits persist via the actions here.
class BoardsController < ApplicationController
  before_action :set_project, except: [:stop_all, :resume_all]
  before_action :set_task, only: [:update_item, :destroy_item, :pick_up, :steer, :run_tests, :request_merge, :reject_pr, :resolve_conflicts, :continue_session, :add_comment, :plan, :pr, :apply_triage_suggestion, :dismiss_triage_suggestion, :approve, :request_changes, :answer_questions, :unmerge]

  def show
    @active_label = params[:label].to_s.strip.downcase.presence
    @all_labels = @project.board_labels
    @groups = @project.board_groups(label: @active_label)
    @done_count = @project.tasks.where(board_state: "done").count
    @inflight_launch = @project.current_board_launch
  end

  # Persist a drag: `order` is the ids of just the group the item was dropped into,
  # top-to-bottom. We stamp `position` only on those ids, so groups the user never
  # touched stay all-NULL and keep their recency default. An item dragged into a
  # different status group also carries moved_id/moved_state to update its state.
  def reorder
    ids = Array(params[:order]).map(&:to_s)
    Task.transaction do
      if params[:moved_id].present? && Task::BOARD_STATES.include?(params[:moved_state].to_s)
        item = @project.tasks.find(params[:moved_id])
        item.update!(board_state: params[:moved_state])
      end
      ids.each_with_index do |id, i|
        # in_review order is locked to finish-of-development (review_ready_at) — never
        # restamp position for those items, so a drag can't change the merge order.
        @project.tasks.where(id: id).where.not(board_state: "in_review")
                .update_all(position: i + 1, updated_at: Time.current) # rubocop:disable Rails/SkipsModelValidations
      end
    end
    refresh_board!
    head :ok
  end

  def create_item
    attrs = create_params
    # The "just dump context" path: title left blank → derive a placeholder now so
    # the board shows something sensible immediately, and let a triage agent assign
    # the real title/type/priority from the description + images.
    delegate = attrs[:title].blank?
    attrs[:title] = derive_title(attrs[:description]) if delegate

    item = @project.tasks.new(attrs)
    item.board_state = "pending"
    item.source = "web"
    if item.save
      launch = (Board::Pipeline.launch_triage!(item, initiated_by: "web") if delegate && item.has_context?)
      notice = if launch
        "Item added — assigning a title, type & priority from your context. You can edit them anytime."
      else
        "Item added."
      end
      redirect_to board_path(@project), notice: notice
    else
      redirect_to board_path(@project), alert: item.errors.full_messages.to_sentence
    end
  end

  # Inline edits from the board (status dropdown, type, priority, title, plan).
  def update_item
    @task.assign_attributes(update_params)
    @task.plan_updated_at = Time.current if @task.plan_changed?
    @task.save!
    refresh_board! unless @task.saved_change_to_board_state? # model already broadcast that
    if params[:return_to] == "task"
      redirect_to [@project, @task], notice: "Status updated."
    else
      show_result
    end
  end

  # Permanently delete a board item. Associated test plans / follow-ups /
  # comments cascade per the Task model's dependent: options; the model's
  # after_destroy_commit broadcast removes the row live for other viewers.
  def destroy_item
    title = @task.title
    @task.destroy
    redirect_to board_path(@project), notice: "Deleted “#{title}”."
  end

  # Manually hand the item to the next pipeline agent (the same step autopilot
  # would run next), regardless of whether autopilot is enabled.
  def pick_up
    launch = Board::Pipeline.pick_up!(@task, initiated_by: "web")
    if launch
      open_session_in_browser(launch)
      redirect_to board_path(@project), notice: "Queued #{launch.pipeline_step} agent for “#{@task.title}”."
    else
      redirect_to board_path(@project), alert: "Nothing to do for this item (state: #{@task.board_state})."
    end
  end

  # Mid-run steering: inject a one-line correction typed on an in_progress board
  # row into the live CLI session, routed through the *existing* SessionCommand
  # inbox (the same channel the Conversations view + myjira-listen long-poll use).
  # No-op when there's no live session bound or the body is blank — so a stale row
  # racing a finished session can't queue a dangling command.
  def steer
    convo = @task.last_conversation
    body  = params[:body].to_s.strip

    queued = false
    if convo.present? && body.present?
      convo.session_commands.create(body: body, source: "board")
      queued = true
    end

    respond_to do |format|
      format.turbo_stream do
        render turbo_stream: turbo_stream.update("steer_status_#{@task.id}",
          partial: "boards/steer_status",
          locals: { item: @task, queued: queued, no_session: convo.blank? }), status: :ok
      end
      format.html { redirect_to board_path(@project) }
    end
  end

  # Manually trigger the test leg for a finished item (the Run-tests button).
  def run_tests
    run = Board::TestLeg.run!(@task, initiated_by: "web")
    if run
      redirect_to test_run_path(run), notice: "Test run started."
    else
      redirect_to board_path(@project), alert: "No test plan yet for this item — an agent generates one when it finishes."
    end
  end

  # "Approve & merge" on an in_review item: flag it so the host daemon runs
  # `gh pr merge` (the container has no GitHub access) and flips it to done.
  def request_merge
    if @task.request_merge!
      refresh_board!
      redirect_back fallback_location: board_path(@project),
                    notice: "Approved — merging the PR. It moves to Done once GitHub confirms the merge."
    else
      redirect_back fallback_location: board_path(@project),
                    alert: "Can't merge: the item must be in review with an open PR."
    end
  end

  # "Reject" on an in_review item / PR modal: decline the changes. Moves to failed
  # and leaves the PR open on GitHub; an optional reason is logged as a comment.
  def reject_pr
    if @task.reject_pr!(note: params[:reason])
      refresh_board!
      redirect_back fallback_location: board_path(@project), notice: "Rejected — moved to Failed. The PR is left open on GitHub."
    else
      redirect_back fallback_location: board_path(@project), alert: "Can't reject: the item must be in review with an open PR."
    end
  end

  # "Resolve & merge" on an in_review item whose PR has diverged from main: stamp
  # the in-flight guard and queue a Claude CLI agent session to merge origin/main,
  # resolve the conflicts, lint+test, push, and squash-merge. Only actionable while
  # the item is in_review and gh reports the PR CONFLICTING.
  def resolve_conflicts
    if @task.request_conflict_resolution!
      Board::Pipeline.launch_resolve_conflicts!(@task, initiated_by: "web")
      refresh_board!
      redirect_back fallback_location: board_path(@project),
                    notice: "Resolving conflicts — an agent is merging main and re-merging the PR. It moves to Done once it succeeds."
    else
      redirect_back fallback_location: board_path(@project),
                    alert: "Can't resolve: the item must be in review with a conflicting PR."
    end
  end

  # "Continue in CLI" — queue a resume session for an item that already has a
  # prior board pipeline launch. The host daemon picks it up and spawns
  # `claude --resume <session_id>` in a new tmux window.
  def continue_session
    sid = @task.resumable_session_id
    if sid.blank?
      redirect_back fallback_location: board_path(@task.project),
                    alert: "No prior CLI session to continue."
      return
    end

    launch = SessionLaunch.queue!(
      project: @task.project,
      task: @task,
      prompt: "(resume session)",
      model: "default",
      permission_mode: "bypassPermissions",
      source: "resume",
      title: "resume: #{@task.title}".truncate(80)
    )
    launch.update!(resume_of_session_id: sid)

    redirect_back fallback_location: board_path(@task.project),
                  notice: "Resuming the CLI session — open it from Watch CLI once it spawns."
  end

  # Add an append-only note to an item (from the board or task page). Blank bodies
  # are rejected with a flash. Always returns to the task page where the log lives.
  def add_comment
    body = params.dig(:comment, :body).to_s.strip
    if body.present?
      @task.comments.create!(author: "you", body: body)
      redirect_to [@project, @task], notice: "Comment added."
    else
      redirect_to [@project, @task], alert: "Comment can't be blank."
    end
  end

  # Human approved the plan on the task page / approvals inbox. Advance to planned
  # (= approved) and run one orchestrator step now so execution starts promptly.
  def approve
    if @task.approve_plan!
      Autopilot::Orchestrator.run_once(@task.project)
      redirect_to [@project, @task], notice: "Approved — execution queued."
    else
      redirect_to [@project, @task], alert: "Can't approve: the item isn't awaiting approval."
    end
  end

  # Human asked for plan changes. Log the note, bump the version, and resume the
  # planning session in the project folder so it produces a revised plan (which the
  # API re-gates to awaiting_approval).
  def request_changes
    note = params[:note].to_s.strip
    @task.request_changes!(note: note)
    resume_planner!("The user requested plan changes: #{note}\n\n" \
                    "Revise the implementation plan accordingly and PATCH it back " \
                    "(board_state:'planned' — it will be gated to await approval).")
    redirect_to [@project, @task], notice: "Sent back to the planner with your notes."
  end

  # Human answered the planner's questions. Store them and resume the planning
  # session, passing the answers so it can finalize the plan.
  def answer_questions
    # answers is keyed by question id (q1, q2, …); permit exactly the ids this
    # task is asking about (record_answers! coerces values to strings).
    question_ids = Array(@task.pending_questions).filter_map { |q| q["id"].presence }
    @task.record_answers!(params.fetch(:answers, {}).permit(*question_ids).to_h)
    answered = @task.pending_questions.map { |q| "Q: #{q['q']}\nA: #{q['a']}" }.join("\n\n")
    resume_planner!("The user answered your questions:\n\n#{answered}\n\n" \
                    "Finalize the implementation plan and PATCH it back " \
                    "(board_state:'planned' — it will be gated to await approval).")
    redirect_to [@project, @task], notice: "Answers sent — finalizing the plan."
  end

  # Reverse a consolidation: detach this item from its primary so it returns to the
  # board as its own pending item.
  def unmerge
    @task.update!(merged_into_id: nil)
    redirect_back fallback_location: [@project, @task], notice: "Unmerged — back on the board."
  end

  # Plan + PR open in the board's dialog (the #board_modal turbo-frame).
  def plan
    render_dialog "plan"
  end

  def pr
    render_dialog "pr"
  end

  # Apply the instant-triage suggestion chips to the task's actual fields.
  def apply_triage_suggestion
    suggestion = @task.triage_suggestion
    if suggestion.blank?
      redirect_back fallback_location: board_path(@project), alert: "No triage suggestion available."
      return
    end
    attrs = {}
    attrs[:agent_role] = suggestion["agent_role"] if suggestion["agent_role"].present? && @task.agent_role == "unassigned"
    attrs[:priority]   = suggestion["priority"]   if suggestion["priority"].present?
    if suggestion["labels"].present?
      existing = Array(@task.labels)
      attrs[:labels] = (existing + Array(suggestion["labels"])).uniq.first(5)
    end
    attrs[:triage_suggestion] = nil
    @task.update!(attrs)
    refresh_board!
    redirect_back fallback_location: board_path(@project), notice: "Triage suggestion applied."
  end

  # Dismiss the instant-triage suggestion without applying it.
  def dismiss_triage_suggestion
    @task.update!(triage_suggestion: nil)
    refresh_board!
    show_result
  end

  # Manually advance this project's pipeline by one step now (without waiting for
  # the daemon heartbeat). Ignores the enabled flag/cap but stays one-at-a-time.
  def tick_now
    result = Autopilot::Orchestrator.run_once(@project)
    if result
      redirect_to board_path(@project), notice: "Launched #{result[:action]} agent."
    else
      redirect_to board_path(@project), alert: "Nothing to launch (already working, or no actionable item)."
    end
  end

  # Per-project autopilot controls (enable, pause, daily cap). Auto-submitted
  # inline, like the status dropdown.
  def autopilot
    @project.update!(autopilot_params)
    refresh_board!
    show_result
  end

  # Global kill switch.
  def stop_all
    Setting.autopilot_stopped = true
    redirect_back fallback_location: clients_path, notice: "Autopilot stopped across all projects."
  end

  def resume_all
    Setting.autopilot_stopped = false
    redirect_back fallback_location: clients_path, notice: "Autopilot resumed."
  end

  private

  def set_project
    @project = Project.where(slug: params[:project_id]).or(Project.where(id: params[:project_id])).first!
  end

  def set_task
    @task = @project.tasks.find(params[:id])
  end

  def create_params
    params.require(:task).permit(:title, :item_type, :description, :priority, :labels_text, attachments: [], labels: [])
  end

  # A stand-in title from the dump's first meaningful line, shown until the triage
  # agent replaces it. Strips common email/quote noise so it reads cleanly.
  def derive_title(description)
    line = description.to_s.each_line.map(&:strip).find do |l|
      l.present? && !l.start_with?(">", "On ", "From:", "To:", "Subject:", "Sent:", "Date:")
    end
    line = line.to_s.sub(/\ASubject:\s*/i, "")
    line.present? ? line.truncate(80) : "Untitled item"
  end

  def update_params
    params.require(:task).permit(:title, :item_type, :board_state, :agent_role, :priority, :plan, :description, :changelog_summary, :labels_text, labels: [])
  end

  def autopilot_params
    params.require(:project).permit(:autopilot_enabled, :autopilot_paused, :autopilot_daily_cap,
                                    :autopilot_review_enabled, :approval_gate_enabled, :base_branch,
                                    :autopilot_budget_cap_dollars)
  end

  def refresh_board!
    Turbo::StreamsChannel.broadcast_refresh_to([@project, :board])
  end

  # Turbo ignores a refresh broadcast in the tab that caused it, so that tab is sent
  # back to the page it was on (board, kanban or review queue), which morphs in place.
  def show_result
    redirect_back_or_to board_path(@project)
  end

  # A plan or PR link opened by itself (a new tab, a bookmark) lands on the board with the dialog up.
  def render_dialog(name)
    if turbo_frame_request?
      render partial: "boards/#{name}_modal", locals: { project: @project, task: @task }
    else
      redirect_to board_path(@project), flash: { open: request.path }
    end
  end

  # Open the freshly-queued session's transcript so the user can watch it run —
  # mirrors the global "open the relay ticket" convenience.
  def open_session_in_browser(launch)
    # No-op server-side; the redirect notice links the session. Kept as a seam.
    launch
  end

  # Queue a resume of the item's most recent board pipeline session, carrying an
  # instruction as the resume prompt. The host daemon spawns `claude --resume
  # <session_id>` in the project folder, so all context comes from the repo.
  def resume_planner!(instruction)
    sid = @task.resumable_session_id
    return if sid.blank?
    launch = SessionLaunch.queue!(
      project: @task.project,
      task: @task,
      prompt: instruction,
      model: "default",
      permission_mode: "auto",
      source: "resume",
      title: "re-plan: #{@task.title}".truncate(80),
      pipeline_step: "planning"
    )
    launch.update!(resume_of_session_id: sid)
  end
end
