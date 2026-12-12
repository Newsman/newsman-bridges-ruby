# frozen_string_literal: true

require "test_helper"

class WebhookTest < ActionDispatch::IntegrationTest
  EVENTS = [
    { "type" => "unsub", "data" => { "email" => "ana@example.org" } },
    { "type" => "click", "data" => { "email" => "john@example.org", "link" => "https://shop.example.org/" } }
  ].freeze

  def post_events(path, events = EVENTS)
    post path, params: { "newsman_events" => JSON.generate(events) }
  end

  def collect(pattern)
    received = []
    subscriber = ActiveSupport::Notifications.subscribe(pattern) { |event| received << event }
    yield
    received
  ensure
    ActiveSupport::Notifications.unsubscribe(subscriber)
  end

  test "each event is published as newsman.webhook.<type>" do
    received = collect(/\Anewsman\.webhook\./) { post_events "/newsman/webhook?secret=secret-for-tests" }

    assert_response :ok
    assert_equal %w[newsman.webhook.unsub newsman.webhook.click], received.map(&:name)
    event = received.first.payload[:event]

    assert_kind_of Newsman::Webhook::Event, event
    assert_equal "ana@example.org", event.email
    assert_predicate event, :should_stop_sending?
    assert_kind_of ActionDispatch::Request, received.first.payload[:request]
  end

  test "the configured handler gets each event" do
    events = []
    with_newsman_config(webhook_handler: ->(event) { events << event }) do
      post_events "/newsman/webhook?secret=secret-for-tests"
    end

    assert_equal %w[unsub click], events.map(&:type)
  end

  test "the handler can be the name of a class with a call method" do
    handler_class = Class.new do
      class << self
        attr_accessor :events
      end
      self.events = []
      def self.call(event) = events << event
    end
    stub_const_name = "NewsmanTestWebhookHandler"
    Object.const_set(stub_const_name, handler_class)
    with_newsman_config(webhook_handler: stub_const_name) do
      post_events "/newsman/webhook?secret=secret-for-tests"
    end

    assert_equal 2, handler_class.events.length
  ensure
    Object.send(:remove_const, stub_const_name) if Object.const_defined?(stub_const_name)
  end

  test "a wrong secret is refused and nothing is published" do
    received = collect(/\Anewsman\.webhook\./) { post_events "/newsman/webhook?secret=wrong" }

    assert_response :forbidden
    assert_empty received
  end

  test "without a secret in the configuration the endpoint answers 404" do
    with_newsman_config(webhook_secret: nil) do
      post_events "/newsman/webhook?secret="

      assert_response :not_found
      post_events "/newsman/webhook"

      assert_response :not_found
    end
  end

  test "the secret is also read from the environment" do
    with_newsman_config(webhook_secret: nil) do
      with_env("NEWSMAN_WEBHOOK_SECRET" => "from-env") do
        post_events "/newsman/webhook?secret=from-env"

        assert_response :ok
      end
    end
  end

  test "a route can have a secret of its own" do
    post_events "/hooks/second?secret=secret-for-tests"

    assert_response :forbidden
    post_events "/hooks/second?secret=second-secret"

    assert_response :ok
  end

  test "only POST reaches the endpoint" do
    get "/newsman/webhook?secret=secret-for-tests"

    assert_response :not_found
  end

  test "events that cannot be read are answered 400" do
    post "/newsman/webhook?secret=secret-for-tests", params: { "newsman_events" => "{not json" }

    assert_response :bad_request
  end

  test "the route helper gives the URL to register in NewsMAN" do
    assert_equal "http://www.example.com/newsman/webhook?secret=abc", newsman_webhook_url(secret: "abc")
  end

  test "a failing handler is answered 500 so NewsMAN sends the call again" do
    with_newsman_config(webhook_handler: ->(_event) { raise "store is down" }) do
      post_events "/newsman/webhook?secret=secret-for-tests"

      assert_response :internal_server_error
    end
  end
end
