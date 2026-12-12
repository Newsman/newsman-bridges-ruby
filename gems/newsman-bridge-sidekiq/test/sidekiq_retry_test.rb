# frozen_string_literal: true

require "test_helper"
require "sidekiq/capsule"
require "sidekiq/job_retry"

# The retry rules inside the retry code of Sidekiq itself, with a real Redis.
class SidekiqRetryTest < JobTestCase
  include RedisSupport

  def setup
    require_redis!
    super
    @redis_ready = true
    delete_keys("retry")
    delete_keys("dead")
  end

  def teardown
    if @redis_ready
      delete_keys("retry")
      delete_keys("dead")
    end
    redis.close
    super
  end

  # Runs a job the way a Sidekiq process does, failures included.
  def run_job(job_class, *args)
    message = { "class" => job_class.name, "args" => args, "queue" => "default", "jid" => SecureRandom.hex(12),
                "retry" => 10 }
    retrier = Sidekiq::JobRetry.new(Sidekiq.default_configuration.default_capsule)
    retrier.local(job_class.new, Sidekiq.dump_json(message), "default") { job_class.new.perform(*args) }
  rescue Sidekiq::JobRetry::Handled
    nil
  end

  test "a job that hit the rate limit is put in the retry set 65 seconds or more later" do
    @api.reply_error(15, "Too many requests")
    started = Time.now.to_f
    run_job(Newsman::Sidekiq::SubscribeJob, "ana@example.org", { "ip" => "203.0.113.7" })
    _payload, at = redis.call("ZRANGE", "retry", 0, -1, "WITHSCORES").flatten

    assert_operator at.to_f - started, :>=, 65
    assert_operator at.to_f - started, :<, 80
    assert_equal 0, redis.call("ZCARD", "dead")
  end

  test "an email that timed out goes to the Dead set, not to the retries" do
    @api.fail("timed out", timed_out: true)
    run_job(Newsman::Sidekiq::SendEmailJob, { "from" => "shop@example.org", "to" => "john@example.org",
                                              "subject" => "Hello", "html" => "<p>Hi</p>" })

    assert_equal 0, redis.call("ZCARD", "retry")
    assert_equal 1, redis.call("ZCARD", "dead")
  end
end
