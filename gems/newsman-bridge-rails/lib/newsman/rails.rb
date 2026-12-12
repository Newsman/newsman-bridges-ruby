# frozen_string_literal: true

require "newsman/sdk"
require "rails"
require "active_support/notifications"
require_relative "rails/version"

module Newsman
  # NewsMAN for Rails: the API client from the configuration of the application, Action Mailer
  # delivery through NewsMAN, Active Job jobs, a webhook endpoint, the tracking script, rake
  # tasks and a generator.
  #
  #   # config/initializers/newsman.rb
  #   Rails.application.configure do
  #     config.newsman.list_id = 12345
  #   end
  #
  #   Newsman::Rails.client.list.all
  #
  # The token is read from +config.newsman.token+, then from the credentials
  # (+newsman: { token: ... }+), then from ENV["NEWSMAN_API_TOKEN"].
  module Rails
    # Raised when the configuration lacks what a feature needs, or has a key the bridge does
    # not know. It is not a Newsman::Error: a +rescue Newsman::Error+ around API calls does not
    # hide a configuration mistake.
    class ConfigurationError < StandardError
    end

    # Every key of +config.newsman+.
    KEYS = %i[
      token user_id api_key list_id account_id remarketing_id webhook_secret webhook_handler
      endpoint timeout max_retries retry_delay wait_on_rate_limit text_protection rate_limiter
      transport logger queue_name default_ip
    ].freeze
    # The keys also read from the credentials of the application, under +newsman:+.
    CREDENTIAL_KEYS = %i[token user_id api_key list_id account_id remarketing_id webhook_secret].freeze
    # The keys also read from the environment, last.
    ENV_NAMES = {
      token: "NEWSMAN_API_TOKEN",
      list_id: "NEWSMAN_LIST_ID",
      remarketing_id: "NEWSMAN_REMARKETING_ID",
      webhook_secret: "NEWSMAN_WEBHOOK_SECRET"
    }.freeze
    # The keys handed to Newsman::Client.new as they are.
    CLIENT_KEYS = %i[endpoint timeout max_retries retry_delay wait_on_rate_limit text_protection rate_limiter
                     transport].freeze
    # The name of the events of the webhook: "newsman.webhook.<type>", for example
    # "newsman.webhook.unsub".
    WEBHOOK_EVENT_PREFIX = "newsman.webhook."

    autoload :DeliveryMethod, "newsman/rails/delivery_method"
    autoload :DeliveredMessage, "newsman/rails/delivery_method"
    autoload :Job, "newsman/rails/jobs/job"
    autoload :SubscribeJob, "newsman/rails/jobs/subscribe_job"
    autoload :UnsubscribeJob, "newsman/rails/jobs/unsubscribe_job"
    autoload :ImportJob, "newsman/rails/jobs/import_job"
    autoload :OrderSyncJob, "newsman/rails/jobs/order_sync_job"
    autoload :PurchaseStatusJob, "newsman/rails/jobs/purchase_status_job"
    autoload :WebhookEndpoint, "newsman/rails/webhook"
    autoload :Routes, "newsman/rails/webhook"
    autoload :ViewHelper, "newsman/rails/view_helper"
    autoload :Tasks, "newsman/rails/tasks"
    autoload :TestHelper, "newsman/rails/test_helper"

    @lock = Mutex.new
    @client = nil

    class << self
      # @return [ActiveSupport::OrderedOptions] +config.newsman+ of the application (an empty one
      #   when there is no application)
      def config
        app = ::Rails.application
        options = app&.config.respond_to?(:newsman) ? app.config.newsman : nil
        options || ActiveSupport::OrderedOptions.new
      end

      # One setting, from the first place that has it: +config.newsman+, the credentials
      # (+newsman:+), the environment. Blank values count as missing.
      #
      #   Newsman::Rails.setting(:list_id) # 12345
      #
      # @param name [Symbol] one of KEYS
      # @return [Object, nil]
      def setting(name) = lookup(name).first

      # Where a setting was found.
      #
      # @param name [Symbol] one of KEYS
      # @return [String, nil] "config.newsman.token", "credentials newsman.token",
      #   "ENV[\"NEWSMAN_API_TOKEN\"]", or nil when it is not set
      def setting_source(name) = lookup(name).last

      # Raises when +config.newsman+ has a key the bridge does not know, so a typing mistake does
      # not go unnoticed. The application runs it once it is initialized.
      #
      # @return [void]
      # @raise [ConfigurationError]
      def check_config!
        unknown = config.keys.map(&:to_sym) - KEYS
        return if unknown.empty?

        raise ConfigurationError, "config.newsman has unknown keys: #{unknown.join(", ")}. " \
                                  "The keys are: #{KEYS.join(", ")}."
      end

      # The NewsMAN client of the application: one for the process, made at its first use, safe
      # for use by many threads at once.
      #
      #   Newsman::Rails.client.subscriber.save_subscribe(list_id: 12345, email: "ana@example.org",
      #                                                    ip: request.remote_ip)
      #
      # @return [Newsman::Client]
      # @raise [ConfigurationError] when no token is set
      def client
        @lock.synchronize { @client ||= build_client }
      end

      # Puts a client in place of the one made from the configuration (tests); nil forgets it,
      # and the next #client is made from the configuration again.
      #
      # @param client [Newsman::Client, nil]
      def client=(client)
        unless client.nil? || client.is_a?(Newsman::Client)
          raise Newsman::InvalidArgumentError, "Newsman::Rails.client must be a Newsman::Client."
        end

        @lock.synchronize { @client = client }
      end

      # @api private
      # @return [Newsman::Client, nil] the client in use, without making one
      def current_client
        @lock.synchronize { @client }
      end

      # Forgets the client, so the next #client is made from the configuration as it is then.
      #
      # @return [void]
      def reset!
        self.client = nil
      end

      # A new client made from the configuration.
      #
      # @param overrides [Hash] settings of Newsman::Client.new that win over the configuration
      #   (+transport: api+ in tests)
      # @return [Newsman::Client]
      # @raise [ConfigurationError] when no token is set
      def build_client(**overrides)
        settings = client_settings.merge(overrides)
        token = setting(:token)
        return Newsman::Client.new(token.to_s, **settings) if token

        user_id = setting(:user_id)
        api_key = setting(:api_key)
        return Newsman::Client.new(user_id: user_id, api_key: api_key.to_s, **settings) if user_id && api_key

        raise ConfigurationError,
              "NewsMAN is not configured: set config.newsman.token, the credential newsman.token or " \
              "ENV[\"NEWSMAN_API_TOKEN\"] to \"<user id>-<api key>\", from the NewsMAN account, Settings > API."
      end

      # The settings of Newsman::Client.new the configuration gives, without the token.
      #
      # @return [Hash{Symbol => Object}]
      def client_settings
        options = config
        settings = { user_agent_suffix: "newsman-bridge-rails/#{VERSION}" }
        CLIENT_KEYS.each { |key| settings[key] = options[key] unless options[key].nil? }
        logger = options.key?(:logger) ? options[:logger] : ::Rails.logger
        settings[:logger] = logger if logger
        settings
      end

      # The list the email and the jobs use: the one given, else +config.newsman.list_id+.
      #
      # @param given [Integer, String, nil]
      # @return [Integer, String]
      # @raise [ConfigurationError] when there is none
      def list_id(given = nil)
        value = blank?(given) ? setting(:list_id) : given
        if blank?(value)
          raise ConfigurationError, "NewsMAN needs a list: pass list_id, or set config.newsman.list_id (the " \
                                    "credential newsman.list_id, ENV[\"NEWSMAN_LIST_ID\"])."
        end

        value.is_a?(Integer) ? value : value.to_s
      end

      # A mailer that sends through +config.newsman.list_id+ (and +account_id+).
      #
      #   Newsman::Rails.mailer.send_email(from: "shop@example.org", to: "john@example.org",
      #                                    subject: "Your order", html: "<p>Thank you.</p>")
      #
      # @param list_id [Integer, String, nil] another list
      # @param account_id [String, nil] another SMTP account of the list
      # @return [Newsman::TransactionalMailer]
      # @raise [ConfigurationError] when no list is set
      def mailer(list_id: nil, account_id: nil)
        account = blank?(account_id) ? setting(:account_id) : account_id
        Newsman::TransactionalMailer.new(client, list_id: self.list_id(list_id),
                                                 account_id: blank?(account) ? nil : account.to_s)
      end

      # A tracking script for +config.newsman.remarketing_id+, to add the events of a page to.
      # In a view use +newsman_tracking_script+, which also sets the nonce of the page.
      #
      # @return [Newsman::TrackingScript]
      # @raise [ConfigurationError] when no remarketing id is set
      def tracking_script
        remarketing_id = setting(:remarketing_id)
        if blank?(remarketing_id)
          raise ConfigurationError, "The tracking script needs config.newsman.remarketing_id: the id from the " \
                                    "NewsMAN account, Settings > Remarketing."
        end

        Newsman::TrackingScript.new(remarketing_id.to_s)
      end

      # Publishes one webhook event: as the ActiveSupport::Notifications event
      # "newsman.webhook.<type>" (payload: +event:+, +request:+), then to
      # +config.newsman.webhook_handler+ when it is set.
      #
      # @param event [Newsman::Webhook::Event]
      # @param request [ActionDispatch::Request, nil] the request that carried it
      # @return [void]
      def publish_webhook_event(event, request = nil)
        ActiveSupport::Notifications.instrument("#{WEBHOOK_EVENT_PREFIX}#{event.type}", event: event,
                                                                                        request: request)
        handler = webhook_handler
        handler&.call(event)
      end

      # @return [#call, nil] +config.newsman.webhook_handler+: an object with call(event), or the
      #   name of a class (or module) that has one, read at each call so code reloading works
      # @raise [ConfigurationError] when it has no call method
      def webhook_handler
        handler = config[:webhook_handler]
        return nil if blank?(handler)

        handler = handler.to_s.constantize if handler.is_a?(String) || handler.is_a?(Symbol)
        handler = handler.new if handler.is_a?(Class) && !handler.respond_to?(:call)
        unless handler.respond_to?(:call)
          raise ConfigurationError, "config.newsman.webhook_handler must have a call(event) method."
        end

        handler
      end

      # @api private
      def blank?(value) = value.nil? || (value.is_a?(String) && value.strip.empty?)

      private

      def lookup(name)
        name = name.to_sym
        raise Newsman::InvalidArgumentError, "Unknown NewsMAN setting: #{name}." unless KEYS.include?(name)

        value = config[name]
        return [value, "config.newsman.#{name}"] unless blank?(value)

        if CREDENTIAL_KEYS.include?(name)
          value = credential(name)
          return [value, "credentials newsman.#{name}"] unless blank?(value)
        end
        env_name = ENV_NAMES[name]
        value = env_name && ENV.fetch(env_name, nil)
        return [value, "ENV[\"#{env_name}\"]"] unless blank?(value)

        [nil, nil]
      end

      def credential(name)
        credentials = ::Rails.application&.credentials
        section = credentials && credentials[:newsman]
        section.respond_to?(:[]) ? (section[name] || section[name.to_s]) : nil
      rescue StandardError
        nil # Credentials that cannot be read (no key in this environment) hold nothing for us.
      end
    end
  end
end

require_relative "rails/railtie"
