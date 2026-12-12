# frozen_string_literal: true

require "logger"
require "rails"
require "action_controller/railtie"
require "action_view/railtie"
require "action_mailer/railtie"
require "active_job/railtie"
require "newsman/bridge/rails"

module Dummy
  class Application < Rails::Application
    config.load_defaults Rails::VERSION::STRING.to_f
    config.root = File.expand_path("..", __dir__)
    config.eager_load = false
    config.logger = Logger.new(nil)
    config.secret_key_base = "0" * 64
    config.hosts.clear
    config.active_job.queue_adapter = :test
    config.action_mailer.delivery_method = :newsman
    config.action_mailer.default_url_options = { host: "shop.example.org" }

    config.newsman.token = "12345-testkey"
    config.newsman.list_id = 12_345
    config.newsman.remarketing_id = "1-12345-3-abcdef"
    config.newsman.webhook_secret = "secret-for-tests"
    # Nothing leaves the machine: a call no test prepared raises.
    config.newsman.transport = Newsman::Testing::MockAPI.new

    config.content_security_policy do |policy|
      policy.script_src :self
    end
    config.content_security_policy_nonce_generator = ->(_request) { "nonce-for-tests" }
    config.content_security_policy_nonce_directives = %w[script-src]
  end
end
