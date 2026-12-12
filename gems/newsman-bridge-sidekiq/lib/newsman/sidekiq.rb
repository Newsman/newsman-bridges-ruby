# frozen_string_literal: true

require "newsman/sdk"
require "sidekiq"
require_relative "sidekiq/version"

module Newsman
  # NewsMAN for Sidekiq: jobs that subscribe, unsubscribe, import subscribers, save orders and
  # send email, tried again only when doing it twice is harmless, and a rate limiter shared by
  # all processes through Redis.
  #
  #   # config/initializers/newsman.rb (or wherever the application sets Sidekiq up)
  #   Newsman::Sidekiq.configure do |config|
  #     config.token = ENV.fetch("NEWSMAN_API_TOKEN")
  #     config.list_id = 12345
  #     config.client_options = { rate_limiter: Newsman::Sidekiq::RedisRateLimiter.new }
  #   end
  #
  #   Newsman::Sidekiq::SubscribeJob.perform_async("ana@example.org", { "ip" => "203.0.113.7" })
  #
  # The token stays in the processes: it is never part of a job.
  module Sidekiq
    # Raised when the configuration lacks what a job needs. It is not a Newsman::Error: a
    # +rescue Newsman::Error+ around API calls does not hide a configuration mistake.
    class ConfigurationError < StandardError
    end

    # The settings of the bridge. Change them in Newsman::Sidekiq.configure.
    class Configuration
      # @return [String, nil] the API token, "<user id>-<api key>"; default ENV["NEWSMAN_API_TOKEN"]
      attr_accessor :token
      # @return [Integer, String, nil] the list the jobs use when they are given none; default
      #   ENV["NEWSMAN_LIST_ID"]
      attr_accessor :list_id
      # @return [String, nil] the SMTP account of the list, for SendEmailJob, when it has several
      attr_accessor :account_id
      # @return [String, nil] the IP address of subscribes and unsubscribes made without one (the
      #   public address of the server)
      attr_accessor :default_ip
      # @return [Hash] other settings of Newsman::Client.new: rate_limiter, timeout, endpoint, ...
      attr_accessor :client_options
      # @return [Newsman::Client, #call, nil] a client to use in place of one made from the token,
      #   or a Proc that returns one (+-> { Newsman::Rails.client }+)
      attr_reader :client

      def initialize
        @token = nil
        @list_id = nil
        @account_id = nil
        @default_ip = nil
        @client_options = {}
        @client = nil
      end

      # @param value [Newsman::Client, #call, nil]
      # @raise [Newsman::InvalidArgumentError] when it is neither
      def client=(value)
        unless value.nil? || value.is_a?(Newsman::Client) || value.respond_to?(:call)
          raise Newsman::InvalidArgumentError, "config.client must be a Newsman::Client, or a Proc that returns one."
        end

        @client = value
      end

      def inspect = "#<Newsman::Sidekiq::Configuration list_id=#{list_id.inspect} token=#{token ? "***" : "nil"}>"
    end

    autoload :RedisRateLimiter, "newsman/sidekiq/redis_rate_limiter"
    autoload :Job, "newsman/sidekiq/jobs"
    autoload :SubscribeJob, "newsman/sidekiq/jobs"
    autoload :UnsubscribeJob, "newsman/sidekiq/jobs"
    autoload :ImportJob, "newsman/sidekiq/jobs"
    autoload :OrderSyncJob, "newsman/sidekiq/jobs"
    autoload :SendEmailJob, "newsman/sidekiq/jobs"

    @lock = Mutex.new
    @config = Configuration.new
    @client = nil

    class << self
      # @return [Configuration] the settings of the bridge
      attr_reader :config

      # Changes the settings; the client is made again from them at its next use.
      #
      #   Newsman::Sidekiq.configure do |config|
      #     config.list_id = 12345
      #   end
      #
      # @yieldparam config [Configuration]
      # @return [Configuration]
      def configure
        yield @config
        @lock.synchronize { @client = nil }
        @config
      end

      # The NewsMAN client of the process: the one of the configuration, else one made from the
      # token at its first use and shared by every job of the process (it is safe for use by many
      # threads at once).
      #
      # @return [Newsman::Client]
      # @raise [ConfigurationError] when there is no client and no token
      def client
        given = @config.client
        if given
          client = given.is_a?(Newsman::Client) ? given : given.call
          return client if client.is_a?(Newsman::Client)

          raise ConfigurationError, "config.client of Newsman::Sidekiq did not return a Newsman::Client."
        end
        @lock.synchronize { @client ||= build_client }
      end

      # The list a job uses: the one given, else config.list_id, else ENV["NEWSMAN_LIST_ID"].
      #
      # @param given [Integer, String, nil]
      # @return [Integer, String]
      # @raise [ConfigurationError] when there is none
      def list_id(given = nil)
        value = [given, @config.list_id, ENV.fetch("NEWSMAN_LIST_ID", nil)].find { |item| !blank?(item) }
        if value.nil?
          raise ConfigurationError, "NewsMAN needs a list: pass \"list_id\", or set config.list_id of " \
                                    "Newsman::Sidekiq (or ENV[\"NEWSMAN_LIST_ID\"])."
        end

        value.is_a?(Integer) ? value : value.to_s
      end

      # Puts the settings back to their defaults and forgets the client (tests).
      #
      # @return [void]
      def reset!
        @lock.synchronize do
          @config = Configuration.new
          @client = nil
        end
      end

      # @api private
      def blank?(value) = value.nil? || (value.is_a?(String) && value.strip.empty?)

      private

      def build_client
        options = { user_agent_suffix: "newsman-bridge-sidekiq/#{VERSION}" }.merge(@config.client_options || {})
        token = [@config.token, ENV.fetch("NEWSMAN_API_TOKEN", nil)].find { |item| !blank?(item) }
        return Newsman::Client.new(token.to_s, **options) if token

        raise ConfigurationError, "NewsMAN is not configured: set config.token of Newsman::Sidekiq (or " \
                                  "ENV[\"NEWSMAN_API_TOKEN\"]) to \"<user id>-<api key>\", from the NewsMAN " \
                                  "account, Settings > API; or give config.client."
      end
    end
  end
end
