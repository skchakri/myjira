# /messages: email threads that need the person, shared with Homey through the laptop's relay
# (docs/message-inbox.md in the homey repo describes the exchange).
class CreateMessageInbox < ActiveRecord::Migration[8.1]
  def change
    create_table :message_items, id: :uuid do |t|
      # Homey's side: content, labels, draft.
      t.string :key, null: false, index: { unique: true }
      t.string :source, null: false, default: "gmail"
      t.string :area, null: false, default: "personal"
      t.string :client
      t.string :app
      t.string :priority, null: false, default: "medium"
      t.boolean :unlabelled, null: false, default: false
      t.boolean :muted, null: false, default: false
      t.text :subject
      t.text :summary
      t.string :sender
      t.string :sender_address
      t.string :url
      t.datetime :received_at, null: false
      t.jsonb :messages, null: false, default: []
      t.jsonb :draft
      t.integer :content_rev, null: false, default: 0
      # myjira's side: status and session.
      t.string :status, null: false, default: "new"
      t.datetime :snoozed_until
      t.integer :state_rev, null: false, default: 1
      t.integer :state_acked_rev, null: false, default: 0
      t.references :project, type: :uuid, foreign_key: { on_delete: :nullify }
      t.boolean :no_project, null: false, default: false
      t.string :permission_mode, null: false, default: "normal"
      t.text :note
      t.string :session_id, index: { unique: true }
      t.string :session_url
      t.string :folder
      t.boolean :session_live, null: false, default: false
      t.datetime :session_ready_at  # when the session first took a prompt; it can be resumed from then on
      t.datetime :session_begun_at  # the same for its current window; nil until text can be typed into it
      t.datetime :queued_at
      t.text :pending_text
      t.jsonb :question
      t.datetime :waiting_since
      t.string :reason
      t.timestamps
    end
    add_index :message_items, [:status, :received_at]

    # Every click and session event once, by its id; also the item's history.
    create_table :message_events, id: :uuid do |t|
      t.references :message_item, type: :uuid, null: false, foreign_key: { on_delete: :cascade }
      t.string :kind, null: false
      t.string :source, null: false
      t.jsonb :payload, null: false, default: {}
      t.string :error
      t.datetime :created_at, null: false
    end

    # Clicks made here on what Homey owns, sent until Homey acknowledges them.
    create_table :message_commands, id: :uuid do |t|
      t.string :key, null: false
      t.string :kind, null: false
      t.jsonb :payload, null: false, default: {}
      t.datetime :release_at, null: false
      t.datetime :acked_at
      t.datetime :canceled_at
      t.timestamps
    end

    # What the relay should do with a session's tmux window, handed out until it reports back.
    create_table :message_jobs, id: :uuid do |t|
      t.references :message_item, type: :uuid, null: false, foreign_key: { on_delete: :cascade }
      t.string :kind, null: false
      t.text :text
      t.string :state, null: false, default: "queued"
      t.string :error
      t.timestamps
    end
  end
end
