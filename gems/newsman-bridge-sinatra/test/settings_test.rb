# frozen_string_literal: true

require "test_helper"

class SettingsTest < SinatraTestCase
  test "the client is made from the token once per process, with the client options" do
    make_app do
      set :newsman_token, TOKEN
      set :newsman_client_options, { timeout: 5 }
      get("/client") { "#{newsman.user_id} #{newsman.object_id} #{newsman.timeout}" }
    end
    get "/client"
    first = last_response.body
    get "/client"

    assert_equal first, last_response.body
    user_id, client_id, timeout = first.split

    assert_equal "12345", user_id
    assert_equal app.newsman_client.object_id.to_s, client_id
    assert_equal "5", timeout
    assert_match %r{newsman-bridge-sinatra/}, app.newsman_client.user_agent
  end

  test "the settings come from the environment when the application does not set them" do
    make_app
    with_env("NEWSMAN_API_TOKEN" => TOKEN, "NEWSMAN_LIST_ID" => "777", "NEWSMAN_REMARKETING_ID" => REMARKETING_ID,
             "NEWSMAN_WEBHOOK_SECRET" => "s3cret") do
      assert_equal "12345", app.newsman_client.user_id
      assert_equal "777", app.newsman_list_id
      assert_equal REMARKETING_ID, app.newsman_remarketing_id
      assert_equal "s3cret", app.newsman_webhook_secret
    end
  end

  test "a setting made before register is kept" do
    @app = Class.new(Sinatra::Base) do
      set :newsman_list_id, 12_345
      register Newsman::Sinatra
    end

    assert_equal 12_345, app.newsman_list_id
  end

  test "without a token the error says what to set" do
    make_app
    error = assert_raises(Newsman::Sinatra::ConfigurationError) { app.newsman_client }
    assert_match(/newsman_token/, error.message)
  end

  test "a client can be put in place for tests, and forgotten" do
    make_app { set :newsman_token, TOKEN }
    mock = Newsman::Testing::MockAPI.new.client
    app.newsman_client = mock

    assert_same mock, app.newsman_client

    app.newsman_client = nil

    refute_same mock, app.newsman_client
    assert_raises(Newsman::InvalidArgumentError) { app.newsman_client = "client" }
  end

  test "the mailer sends through the list and the account of the settings" do
    result = { "email" => "john@example.org", "status" => "queued", "send_id" => "s" }
    api = Newsman::Testing::MockAPI.new.reply([result])
    make_app do
      set :newsman_list_id, 12_345
      set :newsman_account_id, "smtp-2"
      post "/mail" do
        newsman_mailer.send_email(from: "shop@example.org", to: "john@example.org", subject: "Hello",
                                  html: "<p>Hi</p>").first["status"]
      end
    end
    app.newsman_client = api.client
    post "/mail"

    assert_equal "queued", last_response.body
    assert_equal 12_345, api.last_request.params["list_id"]
    assert_equal "smtp-2", api.last_request.params["account_id"]
  end

  test "the mailer without a list says what to set" do
    make_app { get("/mail") { newsman_mailer.inspect } }
    app.newsman_client = Newsman::Testing::MockAPI.new.client
    get "/mail"

    assert_equal 500, last_response.status
    assert_kind_of Newsman::Sinatra::ConfigurationError, last_request.env["sinatra.error"]
  end

  test "the helper works in a classic style application too" do
    classic = Class.new(Sinatra::Application) { register Newsman::Sinatra }

    assert_includes classic.instance_methods, :newsman
    assert_respond_to classic, :newsman_webhook
  end
end
