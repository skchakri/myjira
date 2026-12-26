# A click made here on something Homey owns (labels, sender, draft, send), waiting for the relay to
# take it there. A Send is held back for UNDO_FOR first; until then Undo simply cancels it.
class MessageCommand < ApplicationRecord
  KINDS = %w[labels mute draft save_draft send settle promote].freeze
  UNDO_FOR = 10.seconds

  validates :kind, inclusion: { in: KINDS }

  scope :due, -> { where(acked_at: nil, canceled_at: nil, release_at: ..Time.current).order(:created_at) }

  def self.issue!(key, kind, payload = {})
    create!(key: key, kind: kind, payload: payload, release_at: kind == "send" ? UNDO_FOR.from_now : Time.current)
  end

  def as_wire = { id: id, key: key, kind: kind, payload: payload, at: created_at.iso8601(3) }
end
