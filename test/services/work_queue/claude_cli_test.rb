require "test_helper"

# How the runner hands prompts to `claude -p`, checked against a fake CLI.
class WorkQueueClaudeCliTest < ActiveSupport::TestCase
  setup { @dir = Dir.mktmpdir("wq-cli") }
  teardown { FileUtils.rm_rf(@dir) }

  # A stand-in `claude` written in sh.
  def fake_claude(body)
    path = File.join(@dir, "claude")
    File.write(path, "#!/bin/sh\n#{body}\n")
    File.chmod(0o755, path)
    path
  end

  def call(bin, prompt = "secret prompt", log: StringIO.new)
    WorkQueue::ClaudeCli.print(prompt, label: "router", model: "claude-haiku-5-5", schema: { type: "object" },
                                       bin: bin, logger: ActiveSupport::Logger.new(log))
  end

  test "the prompt is the last argument, after --, and stdin is closed and empty" do
    bin = fake_claude(<<~SH)
      printf '%s\\n' "$@" > "#{@dir}/args"
      cat > "#{@dir}/stdin"
      echo ok
    SH
    assert_equal [ "ok\n", true ], call(bin, "- line one\n--not-a-flag")
    assert_includes File.read(File.join(@dir, "args")), "--permission-mode\ndontAsk\n--\n- line one\n--not-a-flag\n"
    assert_equal "", File.read(File.join(@dir, "stdin"))
  end

  test "a failed call is logged with the caller's name and stderr, never the prompt" do
    log = StringIO.new
    _, ok = call(fake_claude("echo 'Error: boom' >&2; exit 3"), log: log)
    assert_not ok
    assert_includes log.string, "[work-queue-runner] router claude call failed (exit 3: Error: boom)"
    assert_not_includes log.string, "secret prompt"
  end

  test "an error reported only on stdout is logged" do
    log = StringIO.new
    call(fake_claude(%(echo '{"is_error":true,"result":"Not logged in"}'; exit 1)), log: log)
    assert_includes log.string, "Not logged in"
  end

  test "a missing binary is a logged failure, not an exception" do
    log = StringIO.new
    assert_equal [ "", false ], call(File.join(@dir, "nope"), log: log)
    assert_includes log.string, "router claude call failed"
  end

  test "a failed router call says so in the reason for the table default" do
    item = Struct.new(:title, :description, :key).new("t", "d", "k:1")
    choice = WorkQueue::Router.new(runner: ->(_) { [ "", false ] }).choose(item, "plan")
    assert_equal [ "table", "routing table default (router call failed)" ], [ choice.source, choice.reason ]
  end

  test "the session prompt is on stdin before the pid is reported" do
    got = File.join(@dir, "got")
    bin = fake_claude(%(cat > "#{got}.part"; mv "#{got}.part" "#{got}"\necho '{"type":"result","result":"done"}'))
    seen = nil
    on_spawn = lambda do |_pid|
      200.times do
        break if File.exist?(got)

        sleep 0.01
      end
      seen = File.exist?(got) && File.read(got)
    end
    runner = session(bin)
    result = runner.run(on_spawn: on_spawn)
    assert_equal runner.prompt, seen
    assert_equal [ true, "done" ], [ result.exit_ok, result.text ]
  end

  test "a session that dies without a result reports its stderr" do
    result = session(fake_claude("cat > /dev/null; echo 'Error: Input must be provided' >&2; exit 1")).run
    assert_equal [ false, true ], [ result.exit_ok, result.error ]
    assert_equal "claude ended without a result (exit 1: Error: Input must be provided)", result.text
  end

  test "a session that quits without reading a large prompt still reports why" do
    result = session(fake_claude("echo 'bad flag' >&2; exit 2"), description: "x" * 1_000_000).run
    assert_equal "claude ended without a result (exit 2: bad flag)", result.text
  end

  test "a failed session whose result event has no text reports its stderr" do
    bin = fake_claude(%(cat > /dev/null; echo '{"type":"result","is_error":true}'; echo 'No conversation found' >&2; exit 1))
    result = session(bin).run
    assert_equal [ true, "claude ended without a result (exit 1: No conversation found)" ], [ result.error, result.text ]
  end

  test "a session killed without a word names the signal" do
    result = session(fake_claude("cat > /dev/null; kill -9 $$")).run
    assert_equal "claude ended without a result (signal 9)", result.text
  end

  test "a process left holding stderr does not hang the session" do
    bin = fake_claude(<<~SH)
      cat > /dev/null
      sleep 20 > /dev/null &
      echo '{"type":"result","result":"done"}'
    SH
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    runner = session(bin)
    result = runner.run
    assert_equal "done", result.text
    assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, :<, 10
  ensure
    kill_group(runner&.pid)
  end

  test "a session whose pid cannot be saved is ended" do
    runner = session(fake_claude("cat > /dev/null; exec sleep 20"))
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    assert_raises(RuntimeError) { runner.run(on_spawn: ->(_) { raise "redis down" }) }
    assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, :<, 10
  end

  private

  # A SessionRunner that starts the fake instead of the real CLI.
  def session(bin, description: "do it")
    item = WorkQueue::Store::Item.new(slug: "home-me-x", n: 1, title: "T", description: description)
    choice = WorkQueue::Router::Choice.new(model: "claude-haiku-5-5", effort: "low", reason: "r")
    runner = WorkQueue::SessionRunner.new(item, key: "home-me-x:1", phase: "plan", choice: choice, cwd: @dir)
    runner.define_singleton_method(:command) { [ bin ] }
    runner
  end

  def kill_group(pid)
    Process.kill("TERM", -pid) if pid
  rescue Errno::ESRCH
    nil
  end
end
