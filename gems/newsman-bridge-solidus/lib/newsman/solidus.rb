# frozen_string_literal: true

require "solidus_core"
require "newsman/bridge/rails"
require_relative "solidus/version"

module Newsman
  # NewsMAN for Solidus: the orders of the store and their later status in NewsMAN remarketing,
  # the newsletter opt-in, the purchase on the order confirmation page, and a rake task that
  # sends the past orders. Built on the Rails bridge (newsman-bridge-rails): the client, the
  # list and the jobs come from +config.newsman+.
  #
  #   # config/initializers/newsman.rb
  #   Rails.application.configure do
  #     config.newsman.list_id = 12345
  #     config.newsman.remarketing_id = "..."
  #     config.newsman_solidus.opt_in = :newsletter # an attribute of the order, or a lambda
  #   end
  module Solidus
    # Every key of +config.newsman_solidus+.
    KEYS = %i[sync_orders send_statuses use_sku opt_in confirm_opt_in status].freeze
    # The values of the keys that are not set.
    DEFAULTS = { sync_orders: true, send_statuses: true, use_sku: false, opt_in: nil, confirm_opt_in: false,
                 status: nil }.freeze

    autoload :Mapper, "newsman/solidus/mapper"
    autoload :Events, "newsman/solidus/events"
    autoload :OrderSubscriber, "newsman/solidus/order_subscriber"
    autoload :NewsletterOptIn, "newsman/solidus/newsletter_opt_in"
    autoload :ViewHelper, "newsman/solidus/view_helper"
    autoload :Tasks, "newsman/solidus/tasks"

    class << self
      # @return [ActiveSupport::OrderedOptions] +config.newsman_solidus+ of the application (an
      #   empty one when there is no application)
      def config
        app = ::Rails.application
        options = app&.config.respond_to?(:newsman_solidus) ? app.config.newsman_solidus : nil
        options || ActiveSupport::OrderedOptions.new
      end

      # One setting of +config.newsman_solidus+, or its default.
      #
      # @param name [Symbol] one of KEYS
      # @return [Object]
      def setting(name)
        name = name.to_sym
        raise Newsman::InvalidArgumentError, "Unknown setting of newsman_solidus: #{name}." unless KEYS.include?(name)

        options = config
        options.key?(name) && !options[name].nil? ? options[name] : DEFAULTS[name]
      end

      # Raises when +config.newsman_solidus+ has a key the bridge does not know.
      #
      # @return [void]
      # @raise [Newsman::Rails::ConfigurationError]
      def check_config!
        unknown = config.keys.map(&:to_sym) - KEYS
        return if unknown.empty?

        raise Newsman::Rails::ConfigurationError,
              "config.newsman_solidus has unknown keys: #{unknown.join(", ")}. The keys are: #{KEYS.join(", ")}."
      end

      # The order as NewsMAN remarketing takes it. See Mapper.to_order.
      #
      # @param order [Spree::Order]
      # @return [Hash{String => Object}]
      def to_order(order, use_sku: setting(:use_sku)) = Mapper.to_order(order, use_sku: use_sku)

      # The buyer of an order, or a user of the store, as a subscriber. See Mapper.to_subscriber.
      #
      # @param source [Spree::Order, Object] an order, or a user
      # @return [Hash{Symbol => String}] email, firstname, lastname
      def to_subscriber(source) = Mapper.to_subscriber(source)

      # The status of the order sent to NewsMAN, in Solidus's own words. See Mapper.status_of.
      #
      # @param order [Spree::Order]
      # @return [String]
      def status_of(order)
        custom = setting(:status)
        custom ? custom.call(order).to_s : Mapper.status_of(order)
      end
    end
  end
end

require_relative "solidus/engine"
