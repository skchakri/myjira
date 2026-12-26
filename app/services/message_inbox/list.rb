module MessageInbox
  # What /messages lists: open items, or one status, narrowed by label and search, grouped by client
  # or app. A search looks through hidden items too.
  class List
    FILTERS = %w[area client app priority].freeze
    GROUPS = %w[client app].freeze
    NONE = "none".freeze

    PARAMS = [*FILTERS, "status", "group", "q", "draft"].freeze

    attr_reader :filters, :status, :group, :query, :draft

    def initialize(params = {})
      @status = params[:status].presence_in(MessageItem::STATUSES.keys)
      @filters = FILTERS.index_with { |f| params[f].to_s.presence }.compact
      @group = params[:group].presence_in(GROUPS)
      @draft = params[:draft].to_s.presence # the item whose reply is open under its row
      @query = params[:q].to_s.strip.first(100).presence
    end

    def items
      @items ||= pool.select { |i| filters.all? { |f, v| value(i, f) == v } && (query.nil? || i.matches?(query)) }.sort_by(&:rank)
    end

    def groups
      return [[nil, items]] unless group

      items.group_by { |i| value(i, group) }.sort_by { |name, list| [name == NONE ? 1 : 0, -list.size, name.downcase] }
    end

    def options(field) = pool.group_by { |i| value(i, field) }.map { |v, list| [v, list.size] }.sort_by { |v, n| [-n, v] }
    def counts = @counts ||= all.map(&:shown_status).tally
    def open_count = @open_count ||= all.count { |i| !i.hidden? }
    def narrowed? = filters.any? || query.present?
    def params(**changes) = { **filters.symbolize_keys, status: status, group: group, q: query }.merge(changes).compact_blank

    private

    def all = @all ||= MessageItem.order(received_at: :desc).limit(1_000).to_a

    def pool
      if status then all.select { |i| i.shown_status == status }
      else query ? all : all.reject(&:hidden?)
      end
    end

    def value(item, field) = item.public_send(field).presence || NONE
  end
end
