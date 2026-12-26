# Host integration

The Rails app runs in the host-networked `pyr-myjira` container (`~/pyr-docker/docker-compose.yml`, `Dockerfile.myjira`, `entrypoint-myjira.sh`). The repo is bind-mounted at `/rails`. The container cannot see host repos, run tmux or interactive `claude` sessions, or reach the Claude-in-Chrome bridge socket, so host-side processes do that work and talk to the API on `localhost:1200`. None of these host files are in this repo.

| Piece | Where | Does |
|---|---|---|
| Session launcher daemon | `~/.claude/bin/myjira_session_launcher.py`, systemd user unit `myjira-session-launcher` | Spawns Claude sessions in tmux, syncs agents/MCP servers/calendar, sends the heartbeat (schedules, autopilot, PR sync) |
| Work Queue runner | `bin/work-queue-runner`, systemd user unit `myjira-work-queue-runner` (host, so relays reach Chrome) | Runs Work Queue items headlessly (`WorkQueue::Supervisor`) |
| Work Queue watcher | `bin/work-queue-watch`, started by the container entrypoint | Watches `~/.claude/queues` + transcripts, broadcasts via Redis |
| Conversation sync hook | `~/.claude/hooks/myjira_conversation_sync.py` (UserPromptSubmit + Stop hooks in `~/.claude/settings.json`) | Pushes CLI turns to `POST /api/v1/conversations/sync` |
| Skills | `~/.claude/skills/myjira-*` (relay, flow, listen, report-gap, task, test-plan, test-run) | curl recipes against the API |

Python does not hot-reload: after editing the launcher, `systemctl --user restart myjira-session-launcher.service`. Check for a stale process by comparing the file mtime with `ps -o lstart`. Logs: `~/.claude/myjira-launcher/launcher.log` or `journalctl --user -u myjira-session-launcher`. Dry run: `MYJIRA_LAUNCHER_DRYRUN=1`. `SessionLaunch.launcher_alive?` (a Redis key) tells the UI whether it is polling.

## Session launches

Web form / agent trigger / schedule -> `SessionLaunch.queue!` creates a `pending` launch plus a placeholder `Conversation` sharing a generated `session_id`. The daemon polls `GET /api/v1/session_launches/pending`, spawns `claude --session-id <uuid>` in a tmux window with `-c <repo_path>`, and PATCHes the status back. Because the session uses that id, the sync hook fills the placeholder conversation live.

- The untrusted prompt is never interpolated into a shell: the daemon writes it to a file and the tmux command reads `"$(cat file)"`.
- `bypassPermissions` shows an interactive accept dialog; the daemon answers it (`accept_bypass_dialog`).
- systemd gives the daemon a minimal PATH, so it prepends the newest nvm node bin for spawned windows; without node the capture hooks fail silently and conversations stay empty.
- Only projects with a known `repo_path` can launch.

## Daemon sync legs

- **Agents**: walks each repo's `.claude/{agents,skills,commands}` + global ones every `MYJIRA_AGENT_SCAN` s (300) -> `POST /api/v1/agents/sync` (full-set upsert, vanished files disabled). Skips a repo whose `.claude` resolves to `~/.claude`.
- **Schedules / autopilot**: heartbeat `POST /api/v1/agent_schedules/tick` every `MYJIRA_SCHED_TICK` s (60). `AgentSchedule` crons are parsed with fugit; due rows are locked, fired and advanced. `Autopilot::Orchestrator.tick!` piggybacks on the same tick.
- **PR sync**: `GET/POST /api/v1/board/pr_sync`, see [board-autopilot.md](board-autopilot.md).
- **MCP**: polls `GET /api/v1/mcp_installs/pending`, runs `claude mcp add/remove`, re-syncs `POST /api/v1/mcp_servers/sync` right after. See [mcp-manager.md](mcp-manager.md). `claude mcp add`'s `-e`/`--header` are variadic, so the server name must come before them: `add [-s scope] <name> [-e K=V ...] -- <cmd> [args]`; http: `add --transport http [-s scope] <name> <url> [--header "H: v"]`. Always pass `-s`.
- **Calendar**: pushes system cron, systemd timers and `.claude/scheduled_tasks.json` to `POST /api/v1/calendar_jobs/sync` (full set per source). Claude cloud routines can only be read from a CLI session, which pushes them with `source=claude_routine`. Suggestions go to `/api/v1/calendar_jobs/suggestions` (never pruned); scheduling one creates a paused `AgentSchedule`.

## Message inbox (`/messages`)

Email threads that need the person, shared with Homey (home server). Homey owns the messages, labels and replies; myjira owns the status and the Claude sessions (`app/services/message_inbox/`). The exchange is described in `docs/message-inbox.md` in the homey repo. Homey's laptop relay (`homey-sessions`, not the launcher daemon) carries it every ~15 s and also does the tmux work for these sessions: `POST /api/v1/message_items/sync` and `POST /api/v1/message_sessions/jobs`.

- Only a Go click starts a session. `MessageInbox::Sessions`: at most 2 at once, closed after 30 minutes of waiting for the person, resumed with the same session id.
- A session is started with its own settings file (`SessionSettings`): "ask" rules that prompt even with full permissions, and HTTP hooks to `/api/v1/message_items/:id/hook` that tell the item whether it is working or waiting.
- Email text is untrusted: it is never in the prompt, a command line or the settings. The session fetches it from `/api/v1/message_items/:id/brief`, marked as such.

## Conversation capture

`Conversation` is keyed by CLI `session_id` (one per session, never per directory) and belongs to a project resolved from the cwd's git root. `ConversationMessage` dedups on `ext_id` (transcript uuid + block suffix). The hook keeps a per-session byte cursor in `~/.claude/myjira-sync/`, takes a non-blocking flock so concurrent hook runs bail, skips cwd `/rails`, and always exits 0. Hook config is read at session start, so hook edits only affect new sessions. Recent branches and per-branch PRs are gathered host-side by the hook (`git for-each-ref`, `gh pr list`, throttled 90 s) because the container can't read host repos; absent payload keys never wipe stored values. Backfill: `~/.claude/hooks/myjira_backfill.py [--dry-run]`.

## Relay channel (CLI <-> Claude-in-Chrome)

`BrowserTask` (a ticket, normally in the seeded `general` project) + `BrowserMessage` (role cli/browser/user/system). `BrowserTask#advance_for!` moves the status on each message: `queued -> dispatched -> in_progress <-> needs_input -> responded -> done` (+ `failed`, `cancelled`). API: `POST /api/v1/projects/general/browser_tasks`, `POST /api/v1/browser_tasks/:id/kickoff`, `GET /api/v1/browser_tasks/:id?wait=25&since=<cursor>` (long-poll, max 30 s), `POST .../messages`, `PATCH .../complete`, `GET /api/v1/inbox?for=cli|browser`. Driven by the `myjira-relay` skill (controller mode by default).

## Documents

`/projects/<slug>/documents`: `Document` + `DocumentRevision` (upsert by slug; every edit snapshots the previous version). `POST /api/v1/documents` resolves the project by the longest `repo_path` prefix of the given path, so a cwd works. CLI: `~/.claude/skills/myjira-relay/bin/relay doc "<title>" <file|-> --kind plan|spec|report|note`.

## API conventions

Unauthenticated; create/update responses include a `next_steps` block. Slugs are `[a-z0-9-_]`, unique per project; `POST /api/v1/projects` upserts by slug. Full list: `GET /api/v1/spec`.
