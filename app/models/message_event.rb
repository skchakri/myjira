# Something that happened to a MessageItem: a click (here or on Homey) or a session's own report.
# The id is the click's id, so one delivered twice is applied once.
class MessageEvent < ApplicationRecord
  belongs_to :message_item
end
