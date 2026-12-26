# /messages: email threads that need the person (MessageItem). Status clicks are done here; clicks on
# labels, the sender and the reply are Homey's to do, so they become a MessageCommand for the relay.
class MessageItemsController < ApplicationController
  before_action :load_item, except: %i[index skipped promote]
  before_action :only_gmail, only: %i[draft save_draft]
  rescue_from MessageInbox::Invalid do |e|
    redirect_to back_or(@item ? message_item_path(@item) : message_items_path), alert: e.message
  end

  DONE = { "ignore" => "Ignored.", "done" => "Marked done.", "reopen" => "Back in the list.", "pause" => "Pausing the session.",
           "resume" => "Resuming.", "answer" => "Sent to the session.", "go" => "Starting a session." }.freeze

  def index
    @list = MessageInbox::List.new(params)
  end

  def show
    @draft = MessageInbox::Draft.new(@item)
  end

  def skipped
    @skipped = MessageInbox::Sync.skipped
  end

  def act
    kind = params.require(:kind)
    MessageInbox::Actions.click(@item, kind, payload(kind))
    MessageCommand.issue!(@item.key, "labels", { app: params[:project] }) if kind == "go" && params[:project].present? && params[:project] != "none"
    flash[:ignored_message] = @item.id if kind == "ignore"
    notice = kind == "snooze" ? "Hidden until #{helpers.format_time(@item.snoozed_until)}." : (DONE.fetch(kind) unless kind == "ignore")
    redirect_to back_or(%w[ignore done snooze].include?(kind) ? message_items_path : message_item_path(@item)), notice: notice
  end

  # Shown here at once; Homey remembers the correction for the sender.
  def labels
    labels = params.permit(*MessageItem::LABELS).to_h
    areas = MessageItem::SOURCE_AREAS.fetch(@item.source, MessageItem::AREAS.keys)
    raise MessageInbox::Invalid, "Pick an area and a priority from the lists" unless areas.include?(labels["area"]) && MessageItem::PRIORITIES.include?(labels["priority"])

    @item.update!(labels.transform_values(&:presence).merge("unlabelled" => false))
    MessageCommand.issue!(@item.key, "labels", labels)
    redirect_to message_item_path(@item), notice: "Saved, and remembered for #{@item.sender_address}."
  end

  def sender
    muted = params[:mute] == "1"
    @item.update!(muted: muted)
    MessageCommand.issue!(@item.key, "mute", { muted: muted })
    redirect_to back_or(muted ? message_items_path : message_item_path(@item)), notice: muted ? "Mail from #{@item.sender_address} will be skipped." : "Mail from #{@item.sender_address} is no longer skipped."
  end

  def draft
    raise MessageInbox::Invalid, "That reply is still being written or sent" if %w[requested holding leaving queued sending unknown].include?(MessageInbox::Draft.new(@item).status)

    MessageCommand.issue!(@item.key, "draft", { note: params[:note].to_s.first(4_000).presence })
    redirect_to reply_path
  end

  def save_draft
    text = params[:text].to_s.strip.first(20_000)
    sending = params[:send] == "1"
    blanks = sending ? MessageInbox::Draft.blanks(text) : []
    @item.with_lock do
      draft = MessageInbox::Draft.new(@item)
      raise MessageInbox::Invalid, "That reply was already sent, or is being sent" unless draft.editable? && draft.id == params[:draft_id]
      raise MessageInbox::Invalid, "Write something first" if text.blank?

      MessageCommand.issue!(@item.key, sending && blanks.empty? ? "send" : "save_draft", { draft_id: draft.id, text: text })
    end
    return redirect_to(reply_path, alert: "Not sent. Fill in or remove #{blanks.to_sentence}, then press Send again.") if blanks.any?

    redirect_to reply_path, notice: ("Draft saved." unless sending)
  end

  def undo
    held = @item.held_send
    undone = held && MessageCommand.where(id: held.id, acked_at: nil, canceled_at: nil).where("release_at > ?", Time.current).update_all(canceled_at: Time.current) == 1
    MessageCommand.issue!(@item.key, "save_draft", held.payload) if undone
    redirect_to reply_path, undone ? { notice: "Not sent. Your text is still here." } : { alert: "Too late to undo: it was already on its way." }
  end

  def settle
    MessageCommand.issue!(@item.key, "settle", { went: params[:went] == "1" })
    redirect_to reply_path, notice: "Noted. This updates in a moment."
  end

  def promote
    row = MessageInbox::Sync.skipped.find { |r| r["id"] == params[:message_id] } or raise MessageInbox::Invalid, "That message isn't in the skipped list any more"
    MessageCommand.issue!("gmail:skipped", "promote", { message_id: row["id"] })
    redirect_to skipped_message_items_path, notice: "It joins your list in a moment."
  end

  private

  def load_item = @item = MessageItem.find(params[:id])
  def only_gmail = (raise MessageInbox::Invalid, "Answer this one in #{@item.home_app || 'the app'}, not from your Gmail" if @item.in_app?)
  def reply_path = back_or(message_item_path(@item, anchor: "reply"))

  # A click made on the list goes back to that list, as it was filtered.
  def back_or(path)
    params[:list].is_a?(ActionController::Parameters) ? message_items_path(params[:list].permit(*MessageInbox::List::PARAMS).to_h.compact_blank) : path
  end

  def payload(kind)
    case kind
    when "snooze" then { until: snooze_until&.iso8601 }
    when "go" then { mode: params[:mode].presence || "normal", project: params[:project].presence, note: params[:note].presence }.compact
    when "answer", "resume" then { text: params[:text].to_s.strip.presence || params[:choice].presence }.compact
    else {}
    end
  end

  def snooze_until = helpers.message_snooze_time(params[:at], params[:until])
end
