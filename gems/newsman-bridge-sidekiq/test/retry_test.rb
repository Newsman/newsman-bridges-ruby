# frozen_string_literal: true

require "test_helper"

class RetryTest < JobTestCase
  JOBS = [Newsman::Sidekiq::SubscribeJob, Newsman::Sidekiq::UnsubscribeJob, Newsman::Sidekiq::ImportJob,
          Newsman::Sidekiq::OrderSyncJob, Newsman::Sidekiq::SendEmailJob].freeze

  def api_error(klass, code, message)
    klass.new(message, code, "subscriber.saveSubscribe")
  end

  def timeout = Newsman::TransportError.new("timed out", reason_code: "TIMEOUT", timed_out: true)
  def refused = Newsman::TransportError.new("refused", reason_code: "CONNECT", connection_failed: true)

  test "a job that hit the rate limit waits 65 seconds, whatever the job" do
    error = api_error(Newsman::RateLimitError, 15, "Too many requests")
    client_side = Newsman::RateLimitError.new("Client-side rate limit", 15, "list.all", 0)

    JOBS.each do |job|
      assert_equal 65, retry_decision(job, error)
      assert_equal 65, retry_decision(job, client_side)
    end
  end

  test "a job whose connection could not be made is tried again as Sidekiq does" do
    JOBS.each { |job| assert_nil retry_decision(job, refused) }
  end

  test "bad input, a missing setting and the refusals of NewsMAN go to the Dead set" do
    errors = [Newsman::InvalidArgumentError.new("bad email"), Newsman::Sidekiq::ConfigurationError.new("no token"),
              api_error(Newsman::AuthenticationError, 21, "Invalid API Key"),
              api_error(Newsman::APIError, 1001, "Invalid email"),
              api_error(Newsman::MissingParameterError, 407, "Missing required param email"),
              ArgumentError.new("wrong number of arguments")]
    JOBS.each { |job| errors.each { |error| assert_equal :kill, retry_decision(job, error), job.name } }
  end

  test "a subscribe after a timeout or an error of NewsMAN is tried again, a confirmation request is not" do
    server = api_error(Newsman::ServerError, 500, "Internal error")

    assert_nil retry_decision(Newsman::Sidekiq::SubscribeJob, timeout, ["ana@example.org", { "ip" => "1.2.3.4" }])
    assert_nil retry_decision(Newsman::Sidekiq::SubscribeJob, server, ["ana@example.org"])
    confirm = ["ana@example.org", { "confirm" => true }]

    assert_equal :kill, retry_decision(Newsman::Sidekiq::SubscribeJob, timeout, confirm)
    assert_nil retry_decision(Newsman::Sidekiq::UnsubscribeJob, timeout, ["ana@example.org"])
    assert_equal :kill, retry_decision(Newsman::Sidekiq::UnsubscribeJob, server, confirm)
  end

  test "imports and order syncs are tried again after a timeout, an email is not" do
    assert_nil retry_decision(Newsman::Sidekiq::ImportJob, timeout)
    assert_nil retry_decision(Newsman::Sidekiq::OrderSyncJob, timeout)
    assert_equal :kill, retry_decision(Newsman::Sidekiq::SendEmailJob, timeout)
    assert_equal :kill, retry_decision(Newsman::Sidekiq::SendEmailJob, api_error(Newsman::ServerError, 500, "x"))
    assert_equal :kill, retry_decision(Newsman::Sidekiq::SendEmailJob, RuntimeError.new("after the send"))
  end

  test "an unreadable answer is tried again only for a 5xx on a job that can run twice" do
    bad_gateway = Newsman::InvalidResponseError.new("bad", operation: "import.jsonl", status: 502, body: "<html>")
    not_json = Newsman::InvalidResponseError.new("bad", operation: "import.jsonl", status: 200, body: "<html>")

    assert_nil retry_decision(Newsman::Sidekiq::ImportJob, bad_gateway)
    assert_equal :kill, retry_decision(Newsman::Sidekiq::ImportJob, not_json)
    assert_equal :kill, retry_decision(Newsman::Sidekiq::SendEmailJob, bad_gateway)
  end

  test "an import stopped after a part was queued is not tried again" do
    error = begin
      begin
        raise Newsman::ServerError.new("Internal error", 500, "import.jsonl")
      rescue Newsman::ServerError => e
        raise Newsman::ImportInterruptedError.new(["imp-1"], 50_000, e)
      end
    rescue Newsman::ImportInterruptedError => e
      e
    end

    assert_equal :kill, retry_decision(Newsman::Sidekiq::ImportJob, error)
  end

  test "a job of the application made from a job of the bridge keeps the rules" do
    job = Class.new(Newsman::Sidekiq::SendEmailJob)

    assert_equal :kill, retry_decision(job, timeout)
    assert_equal 65, retry_decision(job, api_error(Newsman::RateLimitError, 15, "Too many requests"))
  end

  test "the rules run inside Sidekiq: a job that hit the rate limit raises for Sidekiq to retry it" do
    @api.reply_error(15, "Too many requests")
    Newsman::Sidekiq::SubscribeJob.perform_async("ana@example.org", { "ip" => "203.0.113.7" })

    assert_raises(Newsman::RateLimitError) { Newsman::Sidekiq::SubscribeJob.drain }
  end
end
