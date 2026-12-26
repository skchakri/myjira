# One thing for the laptop's relay to do with an item's Claude session (deploy/sessions/message_sessions.py
# in the homey repo): start, resume, say or stop. See MessageInbox::Sessions.
class MessageJob < ApplicationRecord
  KINDS = %w[start resume say stop].freeze

  belongs_to :message_item

  validates :kind, inclusion: { in: KINDS }

  scope :queued, -> { where(state: "queued").order(:created_at) }
end
