# frozen_string_literal: true

module Newsman
  module Rails
    # The webhook endpoint: a Rack app that hands each call to the SDK's
    # Newsman::Webhook::RackApp with the secret of the configuration, and publishes each event
    # (see Newsman::Rails.publish_webhook_event). Mount it with the +newsman_webhook+ route helper.
    #
    # The secret is read at each call (+config.newsman.webhook_secret+, the credential
    # newsman.webhook_secret, ENV["NEWSMAN_WEBHOOK_SECRET"]). Without one the endpoint answers 404
    # to everything: NewsMAN does not sign its calls, the secret in the URL is what proves where a
    # call comes from. A wrong secret is answered 403.
    class WebhookEndpoint
      NOT_FOUND = [404, { "content-type" => "text/plain; charset=utf-8", "content-length" => "9" },
                   ["Not Found"]].freeze
      private_constant :NOT_FOUND

      # @param secret [String, nil] a secret for this endpoint, in place of the configured one
      # @param secret_param [String] the query parameter that carries the secret
      def initialize(secret: nil, secret_param: Newsman::Webhook::DEFAULT_SECRET_PARAM)
        @secret = secret
        @secret_param = secret_param.to_s
        freeze
      end

      # @param env [Hash] the Rack env of the request
      # @return [Array] the Rack answer
      def call(env)
        secret = @secret || Newsman::Rails.setting(:webhook_secret)
        return NOT_FOUND.dup if Newsman::Rails.blank?(secret) || env["REQUEST_METHOD"] != "POST"

        request = ActionDispatch::Request.new(env)
        app = Newsman::Webhook::RackApp.new(secret: secret.to_s, secret_param: @secret_param) do |event|
          Newsman::Rails.publish_webhook_event(event, request)
        end
        app.call(env)
      end

      def inspect = "#<Newsman::Rails::WebhookEndpoint secret_param=#{@secret_param.inspect}>"
    end

    # The +newsman_webhook+ helper of config/routes.rb.
    module Routes
      # Mounts the webhook endpoint (POST only).
      #
      #   # config/routes.rb
      #   Rails.application.routes.draw do
      #     newsman_webhook "/newsman/webhook"
      #   end
      #
      # Register the URL in NewsMAN with the secret as a query parameter:
      # +newsman_webhook_url(secret: Newsman::Rails.setting(:webhook_secret))+, which gives
      # "https://shop.example.org/newsman/webhook?secret=...".
      #
      # @param path [String] where the endpoint is
      # @param as [Symbol] the name of the route
      # @param secret [String, nil] a secret for this endpoint, in place of the configured one
      def newsman_webhook(path = "/newsman/webhook", as: :newsman_webhook, secret: nil)
        mount WebhookEndpoint.new(secret: secret), at: path, as: as, via: :post
      end
    end
  end
end
