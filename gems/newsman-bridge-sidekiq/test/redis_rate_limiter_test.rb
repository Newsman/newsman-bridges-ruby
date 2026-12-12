# frozen_string_literal: true

require "test_helper"
require "connection_pool"

class RedisRateLimiterTest < Minitest::Test
  include RedisSupport

  def setup
    require_redis!
    @prefix = "newsman:test:#{SecureRandom.hex(8)}:"
    @waits = []
  end

  def teardown
    delete_keys("#{@prefix}*") if @prefix
    redis.close
  end

  test "calls inside the limit do not wait" do
    operation, limit = limited_operation
    pace = limiter
    limit.calls.times { pace.acquire(operation) }

    assert_empty @waits
  end

  test "the call over the limit waits until the oldest call leaves the window" do
    operation, limit = limited_operation
    pace = limiter
    limit.calls.times { pace.acquire(operation) }

    pace.acquire(operation)
    pace.acquire(operation)

    assert_equal 2, @waits.length
    assert_operator @waits[0], :>, limit.seconds - 2
    assert_operator @waits[0], :<=, limit.seconds
    # The second one is booked behind the second oldest call: about the same wait, not double.
    assert_operator @waits[1], :>, limit.seconds - 2
    assert_operator @waits[1], :<=, limit.seconds
  end

  test "the place after a full window is booked one window later" do
    operation, limit = limited_operation
    pace = limiter(max_wait: 1000)
    (limit.calls * 2).times { pace.acquire(operation) }

    pace.acquire(operation)

    assert_operator @waits.last, :>, (limit.seconds * 2) - 2
    assert_operator @waits.last, :<=, limit.seconds * 2
  end

  test "two limiters share the count through Redis" do
    operation, limit = limited_operation
    first = limiter
    second = limiter
    limit.calls.times { first.acquire(operation) }

    second.acquire(operation)

    assert_equal 1, @waits.length
  end

  test "accounts with their own prefix do not share the count" do
    operation, limit = limited_operation
    first = limiter("#{@prefix}1:")
    second = limiter("#{@prefix}2:")
    limit.calls.times { first.acquire(operation) }

    second.acquire(operation)

    assert_empty @waits
  end

  test "a wait longer than accepted raises and books nothing" do
    operation, limit = limited_operation
    pace = limiter(max_wait: 1.0)
    limit.calls.times { pace.acquire(operation) }

    error = assert_raises(Newsman::RateLimitError) { pace.acquire(operation) }

    assert_match(/\AClient-side rate limit: #{Regexp.escape(operation)} allows #{limit.calls} calls/, error.message)
    assert_predicate error, :client_side?
    assert_empty @waits
    assert_equal limit.calls, redis.call("ZCARD", "#{@prefix}#{limit.bucket}")
  end

  test "a share lowers the limit" do
    operation, limit = limited_operation
    pace = limiter(share: 0.5)
    [1, limit.calls / 2].max.times { pace.acquire(operation) }

    assert_empty @waits

    pace.acquire(operation)

    assert_equal 1, @waits.length
  end

  test "an operation without a limit touches nothing" do
    exempt = Newsman.operations.find { |operation| Newsman.operation_rate_limit(operation).nil? }
    limiter.acquire(exempt)

    assert_empty @waits
    assert_empty redis.call("KEYS", "#{@prefix}*")
  end

  test "the keys expire by themselves" do
    operation, limit = limited_operation
    limiter.acquire(operation)
    ttl = redis.call("PTTL", "#{@prefix}#{limit.bucket}")

    assert_operator ttl, :>, 0
    assert_operator ttl, :<=, (limit.seconds * 1000) + 1000
  end

  test "the script is sent whole when Redis does not have it" do
    operation, limit = limited_operation
    sent = []
    real = RedisClient.new(url: URL)
    # A connection whose Redis forgot the script (after a restart or SCRIPT FLUSH).
    forgetful = Object.new
    forgetful.define_singleton_method(:call) do |*command|
      sent << command.first
      raise RedisClient::CommandError, "NOSCRIPT No matching script." if command.first == "EVALSHA"

      real.call(*command)
    end
    Newsman::Sidekiq::RedisRateLimiter.new(redis: forgetful, key_prefix: @prefix).acquire(operation)

    assert_equal %w[EVALSHA EVAL], sent
    assert_equal 1, redis.call("ZCARD", "#{@prefix}#{limit.bucket}")
  end

  test "a connection pool works, and so does the Redis of Sidekiq" do
    operation, limit = limited_operation
    pool = ConnectionPool.new(size: 2) { RedisClient.new(url: URL) }
    pooled = Newsman::Sidekiq::RedisRateLimiter.new(redis: pool, key_prefix: @prefix, sleep: ->(s) { @waits << s })
    (limit.calls - 1).times { pooled.acquire(operation) }

    sidekiq = Newsman::Sidekiq::RedisRateLimiter.new(key_prefix: @prefix, sleep: ->(s) { @waits << s })
    sidekiq.acquire(operation)

    assert_empty @waits
    sidekiq.acquire(operation)

    assert_equal 1, @waits.length
  end

  test "the client asks the limiter before every call" do
    api = Newsman::Testing::MockAPI.new.reply([]).reply([])
    client = api.client(rate_limiter: limiter)
    client.list.all
    client.list.all
    limit = Newsman.operation_rate_limit("list.all")

    assert_equal 2, redis.call("ZCARD", "#{@prefix}#{limit.bucket}")
  end

  test "bad settings are refused" do
    assert_raises(Newsman::InvalidArgumentError) { Newsman::Sidekiq::RedisRateLimiter.new(redis: "localhost") }
    assert_raises(Newsman::InvalidArgumentError) { Newsman::Sidekiq::RedisRateLimiter.new(key_prefix: "") }
    assert_raises(Newsman::InvalidArgumentError) { Newsman::Sidekiq::RedisRateLimiter.new(share: 2) }
  end

  private

  # An operation with a small limit of its own.
  def limited_operation
    Newsman.operations.each do |operation|
      limit = Newsman.operation_rate_limit(operation)
      return [operation, limit] if limit && limit.bucket != "account" && limit.calls <= 20
    end

    flunk "The API description has no operation with a small limit of its own."
  end

  def limiter(prefix = @prefix, **)
    Newsman::Sidekiq::RedisRateLimiter.new(redis: RedisClient.new(url: URL), key_prefix: prefix,
                                           sleep: ->(seconds) { @waits << seconds }, **)
  end
end
