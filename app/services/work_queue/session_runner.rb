require "open3"

module WorkQueue
  # Runs ONE phase of an item as a headless Claude Code process
  # (`claude -p --output-format stream-json`) and streams it into the live log.
  # Follow-ups (answers, permissions, next phase) resume the same Claude
  # session with --resume, each with its own --model / --effort.
  class SessionRunner
    QUESTION_PROTOCOL = <<~TXT.freeze
      You are running headless for the myjira Work Queue; nobody can answer interactive prompts.
      If you need a decision from the person, stop and end your reply with exactly one fenced block:
      ```wq-questions
      [{"q": "question", "options": ["recommended answer", "alternative"]}]
      ```
      Explore the code with the Read, Glob and Grep tools rather than shell pipelines. Scratch files go in /tmp.
      Your working directory is this item's own worktree. Change files only with Edit/Write (never echo or
      redirects). Run git as single plain commands from the working directory, one per call, with no `-C`,
      `cd`, `&&` or pipes: `git add <files>`, `git commit -m "..."`, `git push -u origin HEAD`. Never push
      to main and never force-push.
      Otherwise finish the phase and end with a one-line summary. Never open a PR yourself: the queue opens
      this item's one PR and moves it to review.
      One task is ONE item: never file or suggest follow-up or child items. If the work is big, plan it as
      2-5 coarse steps (not granular) and end the plan phase with one fenced block:
      ```wq-steps
      [{"title": "step", "status": "todo"}, {"title": "Chrome: what to do in the browser", "status": "todo", "browser": true}]
      ```
      Mark a step that needs a real browser with "browser": true. Ask questions with the wq-questions block.
    TXT

    PHASE_PROMPTS = {
      "plan" => "PHASE: plan. Read the codebase and write a short implementation plan for this work item. " \
                "Do not edit files yet. Ask questions only if a decision is genuinely needed.",
      "implement" => "PHASE: implement. Implement the plan in this worktree. Run only the tests for the files you " \
                     "changed, plus lint on those files (the full suite runs once per bundle). Commit (author = the " \
                     "repo's configured user, no co-author lines) and push this branch. Do NOT open a PR.",
      "review" => "PHASE: review. Review the diff of this branch against its base for correctness bugs and missed " \
                  "requirements. Fix small issues and push. End with a line `VERDICT: PASS` or `VERDICT: FAIL - <why>`.",
      "trivial" => "Make this small change, run lint on the files you changed, commit and push this branch. Do NOT open a PR.",
      "relay" => "Use the myjira-relay skill in controller mode (drive Claude-in-Chrome yourself, log to a myjira " \
                 "ticket, ask via the wq-questions block if blocked). Close the Chrome tabs you opened when done."
    }.freeze

    # Bundled items must commit and push their own branch; never main.
    GIT_ALLOWED = ["add", "commit", "push", "status", "diff", "log"].map { |c| "Bash(git #{c}:*)" }.freeze
    # Read-only shell commands, scratch writes under /tmp, and filing plans as myjira docs,
    # so planning never stalls on a prompt nobody can answer.
    RELAY = "#{Dir.home}/.claude/skills/myjira-relay/bin/relay".freeze
    READ_ALLOWED = (%w[ls cat head tail wc grep rg pwd sort uniq diff file stat which].map { |c| "Bash(#{c}:*)" } +
                    ["Bash(git show:*)", "Bash(git branch:*)", "Bash(git rev-parse:*)", "Read", "Glob", "Grep",
                     "Write(//tmp/**)", "Edit(//tmp/**)", "Bash(#{RELAY} doc:*)",
                     "Bash(~/.claude/skills/myjira-relay/bin/relay doc:*)"]).freeze
    GIT_DENIED = ["Bash(git push origin main:*)", "Bash(git push origin HEAD:main:*)", "Bash(git push -f:*)",
                  "Bash(git push --force:*)"].freeze

    DRAIN_WAIT = 2 # seconds to finish reading stderr once claude has exited

    Result = Struct.new(:session_id, :text, :error, :cost, :usage, :denials, :exit_ok, keyword_init: true)

    attr_reader :pid

    def initialize(item, key:, phase:, choice:, cwd:, resume: nil, prompt: nil, allowed: [])
      @item = item
      @key = key
      @phase = phase
      @choice = choice
      @cwd = cwd
      @resume = resume
      @prompt = prompt
      @allowed = allowed
      @parser = Transcript.new
    end

    def command
      cmd = ["claude", "-p", "--output-format", "stream-json", "--verbose", "--model", @choice.model,
             "--effort", @choice.effort, "--permission-mode", "acceptEdits", "--permission-prompts", "none",
             "--append-system-prompt", system_prompt]
      cmd += ["--allowedTools", *GIT_ALLOWED, *READ_ALLOWED, *ProjectEnv.allowed(@cwd), *@allowed]
      cmd += ["--disallowedTools", *GIT_DENIED]
      cmd += ["--resume", @resume] if @resume.present?
      cmd
    end

    def system_prompt = [QUESTION_PROTOCOL, ProjectEnv.briefing(@cwd)].compact_blank.join("\n")

    # The project's own Ruby/Bundler env, not the runner's (see ProjectEnv).
    def env = ProjectEnv.for(@cwd)

    def prompt
      return @prompt if @prompt.present? && @resume.present?

      "#{PHASE_PROMPTS.fetch(@phase)}\n\nWork item ##{@item.n}: #{@item.title}\n\n#{@item.description}\n#{@prompt}".strip
    end

    # Blocks until the process exits. on_spawn receives the pid (for Stop).
    def run(on_spawn: nil)
      emit_note("Phase #{@phase} · #{@choice.model} · effort #{@choice.effort} — #{@choice.reason}", kind: "phase")
      result = Result.new(denials: [], exit_ok: false)
      status = nil
      errors = +""
      Open3.popen3(env, *command, chdir: @cwd, pgroup: true) do |stdin, stdout, stderr, wait|
        @pid = wait.pid
        drain = Thread.new { drain_errors(stderr, errors) }
        # The prompt goes in first: `claude -p` gives up on stdin after 3 seconds, so nothing
        # that can stall (on_spawn writes to Redis) may sit between the spawn and this write.
        send_prompt(stdin)
        report_spawn(on_spawn)
        stdout.each_line { |line| handle(line, result) }
        status = wait.value
        result.exit_ok = status.success?
        # Not an open-ended join: a process claude left behind may still hold the pipe.
        drain.kill unless drain.join(DRAIN_WAIT)
      end
      missing_result(result, status, errors)
    rescue SystemCallError => e
      emit_note("Could not start claude: #{e.message}", kind: "error")
      result.tap { |r| r.error = true }
    end

    # The process ended with no result event (killed, or it exited before its output
    # was read): a failed phase, so it is retried instead of passing as finished.
    # When the process itself failed, its exit status and stderr become the text,
    # so the retry prompt and the item's log say why.
    def missing_result(result, status, errors)
      # Some failures (e.g. an unknown --resume id) do send a result event, with no text in it.
      return result unless result.text.nil? || (result.text.blank? && !status.success?)

      result.text = "claude ended without a result (#{ClaudeCli.failure(status, errors)})" unless status.success?
      emit_note(result.text || "Claude exited without a final result; treating this phase as failed", kind: "error")
      result.tap { |r| r.error = true }
    end

    def handle(line, result)
      d = JSON.parse(line)
      case d["type"]
      when "system"
        result.session_id ||= d["session_id"]
      when "user", "assistant"
        entries = @parser.parse_line(line)
        RunState.append_stream(@key, { "line" => line })
        Broadcaster.run_entries(@key, entries)
      when "result"
        result.session_id = d["session_id"] || result.session_id
        result.text = d["result"].to_s
        result.error = d["is_error"] == true
        result.cost = d["total_cost_usd"].to_f
        result.usage = d["usage"] || {}
        result.denials = Array(d["permission_denials"])
      end
    rescue JSON::ParserError
      nil
    end

    def emit_note(text, kind: "phase")
      entry = Transcript::Entry.new(kind: kind, body: text, at: Time.current.iso8601)
      RunState.append_stream(@key, { "note" => text, "kind" => kind })
      Broadcaster.run_entries(@key, [entry])
    end

    def self.questions_in(text)
      block = text.to_s[/```wq-questions\s*(.+?)```/m, 1]
      return [] unless block

      Array(JSON.parse(block)).filter_map { |q| { q: q["q"].to_s, options: Array(q["options"]).map(&:to_s) } if q.is_a?(Hash) && q["q"].present? }
    rescue JSON::ParserError
      []
    end

    # A big task's plan: 2-5 coarse steps from a ```wq-steps block (first five kept).
    def self.steps_in(text)
      block = text.to_s[/```wq-steps\s*(.+?)```/m, 1]
      return [] unless block

      Array(JSON.parse(block)).filter_map do |s|
        next unless s.is_a?(Hash) && s["title"].present?

        { "title" => s["title"].to_s, "status" => %w[todo doing done].include?(s["status"]) ? s["status"] : "todo" }
          .merge(s["browser"] == true ? { "browser" => true } : {})
      end.first(5)
    rescue JSON::ParserError
      []
    end

    def self.pr_in(text) = text.to_s[%r{https://github\.com/[\w.-]+/[\w.-]+/pull/\d+}]

    private

    def send_prompt(stdin)
      stdin.write(prompt)
      stdin.close
    rescue Errno::EPIPE
      nil # claude quit before reading it; its exit status and stderr say why
    end

    # A run whose pid could not be saved cannot be stopped, so it does not go on.
    def report_spawn(on_spawn)
      on_spawn&.call(@pid)
    rescue StandardError
      begin
        Process.kill("TERM", -@pid)
      rescue Errno::ESRCH
        nil
      end
      raise
    end

    # Copies stderr to the runner journal, naming the item, and keeps the end of it.
    def drain_errors(stderr, kept)
      stderr.each_line do |line|
        text = ClaudeCli.tail(line)
        next if text.empty?

        Rails.logger.warn("[work-queue-runner] #{@key} #{@phase} claude stderr: #{text}")
        kept << text << "\n"
        kept.slice!(0, kept.length - ClaudeCli::STDERR_TAIL) if kept.length > ClaudeCli::STDERR_TAIL
      end
    rescue IOError
      nil
    end
  end
end
