# frozen_string_literal: true

# The tests set what they need; nothing comes from the machine.
%w[NEWSMAN_API_TOKEN NEWSMAN_LIST_ID].each { |name| ENV.delete(name) }

require "newsman/bridge/sidekiq"
require "minitest/autorun"

# Jobs are kept in memory (Sidekiq::Testing), not pushed to Redis.
if Sidekiq.respond_to?(:testing!)
  Sidekiq.testing!(:fake)
else
  require "sidekiq/testing"
  Sidekiq::Testing.fake!
end

module Minitest
  class Test
    # Test names as sentences: test "stops on an empty page" do ... end
    def self.test(name, &)
      method_name = "test_#{name.gsub(/[^A-Za-z0-9]+/, "_")}"
      raise "Test defined twice: #{name}" if method_defined?(method_name)

      define_method(method_name, &)
    end
  end
end

# A test whose jobs talk to the fake API of the SDK (Newsman::Testing::MockAPI).
class JobTestCase < Minitest::Test
  def setup
    Sidekiq::Job.clear_all
    @api = Newsman::Testing::MockAPI.new
    api = @api
    Newsman::Sidekiq.configure do |config|
      config.client = api.client
      config.list_id = 12_345
    end
  end

  def teardown
    Sidekiq::Job.clear_all
    Newsman::Sidekiq.reset!
  end

  # What Sidekiq does with the job after the error: seconds, :kill, or nil (its usual wait).
  def retry_decision(job_class, error, args = [])
    job_class.sidekiq_retry_in_block.call(0, error, { "class" => job_class.name, "args" => args })
  end
end

# The tests that need Redis use a database of their own (11 unless NEWSMAN_TEST_REDIS_URL says
# otherwise), keys of their own, and remove them. Without a Redis they are skipped.
module RedisSupport
  URL = ENV.fetch("NEWSMAN_TEST_REDIS_URL", "redis://127.0.0.1:6379/11")

  def redis
    @redis ||= RedisClient.new(url: URL)
  end

  def require_redis!
    redis.call("PING")
  rescue RedisClient::CannotConnectError
    skip "No Redis at #{URL} (set NEWSMAN_TEST_REDIS_URL)."
  end

  def delete_keys(pattern)
    keys = redis.call("KEYS", pattern)
    redis.call("DEL", *keys) unless keys.empty?
  end
end

# Sidekiq itself talks to the same test database.
Sidekiq.default_configuration.redis = { url: RedisSupport::URL }
Sidekiq.default_configuration.logger.level = Logger::WARN
