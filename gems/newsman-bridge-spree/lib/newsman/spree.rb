# frozen_string_literal: true

require "spree_core"
require "newsman/bridge/rails"
require_relative "spree/version"

module Newsman
  # NewsMAN for Spree 6: the orders of the store and their later status in NewsMAN remarketing,
  # the newsletter (the opt-in at checkout and Spree's own newsletter list), the purchase event
  # of the confirmation page, and a rake task that sends the past orders. Built on the Rails
  # bridge (newsman-bridge-rails): the client, the list and the jobs come from +config.newsman+.
  #
  #   # config/initializers/newsman.rb
  #   Rails.application.configure do
  #     config.newsman.list_id = 12345
  #     config.newsman.remarketing_id = "..."
  #   end
  #
  # Inside this module +Spree+ is Newsman::Spree: the store's classes are written ::Spree::Order.
  module Spree
    # Every key of +config.newsman_spree+.
    KEYS = %i[sync_orders send_statuses use_sku opt_in confirm_opt_in newsletter status].freeze
    # The values of the keys that are not set.
    DEFAULTS = { sync_orders: true, send_statuses: true, use_sku: false, opt_in: nil,
                 confirm_opt_in: false, newsletter: true, status: nil }.freeze

    autoload :Mapper, "newsman/spree/mapper"
    autoload :Events, "newsman/spree/events"
    autoload :OrderSubscriber, "newsman/spree/order_subscriber"
    autoload :NewsletterSubscriber, "newsman/spree/newsletter_subscriber"
    autoload :ViewHelper, "newsman/spree/view_helper"
    autoload :Tasks, "newsman/spree/tasks"

    class << self
      # @return [ActiveSupport::OrderedOptions] +config.newsman_spree+ of the application (an
      #   empty one when there is no application)
      def config
        app = ::Rails.application
        options = app&.config.respond_to?(:newsman_spree) ? app.config.newsman_spree : nil
        options || ActiveSupport::OrderedOptions.new
      end

      # One setting of +config.newsman_spree+, or its default.
      #
      # @param name [Symbol] one of KEYS
      # @return [Object]
      def setting(name)
        name = name.to_sym
        raise Newsman::InvalidArgumentError, "Unknown setting of newsman_spree: #{name}." unless KEYS.include?(name)

        options = config
        options.key?(name) && !options[name].nil? ? options[name] : DEFAULTS[name]
      end

      # Raises when +config.newsman_spree+ has a key the bridge does not know.
      #
      # @return [void]
      # @raise [Newsman::Rails::ConfigurationError]
      def check_config!
        unknown = config.keys.map(&:to_sym) - KEYS
        return if unknown.empty?

        raise Newsman::Rails::ConfigurationError,
              "config.newsman_spree has unknown keys: #{unknown.join(", ")}. The keys are: #{KEYS.join(", ")}."
      end

      # The order as NewsMAN remarketing takes it. See Mapper.to_order.
      #
      # @param order [::Spree::Order]
      # @return [Hash{String => Object}]
      def to_order(order, use_sku: setting(:use_sku)) = Mapper.to_order(order, use_sku: use_sku)

      # The buyer of an order, or a customer, as a subscriber. See Mapper.to_subscriber.
      #
      # @param source [::Spree::Order, ::Spree::Customer]
      # @return [Hash{Symbol => String}] email, firstname, lastname
      def to_subscriber(source) = Mapper.to_subscriber(source)

      # The status of the order sent to NewsMAN, in Spree's own words. See Mapper.status_of.
      #
      # @param order [::Spree::Order]
      # @return [String]
      def status_of(order)
        custom = setting(:status)
        custom ? custom.call(order).to_s : Mapper.status_of(order)
      end
    end
  end
end

require_relative "spree/engine"
