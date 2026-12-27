require "open3"

module WorkQueue
  # One-shot `claude -p` calls with structured JSON output (router, suggestions).
  # The prompt is an argument and stdin is closed at once, so the CLI never has
  # to wait for it: a prompt sent only on stdin is lost if the CLI gives up
  # waiting ("no stdin data received in 3s"). Failures are logged with the
  # caller's name, so a line in the runner journal can be traced to its source.
  module ClaudeCli
    STDERR_TAIL = 400

    module_function

    # [stdout, ok]. The prompt must fit in one argument (under 128 KiB); it is
    # never logged.
    def print(prompt, label:, model:, schema:, bin: "claude", logger: Rails.logger)
      # "--" keeps flags that take several values from swallowing the prompt.
      out, err, status = Open3.capture3(bin, "-p", "--model", model, "--effort", "low", "--output-format", "json",
                                        "--json-schema", schema.to_json, "--permission-mode", "dontAsk", "--", prompt.delete("\0"),
                                        stdin_data: "")
      unless status.success?
        # With --output-format json some errors are reported on stdout only.
        logger.warn("[work-queue-runner] #{label} claude call failed (#{failure(status, err.presence || out)})")
      end
      [out, status.success?]
    rescue SystemCallError => e
      logger.warn("[work-queue-runner] #{label} claude call failed: #{e.message.truncate(STDERR_TAIL)}")
      ["", false]
    end

    # "exit 1: <end of its output>", or "signal 9" when it said nothing.
    def failure(status, output)
      how = status.exitstatus ? "exit #{status.exitstatus}" : "signal #{status.termsig}"
      [how, tail(output).presence].compact.join(": ")
    end

    # The last part of a process's output, on one line.
    def tail(text) = text.to_s.scrub.squish.last(STDERR_TAIL).to_s
  end
end
