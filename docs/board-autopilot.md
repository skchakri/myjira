# Board and autopilot

Original plan and as-built notes: [board/PLAN.md](board/PLAN.md). Assisted-workflow design: `docs/superpowers/specs/2026-06-30-assisted-board-workflow-design.md`.

## Model

- `Task` is the board item (`GET /projects/:slug/board`, table or kanban; drag order = priority). `ITEM_TYPES` = task/feature/issue/ask; `BOARD_STATES` = pending/planned/in_progress/waiting/hold/in_review/failed/done. Legacy `status` is kept alongside `board_state`.
- Items carry Active Storage attachments (max 20 files / 100 MB). The composer is dump-first: a blank title queues a `triage` launch (`Board::Pipeline.launch_triage!` -> `/board-triage`), which PATCHes a clean title/type/priority. Triage needs `repo_path` and is create-time only.
- Jira import (`app/services/jira/`): paste a Jira Cloud URL; `Jira::Importer` upserts on `tasks.external_ref` (the Jira key), keeps a human-set `board_state` on re-import, and sends Basic auth only to the Jira host. Settings in the singleton `JiraConnection` (encrypted token; a blank form value never wipes it).

## Pipeline

`Board::Pipeline` queues each step as a `SessionLaunch` running a global slash command (`board-plan`, `board-build`, `board-engineer`, `board-debug`, `board-answer`, `board-review`, `board-triage`, `board-resolve-conflicts`) in the project's folder. Prompts live in this repo's `.claude/commands/`. Agents work in their own worktree under `~/.cache/myjira/worktrees/<slug>/<task_id>` off `origin/<base_branch>` (default `main`, per project `base_branch`), open a PR, and PATCH `in_review` or `failed`. `Board::TestLeg` runs the plan headless (`PlaywrightRunnerJob`) and files a relay ticket for a visual check.

**Assisted gate:** the planner parks items in `waiting` with `wait_reason` `needs_input` or `awaiting_approval`; `planned` means *approved*. `Api::V1::TasksController#update` converts any agent-set `planned` into `waiting:awaiting_approval`, so the gate holds even if a prompt forgets. Approve / answer / request changes are `BoardsController` actions; the latter two resume the planner session (`resume_of_session_id`). `/approvals` is the cross-project inbox. `Board::Consolidator` (Haiku) merges related pending items into the oldest (`merged_into_id`, reversible).

**in_review order:** `Task#mark_in_review!` stamps an immutable `review_ready_at`; `/review`, the board's in_review group and `/approvals` order by it ascending, the group is not draggable, and `boards#reorder` rejects in_review ids. Merge in that order.

## Autopilot

Off by default per project. `Autopilot::Orchestrator.tick!` runs on the launcher heartbeat (also `POST /api/v1/autopilot/tick` and the board's "Run next" button). Guardrails: per-project lock + `inflight_board_launch?` (busy = conversation activity within `Project::BOARD_LAUNCH_BUSY_WINDOW`), per-project daily cap and pause, `GLOBAL_MAX_CONCURRENT` (`MYJIRA_AUTOPILOT_MAX_CONCURRENT`, default 20), global kill switch `Setting.autopilot_stopped?`, daily review only after `MYJIRA_REVIEW_HOUR` UTC, items park in `waiting` after `Task::MAX_AUTOPILOT_ATTEMPTS` (2). Fleet control: `bin/rails board:status|enable|disable|stop|resume|tick|import_gaps` (`lib/tasks/board.rake`; `BASE=` sets a non-main base branch).

## PR sync (in_review -> done)

The host daemon does the `gh` calls. It GETs `/api/v1/board/pr_sync` (`to_merge` = items whose "Approve & merge" stamped `merge_requested_at`; `to_poll` = in_review items with a `pr_url` not polled for 5 min), runs `gh pr merge --squash --delete-branch` / `gh pr view`, and POSTs outcomes; `Board::PrSync.apply!` moves merged -> done, closed -> failed, open -> stamps `pr_synced_at`. Merging on GitHub directly also works. If every in_review item has `pr_synced_at` NULL, the daemon is running stale code: restart it. Conflicting PRs get a "Resolve & merge" button (`/board-resolve-conflicts`).

## Runbook: merging many overlapping in_review PRs at once

Board PRs overlap heavily (task.rb, project.rb, board views, schema.rb), so one-by-one merges cascade conflicts.

1. Pause autopilot (`bin/rails board:stop`) to freeze the set. Only take PRs from the repo you mean (match `pr_url`).
2. `git worktree add -b integrate/in-review <dir> origin/main`; copy `config/master.key` in.
3. `git merge --no-edit origin/<branch>` for each, in `review_ready_at` order. Conflicts are almost always additive: keep both sides and fix `do`/`end` balance. For `db/schema.rb` take one side and regenerate at the end. Renumber duplicate migration versions.
4. Run migrations + the full suite against throwaway databases (temporarily point `config/database.yml` at e.g. `myjira_integration_dev` / `_test`, revert before pushing) so you don't clobber the live DB or a running agent's tests. Build Tailwind first.
5. `git push origin HEAD:main` (no squash): each PR's head becomes an ancestor of main, so GitHub marks them all merged.
6. In the live DB, for renumbered migrations whose columns already exist, insert the version into `schema_migrations`; run `db:migrate` for the rest; `docker restart pyr-myjira`.
7. PR sync moves the items to done; resume autopilot.
