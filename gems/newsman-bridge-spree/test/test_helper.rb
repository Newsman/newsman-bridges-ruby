# frozen_string_literal: true

ENV["RAILS_ENV"] = "test"
# The tests set what they need; nothing comes from the machine.
%w[NEWSMAN_API_TOKEN NEWSMAN_LIST_ID NEWSMAN_REMARKETING_ID NEWSMAN_WEBHOOK_SECRET].each { |name| ENV.delete(name) }

# The dummy application Spree's generator makes (bundle exec rake test_app): Spree 6 on SQLite.
dummy = File.expand_path("../spec/dummy/config/environment.rb", __dir__)
abort "The dummy application is missing: run `bundle exec rake test_app` first." unless File.exist?(dummy)
# The Store API, as in a store: the payloads of the events come from its serializers.
require "spree_api"
require dummy

# The settings are read when they are used, so they can be set after the application started.
Rails.application.configure do
  config.logger = Logger.new(nil)
  config.newsman.token = "12345-testkey"
  config.newsman.list_id = 12_345
  config.newsman.remarketing_id = "1-12345-3-abcdef"
  config.newsman.logger = false
  # Nothing leaves the machine: a call no test prepared raises.
  config.newsman.transport = Newsman::Testing::MockAPI.new
end
ActiveRecord::Base.logger = nil
ActiveJob::Base.queue_adapter = :test
ActionMailer::Base.delivery_method = :test
Newsman::Rails.reset!

require "rails/test_help"
require "newsman/rails/test_helper"
require "ffaker"
require "spree/testing_support/factories"

module NewsmanSpreeTestSupport
  # Changes config.newsman_spree for the block, then puts it back.
  def with_spree_config(**values)
    config = Rails.application.config.newsman_spree
    saved = values.keys.to_h { |key| [key, [config.key?(key), config[key]]] }
    values.each { |key, value| config[key] = value }
    yield
  ensure
    saved&.each { |key, (had, value)| had ? config[key] = value : config.delete(key) }
  end

  # The jobs enqueued, of one class.
  def jobs_of(job_class)
    enqueued_jobs.select { |job| job["job_class"] == job_class.name }
  end

  def store
    @store ||= Spree::Store.default&.persisted? ? Spree::Store.default : create(:store, default: true)
  end
end

module ActiveSupport
  class TestCase
    include FactoryBot::Syntax::Methods
    include ActiveJob::TestHelper
    include Newsman::Rails::TestHelper
    include NewsmanSpreeTestSupport
  end
end
