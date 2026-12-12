# frozen_string_literal: true

module Newsman
  module Rails
    # Connects the bridge to the application: +config.newsman+, the :newsman delivery method of
    # Action Mailer, the view helper, the +newsman_webhook+ route helper and the rake tasks.
    class Railtie < ::Rails::Railtie
      config.newsman = ActiveSupport::OrderedOptions.new

      initializer "newsman.action_mailer" do
        ActiveSupport.on_load(:action_mailer) do
          add_delivery_method :newsman, Newsman::Rails::DeliveryMethod
        end
      end

      initializer "newsman.action_view" do
        ActiveSupport.on_load(:action_view) { include Newsman::Rails::ViewHelper }
      end

      initializer "newsman.routes" do
        ActionDispatch::Routing::Mapper.include(Newsman::Rails::Routes)
      end

      config.after_initialize do
        Newsman::Rails.check_config!
        Newsman::Rails.reset!
      end

      rake_tasks do
        load File.expand_path("tasks/newsman.rake", __dir__)
      end

      generators do
        require_relative "../../generators/newsman/install/install_generator"
      end
    end
  end
end
