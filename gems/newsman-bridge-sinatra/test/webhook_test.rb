# frozen_string_literal: true

require "test_helper"

class WebhookTest < SinatraTestCase
  def setup
    @received = received = []
    make_app do
      set :newsman_webhook_secret, "s3cret"
      helpers(Module.new do
        define_method(:remember) do |event|
          settings.received << [event.type, event.email, request.path]
        end
      end)
      set :received, received
      newsman_webhook "/newsman/webhook" do |event|
        remember(event)
      end
      newsman_webhook "/other/webhook", secret: "other" do |event|
        raise "Cannot handle #{event.type}" if event.type == "bounce"

        settings.received << [:other, event.email]
      end
    end
  end

  FORM = { "CONTENT_TYPE" => "application/x-www-form-urlencoded" }.freeze

  def events
    [{ "type" => "unsub", "timestamp" => 1_700_000_000, "data" => { "email" => "ana@example.org" } },
     { "type" => "spam", "data" => { "email" => "john@example.org" } }]
  end

  test "each event of a call runs the block, in the scope of the request" do
    post "/newsman/webhook?secret=s3cret", webhook_body(events), FORM

    assert_equal 200, last_response.status
    assert_equal [["unsub", "ana@example.org", "/newsman/webhook"], ["spam", "john@example.org", "/newsman/webhook"]],
                 @received
  end

  test "a wrong or missing secret is answered 403 and runs nothing" do
    post "/newsman/webhook?secret=wrong", webhook_body(events), FORM

    assert_equal 403, last_response.status

    post "/newsman/webhook", webhook_body(events), FORM

    assert_equal 403, last_response.status
    assert_empty @received
  end

  test "without a secret in the settings the route answers 404" do
    app.set :newsman_webhook_secret, nil
    post "/newsman/webhook?secret=", webhook_body(events), FORM

    assert_equal 404, last_response.status
    assert_empty @received
  end

  test "the secret is read from the environment at each call" do
    app.set :newsman_webhook_secret, -> { ENV.fetch("NEWSMAN_WEBHOOK_SECRET", nil) }
    with_env("NEWSMAN_WEBHOOK_SECRET" => "from-env") do
      post "/newsman/webhook?secret=from-env", webhook_body(events), FORM
    end

    assert_equal 200, last_response.status
    assert_equal 2, @received.length
  end

  test "a body that does not hold events is answered 400" do
    post "/newsman/webhook?secret=s3cret", "newsman_events=%7B%22not%22", FORM

    assert_equal 400, last_response.status
    assert_empty @received
  end

  test "a route with a secret of its own; a block that raises gives 500 so NewsMAN sends the call again" do
    post "/other/webhook?secret=s3cret", webhook_body(events), FORM

    assert_equal 403, last_response.status

    post "/other/webhook?secret=other", webhook_body(events), FORM

    assert_equal 200, last_response.status
    assert_equal [[:other, "ana@example.org"], [:other, "john@example.org"]], @received

    post "/other/webhook?secret=other", webhook_body([{ "type" => "bounce", "data" => {} }]),
         FORM

    assert_equal 500, last_response.status
  end

  test "the route takes POST only" do
    get "/newsman/webhook?secret=s3cret"

    assert_equal 404, last_response.status
  end

  test "a route needs a block and a secret that is not empty" do
    assert_raises(Newsman::InvalidArgumentError) { app.newsman_webhook("/hook") }
    assert_raises(Newsman::InvalidArgumentError) { app.newsman_webhook("/hook", secret: "") { |_event| nil } }
  end
end
