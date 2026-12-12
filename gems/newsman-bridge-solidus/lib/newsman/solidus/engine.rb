# frozen_string_literal: true

module Newsman
  module Solidus
    # Connects the bridge to the store: +config.newsman_solidus+, the subscriber of the Solidus
    # events, the view helper, the partial of the confirmation page and the rake task.
    class Engine < ::Rails::Engine
      config.newsman_solidus = ActiveSupport::OrderedOptions.new

      # Before Solidus subscribes the subscribers to Spree::Bus (in to_prepare).
      initializer "newsman.solidus.subscriber", after: :load_config_initializers do
        # A set of class names: adding the name twice keeps one.
        Spree::Config.environment.subscribers << "Newsman::Solidus::OrderSubscriber"
      end

      initializer "newsman.solidus.action_view" do
        ActiveSupport.on_load(:action_view) { include Newsman::Solidus::ViewHelper }
      end

      config.after_initialize do
        Newsman::Solidus.check_config!
      end

      rake_tasks do
        load File.expand_path("tasks/newsman_solidus.rake", __dir__)
      end
    end
  end
end
