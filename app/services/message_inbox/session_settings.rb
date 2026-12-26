module MessageInbox
  # The settings file a message's session is started with (claude --settings). An "ask" rule prompts in
  # every permission mode, full permissions included, and beats an "allow" in the person's own settings.
  # Rules match the usual way to write a command, so they catch slips, not a determined workaround.
  module SessionSettings
    ALWAYS_ASK = [
      # iCentris and other cloud access
      "Bash(aws:*)", "Bash(terraform:*)", "Bash(kubectl:*)", "Bash(ssh:*)", "Bash(scp:*)",
      # production deploys and merges
      "Bash(kamal:*)", "Bash(bin/kamal:*)", "Bash(bundle exec kamal:*)", "Bash(gh workflow run:*)", "Bash(gh pr merge:*)",
      "Bash(bin/deploy*)",
      # deleting data
      "Bash(rm -r*)", "Bash(rm -fr*)", "Bash(dropdb:*)", "Bash(*db:drop*)", "Bash(*db:reset*)", "Bash(*FLUSHALL*)", "Bash(*FLUSHDB*)",
      "Bash(git push --delete*)", "Bash(docker volume rm*)", "Bash(docker system prune*)",
      # sending messages
      "Bash(mail:*)", "Bash(sendmail:*)", "mcp__*__*send*", "mcp__*__*reply*", "mcp__*__*forward*"
    ].freeze
    EVENTS = %w[UserPromptSubmit Stop PermissionRequest PostToolUse].freeze

    def self.for(item)
      base = "#{SessionLaunch.api_base}/api/v1/message_items/#{item.id}"
      hook = [{ hooks: [{ type: "http", url: "#{base}/hook", timeout: 5 }] }]
      {
        permissions: { ask: ALWAYS_ASK, deny: ["AskUserQuestion"], allow: Prompt.commands(item).map { |c| "Bash(#{c})" } },
        hooks: EVENTS.index_with { hook }
      }
    end
  end
end
