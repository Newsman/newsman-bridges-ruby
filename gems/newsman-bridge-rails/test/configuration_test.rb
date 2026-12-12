# frozen_string_literal: true

require "test_helper"
require "minitest/mock"

class ConfigurationTest < ActiveSupport::TestCase
  test "config.newsman of the application is read" do
    assert_equal 12_345, Newsman::Rails.setting(:list_id)
    assert_equal "config.newsman.list_id", Newsman::Rails.setting_source(:list_id)
  end

  test "the credentials are read when config.newsman does not have the key" do
    credentials = { newsman: { token: "777-credkey", account_id: "smtp-9" } }
    with_newsman_config(token: nil) do
      Rails.application.stub(:credentials, credentials) do
        assert_equal "777-credkey", Newsman::Rails.setting(:token)
        assert_equal "credentials newsman.token", Newsman::Rails.setting_source(:token)
        assert_equal "smtp-9", Newsman::Rails.setting(:account_id)
        assert_equal "777", Newsman::Rails.client.user_id
      end
    end
  end

  test "the environment is read last" do
    with_newsman_config(token: nil, list_id: "") do
      with_env("NEWSMAN_API_TOKEN" => "888-envkey", "NEWSMAN_LIST_ID" => "4000") do
        assert_equal "ENV[\"NEWSMAN_API_TOKEN\"]", Newsman::Rails.setting_source(:token)
        assert_equal "888", Newsman::Rails.client.user_id
        assert_equal "4000", Newsman::Rails.list_id
      end
    end
  end

  test "config.newsman wins over the credentials and the environment" do
    Rails.application.stub(:credentials, { newsman: { token: "777-credkey" } }) do
      with_env("NEWSMAN_API_TOKEN" => "888-envkey") do
        assert_equal "12345", Newsman::Rails.client.user_id
      end
    end
  end

  test "keys that are not read from the environment are not" do
    with_env("NEWSMAN_ACCOUNT_ID" => "smtp-1") do
      assert_nil Newsman::Rails.setting(:account_id)
    end
  end

  test "an unknown setting name is refused" do
    assert_raises(Newsman::InvalidArgumentError) { Newsman::Rails.setting(:tokn) }
  end

  test "an unknown key of config.newsman is refused" do
    with_newsman_config(tokn: "x") do
      error = assert_raises(Newsman::Rails::ConfigurationError) { Newsman::Rails.check_config! }
      assert_match(/unknown keys: tokn/, error.message)
    end
  end

  test "a missing token is a configuration error that says where to set it" do
    with_newsman_config(token: nil) do
      error = assert_raises(Newsman::Rails::ConfigurationError) { Newsman::Rails.client }
      assert_match(/NEWSMAN_API_TOKEN/, error.message)
      refute_kind_of Newsman::Error, error
    end
  end

  test "user_id and api_key can be given apart" do
    with_newsman_config(token: nil, user_id: 42, api_key: "abc123") do
      assert_equal "42", Newsman::Rails.client.user_id
    end
  end

  test "the client is made once and shared by threads" do
    clients = Array.new(8) { Thread.new { Newsman::Rails.client } }.map(&:value)

    assert_equal 1, clients.uniq(&:object_id).length
    assert_same clients.first, Newsman::Rails.client
  end

  test "reset! makes the next client from the configuration as it is then" do
    first = Newsman::Rails.client
    Newsman::Rails.reset!

    refute_same first, Newsman::Rails.client
  end

  test "the client carries the settings of the configuration and the name of the bridge" do
    with_newsman_config(timeout: 7, max_retries: 0, endpoint: "https://api.example.org/v2/") do
      client = Newsman::Rails.client

      assert_equal 7, client.timeout
      assert_equal 0, client.max_retries
      assert_equal "https://api.example.org/v2/", client.endpoint
      assert_includes client.user_agent, "newsman-bridge-rails/#{Newsman::Rails::VERSION}"
    end
  end

  test "a transport in the configuration is used" do
    api = Newsman::Testing::MockAPI.new.reply([])
    with_newsman_config(transport: api) do
      assert_empty Newsman::Rails.client.list.all
      assert_equal "list.all", api.last_request.operation
    end
  end

  test "the token never shows in inspect" do
    with_newsman_config(token: "12345-verysecretkey") do
      refute_includes Newsman::Rails.client.inspect, "verysecretkey"
    end
  end

  test "only a Newsman::Client can be put in place of the client" do
    assert_raises(Newsman::InvalidArgumentError) { Newsman::Rails.client = Object.new }
  end

  test "the mailer uses the list and the account of the configuration" do
    with_newsman_config(account_id: "smtp-3") do
      mailer = Newsman::Rails.mailer

      assert_equal 12_345, mailer.list_id
      assert_equal "smtp-3", mailer.account_id
    end
    assert_equal 2000, Newsman::Rails.mailer(list_id: 2000).list_id
  end

  test "the mailer without a list is a configuration error" do
    with_newsman_config(list_id: nil) do
      assert_raises(Newsman::Rails::ConfigurationError) { Newsman::Rails.mailer }
    end
  end

  test "the tracking script without a remarketing id is a configuration error" do
    with_newsman_config(remarketing_id: nil) do
      assert_raises(Newsman::Rails::ConfigurationError) { Newsman::Rails.tracking_script }
    end
  end
end
