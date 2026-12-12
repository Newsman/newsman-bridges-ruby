# frozen_string_literal: true

module Newsman
  module Spree
    # Connects the bridge to the store: +config.newsman_spree+, the subscribers of the Spree
    # events, the view helper, the partial of the confirmation page and the rake task.
    class Engine < ::Rails::Engine
      config.newsman_spree = ActiveSupport::OrderedOptions.new

      initializer "newsman.spree.action_view" do
        ActiveSupport.on_load(:action_view) { include Newsman::Spree::ViewHelper }
      end

      # As Spree's own engines do: before Spree activates the subscribers (its after_initialize
      # comes later), and after Spree's subscribers, which update the order statuses first.
      config.after_initialize do
        Newsman::Spree.check_config!
        [Newsman::Spree::OrderSubscriber, Newsman::Spree::NewsletterSubscriber].each do |subscriber|
          ::Spree.subscribers << subscriber unless ::Spree.subscribers.include?(subscriber)
        end
      end

      rake_tasks do
        load File.expand_path("tasks/newsman_spree.rake", __dir__)
      end
    end
  end
end
