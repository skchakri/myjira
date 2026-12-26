# One email thread, or one conversation in an app's own admin (source "app"), on /messages. Homey owns the content (messages, labels, draft) and sends it over;
# this app owns the status and the Claude session. Changing any STATE_FIELDS raises state_rev, which
# is what gets it sent back to Homey (MessageInbox::Sync).
class MessageItem < ApplicationRecord
  AREAS = { "work" => "Work", "personal" => "Personal", "apps" => "Apps" }.freeze
  SOURCE_AREAS = { "gmail" => %w[personal apps], "app" => %w[apps] }.freeze
  # The apps whose admin an item may open. Homey sends the address; only these hosts become links.
  APP_HOSTS = { "myprofvault.com" => "ProfVault", "ownsites.io" => "OwnSites", "wanderply.com" => "Wanderply", "getbrandreel.com" => "Brandreel" }.freeze
  PRIORITIES = %w[critical high medium low].freeze
  STATUSES = { "new" => "New", "queued" => "Waiting to start", "working" => "Working", "needs_me" => "Needs me",
               "paused" => "Paused", "snoozed" => "Snoozed", "done" => "Done", "ignored" => "Ignored" }.freeze
  HIDDEN = %w[snoozed done ignored].freeze
  SESSION = %w[queued working needs_me paused].freeze
  LABELS = %w[area client app priority].freeze
  MODES = %w[normal full].freeze
  STATE_FIELDS = %w[status snoozed_until project_id no_project permission_mode session_url question reason].freeze
  STREAM = "message_items".freeze

  belongs_to :project, optional: true
  has_many :events, class_name: "MessageEvent", dependent: :delete_all
  has_many :jobs, class_name: "MessageJob", dependent: :delete_all

  validates :key, presence: true, uniqueness: true
  validates :status, inclusion: { in: STATUSES.keys }
  validates :area, inclusion: { in: AREAS.keys }
  validates :priority, inclusion: { in: PRIORITIES }
  validates :permission_mode, inclusion: { in: MODES }

  before_update -> { self.state_rev += 1 }, if: -> { changed.intersect?(STATE_FIELDS) }
  after_commit -> { broadcast_refresh_to STREAM }

  scope :unsent, -> { where("state_rev > state_acked_rev") }
  # A reminder that has come due counts as New without anything having to run.
  scope :listed, -> { where.not(status: HIDDEN).or(where(status: "snoozed", snoozed_until: ..Time.current)) }

  def due? = status == "snoozed" && (snoozed_until.nil? || snoozed_until <= Time.current)
  def shown_status = due? ? "new" : status
  def status_label = STATUSES.fetch(shown_status)
  def hidden? = HIDDEN.include?(shown_status)
  def session? = SESSION.include?(status)
  def display_subject = subject.to_s.sub(/\A\[[^\]]{1,40}? Inbox\]\s*/, "").presence || subject.presence || "(no subject)"
  def critical? = priority == "critical"
  def project_unsure? = area == "apps" && app.blank? && project_id.nil? && !no_project
  def tmux = "inbox-#{id.first(8)}"
  def project_choice = no_project ? "none" : project&.name
  def safe_session_url = session_url.to_s[%r{\Ahttps://claude\.ai/code/session_[A-Za-z0-9]+\z}]
  def gmail_url = url.to_s[%r{\Ahttps://mail\.google\.com/\S+\z}]
  # Answered in the app's own admin, never from Gmail (Homey refuses it too).
  def in_app? = source == "app"
  def app_url = (url if in_app? && home_app)
  def home_app = APP_HOSTS[url.to_s[%r{\Ahttps://([a-z.]+)/[^\s"'<>]*\z}, 1]]
  def rank = [shown_status == "needs_me" ? 0 : 1, critical? ? 0 : 1, -received_at.to_i]

  def commands = MessageCommand.where(key: key)
  # A Send pressed here, until Homey's draft shows what became of it.
  def held_send = commands.where(kind: "send", acked_at: nil, canceled_at: nil).order(:created_at).last
  def waiting_command?(kind) = commands.where(kind: kind, acked_at: nil, canceled_at: nil).exists?

  def matches?(query)
    [subject, summary, client, app, sender, sender_address].any? { |v| v.to_s.downcase.include?(query.downcase) }
  end
end
