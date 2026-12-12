# frozen_string_literal: true

require "newsman/sdk"
require "sinatra/base"
require_relative "sinatra/version"

module Newsman
  # NewsMAN for Sinatra: settings, the API client as a helper, a route for NewsMAN's webhooks, the
  # remarketing tracking script.
  #
  #   class App < Sinatra::Base
  #     register Newsman::Sinatra
  #     set :newsman_list_id, 12345
  #
  #     post "/signup" do
  #       newsman.subscriber.save_subscribe(list_id: settings.newsman_list_id, email: params[:email],
  #                                         ip: request.ip)
  #     end
  #
  #     newsman_webhook "/newsman/webhook" do |event|
  #       User.unsubscribe(event.email) if event.should_stop_sending?
  #     end
  #   end
  module Sinatra
    # Raised when the settings lack what a feature needs. It is not a Newsman::Error: a
    # +rescue Newsman::Error+ around API calls does not hide a configuration mistake.
    class ConfigurationError < StandardError
    end

    # Where the webhook route is when no path is given.
    DEFAULT_WEBHOOK_PATH = "/newsman/webhook"
    # The Rack env key a middleware can put the Content Security Policy nonce of the request in.
    NONCE_ENV = "newsman.csp_nonce"

    # The settings and their defaults: a Proc is read at each use, so a value in the environment
    # can change without a restart.
    SETTINGS = {
      newsman_token: -> { ENV.fetch("NEWSMAN_API_TOKEN", nil) },
      newsman_list_id: -> { ENV.fetch("NEWSMAN_LIST_ID", nil) },
      newsman_account_id: nil,
      newsman_remarketing_id: -> { ENV.fetch("NEWSMAN_REMARKETING_ID", nil) },
      newsman_webhook_secret: -> { ENV.fetch("NEWSMAN_WEBHOOK_SECRET", nil) },
      newsman_client_options: {}
    }.freeze

    @lock = Mutex.new

    class << self
      # Sets the extension up on an application (Sinatra calls it for +register Newsman::Sinatra+).
      # A setting the application set before is kept.
      #
      # @param app [Class] the Sinatra application
      # @return [void]
      def registered(app)
        SETTINGS.each { |name, value| app.set(name, value) unless app.respond_to?(name) }
        app.extend(ClassMethods)
        app.helpers(Helpers)
      end

      # @api private
      def synchronize(&) = @lock.synchronize(&)

      # @api private
      def blank?(value) = value.nil? || (value.is_a?(String) && value.strip.empty?)

      # A new client made from the settings of an application.
      #
      # @param settings [Class] the application
      # @return [Newsman::Client]
      # @raise [ConfigurationError] when there is no token
      def build_client(settings)
        token = settings.newsman_token
        if blank?(token)
          raise ConfigurationError, "NewsMAN is not configured: set :newsman_token (or ENV[\"NEWSMAN_API_TOKEN\"]) " \
                                    "to \"<user id>-<api key>\", from the NewsMAN account, Settings > API."
        end

        options = (settings.newsman_client_options || {}).transform_keys(&:to_sym)
        Newsman::Client.new(token.to_s, user_agent_suffix: "newsman-bridge-sinatra/#{VERSION}", **options)
      end
    end

    # The class methods the extension adds to the application.
    module ClassMethods
      # The NewsMAN client of the application: one for the process, made at its first use, safe
      # for use by many threads at once. In a route use the +newsman+ helper.
      #
      # @return [Newsman::Client]
      # @raise [ConfigurationError] when there is no token
      def newsman_client
        Newsman::Sinatra.synchronize { @newsman_client ||= Newsman::Sinatra.build_client(self) }
      end

      # Puts a client in place of the one made from the settings (tests); nil forgets it, and the
      # next one is made from the settings again.
      #
      # @param client [Newsman::Client, nil]
      def newsman_client=(client)
        unless client.nil? || client.is_a?(Newsman::Client)
          raise Newsman::InvalidArgumentError, "newsman_client must be a Newsman::Client."
        end

        Newsman::Sinatra.synchronize { @newsman_client = client }
      end

      # Adds the route NewsMAN posts its webhook events to (POST only). The block runs once for
      # each event, in the scope of the request (helpers, +settings+, +logger+ work in it).
      #
      #   newsman_webhook "/newsman/webhook" do |event|
      #     User.where(email: event.email).update(newsletter: false) if event.should_stop_sending?
      #   end
      #
      # Register the URL in NewsMAN with the secret as a query parameter:
      # "https://shop.example.org/newsman/webhook?secret=...". NewsMAN does not sign its calls: the
      # secret in the URL is what proves where a call comes from. A wrong secret is answered 403;
      # without a secret in the settings the route answers 404. A body that does not hold events
      # is answered 400; a block that raises makes the route answer 500, and NewsMAN sends the
      # call again.
      #
      # @param path [String] where the route is
      # @param secret [String, nil] a secret for this route, in place of +settings.newsman_webhook_secret+
      # @param secret_param [String] the query parameter that carries the secret
      # @param max_bytes [Integer] the largest body read, in bytes
      # @yieldparam event [Newsman::Webhook::Event] one event
      # @return [void]
      # @raise [Newsman::InvalidArgumentError] without a block, or with an empty secret
      def newsman_webhook(path = DEFAULT_WEBHOOK_PATH, secret: nil, secret_param: Newsman::Webhook::DEFAULT_SECRET_PARAM,
                          max_bytes: Newsman::Webhook::DEFAULT_MAX_BYTES, &handler)
        unless handler
          raise Newsman::InvalidArgumentError,
                "newsman_webhook needs a block: newsman_webhook(\"#{path}\") { |event| ... }"
        end
        unless secret.nil? || (secret.is_a?(String) && !secret.empty?)
          raise Newsman::InvalidArgumentError, "The secret of newsman_webhook must be a non-empty String."
        end

        post(path) do
          expected = secret || settings.newsman_webhook_secret
          halt 404 if Newsman::Sinatra.blank?(expected)

          scope = self
          app = Newsman::Webhook::RackApp.new(secret: expected.to_s, secret_param: secret_param,
                                              max_bytes: max_bytes) { |event| scope.instance_exec(event, &handler) }
          app.call(request.env)
        end
      end
    end

    # The helpers the extension adds to the routes and the templates.
    module Helpers
      # @return [Newsman::Client] the NewsMAN client of the application
      # @raise [ConfigurationError] when there is no token
      def newsman = settings.newsman_client

      # A mailer that sends through +settings.newsman_list_id+ (and +newsman_account_id+).
      #
      #   newsman_mailer.send_email(from: "shop@example.org", to: "john@example.org", subject: "Your order",
      #                             html: "<p>Thank you.</p>")
      #
      # @param list_id [Integer, String, nil] another list
      # @param account_id [String, nil] another SMTP account of the list
      # @return [Newsman::TransactionalMailer]
      # @raise [ConfigurationError] when there is no list
      def newsman_mailer(list_id: nil, account_id: nil)
        list = Newsman::Sinatra.blank?(list_id) ? settings.newsman_list_id : list_id
        if Newsman::Sinatra.blank?(list)
          raise ConfigurationError, "Sending email through NewsMAN needs a list: set :newsman_list_id (or " \
                                    "ENV[\"NEWSMAN_LIST_ID\"]), or pass list_id."
        end

        account = Newsman::Sinatra.blank?(account_id) ? settings.newsman_account_id : account_id
        Newsman::TransactionalMailer.new(newsman, list_id: list.is_a?(Integer) ? list : list.to_s,
                                                  account_id: Newsman::Sinatra.blank?(account) ? nil : account.to_s)
      end

      # The tracking script element (NewsMAN Remarketing), for +settings.newsman_remarketing_id+.
      # Put it before the closing body tag of the layout.
      #
      #   <%= newsman_tracking_script %>
      #
      #   <%# a page that reports more than the page view %>
      #   <%= newsman_tracking_script { |script| script.view_product({ "id" => @product.sku }) } %>
      #
      # The nonce of the Content Security Policy is the one given, else the one of the
      # +content_security_policy_nonce+ helper when the application has one, else
      # +request.env["newsman.csp_nonce"]+ when a middleware put it there.
      #
      # @param script [Newsman::TrackingScript, nil] a prepared script; default one for
      #   +settings.newsman_remarketing_id+
      # @param nonce [String, nil] the nonce of the page's Content Security Policy
      # @yieldparam script [Newsman::TrackingScript] to add the events of the page
      # @return [String] the script element; empty when no script is given and no remarketing id is set
      # @raise [ConfigurationError] when a block is given and no remarketing id is set
      def newsman_tracking_script(script = nil, nonce: nil)
        if script.nil?
          remarketing_id = settings.newsman_remarketing_id
          if Newsman::Sinatra.blank?(remarketing_id)
            return "" unless block_given?

            raise ConfigurationError, "The tracking script needs :newsman_remarketing_id (or " \
                                      "ENV[\"NEWSMAN_REMARKETING_ID\"]): the id from the NewsMAN account, " \
                                      "Settings > Remarketing."
          end
          script = Newsman::TrackingScript.new(remarketing_id.to_s)
        elsif !script.is_a?(Newsman::TrackingScript)
          raise Newsman::InvalidArgumentError, "newsman_tracking_script takes a Newsman::TrackingScript, or nothing."
        end
        yield script if block_given?
        nonce = newsman_csp_nonce if Newsman::Sinatra.blank?(nonce)
        script.nonce(nonce.to_s) unless Newsman::Sinatra.blank?(nonce)
        # The script encodes every value it prints for use inside a script element.
        script.render
      end

      private

      def newsman_csp_nonce
        return content_security_policy_nonce if respond_to?(:content_security_policy_nonce, true)

        request.env[NONCE_ENV]
      end
    end
  end
end
