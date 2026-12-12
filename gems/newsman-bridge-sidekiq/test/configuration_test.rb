# frozen_string_literal: true

require "test_helper"

class ConfigurationTest < Minitest::Test
  TOKEN = "12345-0123456789abcdef0123456789abcdef"

  def teardown
    Newsman::Sidekiq.reset!
    ENV.delete("NEWSMAN_API_TOKEN")
    ENV.delete("NEWSMAN_LIST_ID")
  end

  test "the client is made from the token once per process" do
    Newsman::Sidekiq.configure do |config|
      config.token = TOKEN
      config.client_options = { timeout: 5 }
    end
    client = Newsman::Sidekiq.client

    assert_same client, Newsman::Sidekiq.client
    assert_equal "12345", client.user_id
    assert_equal 5, client.timeout
    assert_match %r{newsman-bridge-sidekiq/}, client.user_agent
  end

  test "the token and the list come from the environment when they are not set" do
    ENV["NEWSMAN_API_TOKEN"] = TOKEN
    ENV["NEWSMAN_LIST_ID"] = "777"

    assert_equal "12345", Newsman::Sidekiq.client.user_id
    assert_equal "777", Newsman::Sidekiq.list_id
    assert_equal 2000, Newsman::Sidekiq.list_id(2000)
  end

  test "configure makes the client again from the new settings" do
    Newsman::Sidekiq.configure { |config| config.token = TOKEN }
    first = Newsman::Sidekiq.client
    Newsman::Sidekiq.configure { |config| config.token = "999-abc" }

    refute_same first, Newsman::Sidekiq.client
    assert_equal "999", Newsman::Sidekiq.client.user_id
  end

  test "a client or a Proc that returns one can be given" do
    client = Newsman::Testing::MockAPI.new.client
    Newsman::Sidekiq.configure { |config| config.client = -> { client } }

    assert_same client, Newsman::Sidekiq.client

    Newsman::Sidekiq.configure { |config| config.client = -> { "not a client" } }
    assert_raises(Newsman::Sidekiq::ConfigurationError) { Newsman::Sidekiq.client }
    assert_raises(Newsman::InvalidArgumentError) { Newsman::Sidekiq.config.client = "text" }
  end

  test "without a token or a list the error says what to set" do
    error = assert_raises(Newsman::Sidekiq::ConfigurationError) { Newsman::Sidekiq.client }
    assert_match(/NEWSMAN_API_TOKEN/, error.message)
    error = assert_raises(Newsman::Sidekiq::ConfigurationError) { Newsman::Sidekiq.list_id }
    assert_match(/list_id/, error.message)
  end

  test "the configuration does not show the token" do
    Newsman::Sidekiq.configure { |config| config.token = TOKEN }

    refute_includes Newsman::Sidekiq.config.inspect, "0123456789abcdef"
  end
end
