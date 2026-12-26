module Api
  module V1
    # The message inbox's machine side. The laptop relay calls sync; an item's own Claude session calls
    # brief and question; Claude Code's hooks in that session call hook.
    class MessageItemsController < BaseController
      before_action :load_item, except: :sync

      def sync = render(json: MessageInbox::Sync.new.exchange(body))

      def brief = render(plain: MessageInbox::Brief.for(@item))

      # The session asks, needs access, or is finished: the item turns to "Needs me".
      def question
        kind = body["kind"].presence || "question"
        suggestions = Array(body["suggestions"]).map { |s| s.to_s.strip.truncate(300) }.compact_blank
        error = problem(kind, suggestions)
        return render(json: { error: error }, status: :unprocessable_entity) if error

        text = kind == "access" ? "Needs access: #{body['what']}\nWhy: #{body['why']}\nFor how long: #{body['how_long']}" : body["text"]
        asked = @item.with_lock do
          next false unless @item.session_live && %w[working needs_me].include?(@item.status)

          MessageInbox::Sessions.ask(@item, text, kind: kind, suggestions: suggestions.first(4))
          @item.events.create!(id: SecureRandom.uuid, kind: kind, source: "session", payload: { text: text.to_s.truncate(4_000) })
        end
        return render(json: { error: "This item has no running session" }, status: :conflict) unless asked

        render json: { ok: true, next: "End your turn now. The person's answer arrives as your next message." }
      end

      # Always 200 with nothing to say: a hook must never stop or steer the session.
      def hook
        MessageInbox::Sessions.hook(@item, body["hook_event_name"], body) if body["session_id"] == @item.session_id
        render json: {}
      rescue StandardError => e
        Rails.logger.warn("[message hook] #{e.class}: #{e.message}")
        render json: {}
      end

      private

      def load_item = @item = MessageItem.find(params[:id])

      def body
        @body ||= JSON.parse(request.raw_post.presence || "{}").then { |b| b.is_a?(Hash) ? b : {} }
      rescue JSON::ParserError
        @body = {}
      end

      def problem(kind, suggestions)
        return "kind must be one of #{MessageInbox::Sessions::QUESTION_KINDS.join(', ')}" unless MessageInbox::Sessions::QUESTION_KINDS.include?(kind)
        return "say what, why and how_long" if kind == "access" && %w[what why how_long].any? { |k| body[k].blank? }
        return "text is missing" if kind != "access" && body["text"].blank?

        "give 2 to 4 suggestions, the recommended one first" if kind != "finished" && !suggestions.size.between?(2, 4)
      end
    end
  end
end
