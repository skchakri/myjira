module Api
  module V1
    # POST { results: [{ id, ok, error }], alive: [{ tmux, url }] } → { jobs: [...] }. The laptop relay
    # reports what it did with message sessions and gets what to do next (MessageInbox::Sessions).
    class MessageSessionsController < BaseController
      def jobs
        results = Array(params[:results]).map { |r| r.permit(:id, :ok, :error).to_h }
        alive = params[:alive].map { |w| w.permit(:tmux, :url).to_h } if params[:alive].is_a?(Array)
        render json: { jobs: MessageInbox::Sessions.exchange(results: results, alive: alive) }
      end
    end
  end
end
