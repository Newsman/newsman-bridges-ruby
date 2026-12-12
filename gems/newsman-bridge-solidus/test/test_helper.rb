# frozen_string_literal: true

ENV["RAILS_ENV"] = "test"
# The tests set what they need; nothing comes from the machine.
%w[NEWSMAN_API_TOKEN NEWSMAN_LIST_ID NEWSMAN_REMARKETING_ID NEWSMAN_WEBHOOK_SECRET].each { |name| ENV.delete(name) }

# The application of Solidus's own test support: solidus_core on SQLite, in tmp/spec/dummy. The
# engines come first: the application lists the engines (and their migrations) when it is
# defined.
require "rails"
require "solidus_core"
require "solidus_legacy_promotions"
require "newsman/bridge/solidus"
require "spree/testing_support/dummy_app"

DummyApp::Application.configure do
  config.logger = Logger.new(nil)
  config.active_record.verbose_query_logs = false
  config.newsman.token = "12345-testkey"
  config.newsman.list_id = 12_345
  config.newsman.remarketing_id = "1-12345-3-abcdef"
  config.newsman.logger = false
  # Nothing leaves the machine: a call no test prepared raises.
  config.newsman.transport = Newsman::Testing::MockAPI.new
end

root = File.expand_path("../tmp", __dir__)
FileUtils.mkdir_p(File.join(root, "spec/dummy/db"))
DummyApp.setup(gem_root: root, lib_name: "newsman_bridge_solidus", auto_migrate: false)
ActiveRecord::Migration.verbose = false
migrations = ActiveRecord::Base.connection_pool.migration_context
if migrations.needs_migration?
  migrations.migrate
  # Some migrations read a table before a later one adds its last columns: the models forget
  # what they read, or the first run on a new checkout fails.
  ActiveRecord::Base.descendants.each(&:reset_column_information)
end

require "rails/test_help"
require "newsman/rails/test_helper"
require "spree/testing_support/factory_bot"
require "solidus_legacy_promotions/testing_support/factory_bot"
Spree::TestingSupport::FactoryBot.add_definitions!
SolidusLegacyPromotions::TestingSupport::FactoryBot.add_paths_and_load!

module NewsmanSolidusTestSupport
  # Changes config.newsman_solidus for the block, then puts it back.
  def with_solidus_config(**values)
    config = Rails.application.config.newsman_solidus
    saved = values.keys.to_h { |key| [key, [config.key?(key), config[key]]] }
    values.each { |key, value| config[key] = value }
    yield
  ensure
    saved&.each { |key, (had, value)| had ? config[key] = value : config.delete(key) }
  end

  # The jobs enqueued during the block, of one class.
  def jobs_of(job_class)
    enqueued_jobs.select { |job| job["job_class"] == job_class.name }
  end
end

module ActiveSupport
  class TestCase
    include FactoryBot::Syntax::Methods
    include ActiveJob::TestHelper
    include Newsman::Rails::TestHelper
    include NewsmanSolidusTestSupport
  end
end
