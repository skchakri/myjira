require "test_helper"

# A filter that names an action the controller doesn't have makes every page of that controller a 404
# (it happened to test cases), and a route without an action is a dead link.
class ActionsExistTest < ActiveSupport::TestCase
  setup { Rails.application.eager_load! }

  test "every filter names actions that exist" do
    missing = ApplicationController.descendants.flat_map do |controller|
      controller._process_action_callbacks.flat_map do |callback|
        conditions = callback.instance_variable_get(:@if) + callback.instance_variable_get(:@unless)
        conditions.grep(AbstractController::Callbacks::ActionFilter)
                  .flat_map { |filter| filter.instance_variable_get(:@actions).to_a }
                  .reject { |action| action?(controller, action) }
                  .map { |action| "#{controller.name} #{callback.filter} -> #{action}" }
      end
    end
    assert_empty missing.uniq
  end

  test "every route of the app has an action" do
    dead = Rails.application.routes.routes.filter_map do |route|
      name, action = route.defaults.values_at(:controller, :action)
      next if name.nil? || name.start_with?("rails/", "active_storage/", "action_mailbox/", "turbo/")
      controller = "#{name.camelize}Controller".safe_constantize
      "#{route.verb} #{route.path.spec}" unless controller && action?(controller, action)
    end
    assert_empty dead
  end

  private

  def action?(controller, action) = controller.new.send(:available_action?, action.to_s)
end
