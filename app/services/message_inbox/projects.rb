module MessageInbox
  # The projects a message can belong to: real checkouts only. The project list also holds one entry
  # per worktree and scratch folder a session ever ran in; a worktree's .git is a file, not a folder.
  module Projects
    NOT_REAL = %r{/\.claude/worktrees/|/\.worktrees/|-wq-|/agent-[0-9a-f]+(/|\z)|\A/tmp/}

    module_function

    def all
      Project.active.where.not(repo_path: [nil, ""]).order(:created_at).select { |p| real?(p.repo_path) }.uniq { |p| p.repo_path.chomp("/") }
    end

    def names = Rails.cache.fetch("message_inbox/projects", expires_in: 5.minutes) { all.map(&:name).uniq { |n| n.downcase }.sort_by(&:downcase) }

    def real?(path) = !path.match?(NOT_REAL) && !Project.worktree_path?(path) && File.directory?(File.join(path, ".git"))

    # The one project a label names, or nil when none or several do. Never a near miss.
    def match(label, projects = all)
      wanted = squash(label)
      return if wanted.empty?

      hits = projects.select { |p| [p.name, p.slug, File.basename(p.repo_path)].any? { |n| squash(n) == wanted } }
      hits.one? ? hits.first : hits.find { |p| p.name == label }
    end

    # Likely ones first, for "Which project?".
    def suggestions(item, projects = all, limit: 3)
      text = squash([item.app, item.client, item.subject, item.sender_address, item.summary].join(" "))
      projects.select { |p| (n = squash(p.name)).length > 3 && text.include?(n) }.map(&:name).first(limit)
    end

    def squash(text) = text.to_s.downcase.gsub(/[^a-z0-9]/, "")
  end
end
