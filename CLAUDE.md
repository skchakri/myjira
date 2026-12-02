# CLAUDE.md

## What this is

myjira is a single-user, **no-auth** local Rails 8.1 app at http://localhost:1200 that tracks work for every project on this machine: the Work Queue (items from the `~/.claude/mods/work-queue` mod), per-project boards with an agent autopilot, captured Claude CLI conversations, the CLI <-> Claude-in-Chrome relay channel, Documents, a calendar of recurring jobs, and test plans/runs. The home page (`/`) is the Inbox: everything waiting on the human. `/api/v1/spec` lists every API endpoint.

**Execution boundary:** myjira is a tracker + relay, not an executor. Real work runs as Claude CLI sessions in the *client project's* folder (cwd = `project.repo_path`) and takes its context from there. Only status, questions and plans cross back over the API. Server-side LLM calls (`Board::Consolidator`, triage via Haiku, `ANTHROPIC_API_KEY`) see item metadata only.

## Commands

Stack: Ruby 3.3.14, Rails 8.1, PostgreSQL (`myjira_development` / `myjira_test` on the shared dev_datastack), Redis db 12, Hotwire, Tailwind v4 (`tailwindcss-rails`), Propshaft, importmap, Minitest 6.

```bash
# Normal runtime: the pyr-myjira container (~/pyr-docker, docker-compose service "myjira")
cd ~/pyr-docker && docker compose up -d myjira    # entrypoint: db:prepare, tailwindcss:watch, work-queue-watch, rails s -p 1200
docker restart pyr-myjira                         # after Gemfile/.env changes (run `docker exec pyr-myjira bundle install` first)
docker exec pyr-myjira bin/rails <cmd>            # migrations / runner against the live dev DB

bin/dev                                           # standalone (Procfile.dev: web, css, queue watcher, runner); defaults to PORT=3000, not 1200

bin/rails test                                    # full suite (runs fine on the host)
bin/rails test test/integration/board_test.rb:LINE  # single test
bin/rubocop                                       # lint (rubocop-rails-omakase)
bin/ci                                            # rubocop + bundler-audit + importmap audit + brakeman (no tests)
bin/brakeman --no-pager

bin/install_commands                              # symlink .claude/commands/board-*.md into ~/.claude/commands
bin/rails board:status | board:enable SLUGS=a,b CAP=n [BASE=2.3] | board:disable | board:stop | board:resume | board:tick
bin/rails work_queue:cleanup_worktrees            # DRY_RUN=1 by default; also rebuild_costs, refresh_delivery, fold_worktrees
bin/rails inbox:summary [PUSH=1]
```

## Testing and verification

- There is **no test CI**. `.github/workflows/ci.yml` only runs brakeman, bundler-audit, importmap audit and rubocop on PRs. Do not wait on or chase PR checks: run the relevant tests + `bin/rubocop` locally, review the diff yourself, and verify the change in the running app at http://localhost:1200 (the container serves the main checkout via bind mount).
- Minitest 6 has **no `minitest/mock`**. Use the `stub(name, value_or_callable) { ... }` helper from `StubSupport` in `test/test_helper.rb` (restores singleton/module methods too). Prefer injecting fakes. Do not add webmock or mocha.
- A fresh worktree needs `config/master.key` copied in (gitignored; encrypted attributes fail without it) and `bin/rails tailwindcss:build` (the build in `app/assets/builds/` is gitignored; without it layout tests fail with "tailwind.css not found").
- Web Push cannot be tested headlessly; it needs a real browser permission grant.

## Architecture

- **Container vs host.** The Rails app runs in a host-networked container that cannot see host repos or run tmux, interactive `claude` sessions or the Chrome bridge (`claude` and `gh` are bind-mounted only for a few one-shot calls). Host-side pieces do that and talk to the API: the session launcher daemon (`~/.claude/bin/myjira_session_launcher.py`, systemd user unit `myjira-session-launcher`), the Work Queue runner (`bin/work-queue-runner`, systemd user unit `myjira-work-queue-runner`), and the CLI hooks/skills in `~/.claude`. See [docs/host-integration.md](docs/host-integration.md).
- **Work Queue** (`app/services/work_queue/`): reads the mod's queue files in `~/.claude/queues/*.json` (`WORK_QUEUE_DIR`). Same schema as the mod; `Store` is read-only, server-side writes go through `QueueWriter` (flock + atomic rename); runner state lives in Redis (`WorkQueue::RunState`). `bin/work-queue-watch` (in the container) pushes changes over Redis pub/sub to Action Cable. `WorkQueue::Supervisor` (the runner) runs up to `WORK_QUEUE_MAX_RUNNING` (4) headless `claude -p` sessions, one git worktree per item, phases plan -> implement -> review.
- **Board + autopilot** (`Task` is the board item; `app/services/board/`, `app/services/autopilot/`): see [docs/board-autopilot.md](docs/board-autopilot.md) and [docs/board/PLAN.md](docs/board/PLAN.md).
- **Board pipeline prompts** live in `.claude/commands/board-*.md` and are symlinked globally by `bin/install_commands`; edit the repo copy and ship by PR. `test/services/board/pipeline_test.rb` asserts every `Board::Pipeline::COMMANDS` entry has a prompt file.
- Other docs: [docs/mcp-manager.md](docs/mcp-manager.md), [docs/self-improvement-agent.md](docs/self-improvement-agent.md), design specs/plans in `docs/superpowers/`.

## Conventions

- UUID primary keys on every table. State columns are strings + constant arrays (`Task::BOARD_STATES`, `ITEM_TYPES`, `BrowserTask::STATUSES`), not Rails `enum`.
- Secrets use Active Record encryption (`encrypts`, e.g. `JiraConnection#api_token`, `McpInstall#env`). Losing `config/master.key` makes them unrecoverable. VAPID keys and other env live in the gitignored repo-root `.env` (dotenv-rails).
- The `in_review` queue is ordered by the immutable `review_ready_at` (finish-of-development order) and must never be reorderable; merge PRs in that order.
- New tinted surfaces must mix against theme tokens with CSS `color-mix(...)`, never a pre-mixed hex. See [docs/frontend-gotchas.md](docs/frontend-gotchas.md).
- Migrations: check for duplicate version prefixes (`ls db/migrate | cut -c1-14 | sort | uniq -d`); parallel agent branches collide often.

## Gotchas

- **No auth, but locked to loopback.** Puma and the container entrypoint bind `127.0.0.1` (`BIND_HOST` to override). `LocalApiProtection` (in `Api::V1::BaseController`) rejects cross-site browser requests, because the API can launch unattended Claude sessions (drive-by RCE otherwise). Header-less CLI/curl callers pass; `MYJIRA_API_TOKEN` is the bearer escape hatch.
- **Host daemons don't hot-reload.** After editing `~/.claude/bin/myjira_session_launcher.py` (not in this repo), `systemctl --user restart myjira-session-launcher.service`; after changing runner code, restart `myjira-work-queue-runner`. Stale processes keep running old code silently. Launcher log: `~/.claude/myjira-launcher/launcher.log`.
- **Stale Tailwind build.** If new classes don't render, the container's watcher died: `docker exec pyr-myjira bin/rails tailwindcss:build`. Classes that appear only inside Stimulus JS strings are never compiled.
- Web forms enforce CSRF; a raw `PATCH` to a non-API route returns 422.
- `Setting.auto_board_tickets` is off on purpose (no board ticket per CLI conversation).
- Board items and Work Queue items span many repos (iCentris/pyr, other client repos); match by `pr_url`/repo before acting on them. Never autopilot client production repos.
