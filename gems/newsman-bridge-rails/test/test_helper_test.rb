# frozen_string_literal: true

require "test_helper"

class TestHelperTest < ActiveSupport::TestCase
  test "newsman_mock_api puts the fake API in place of NewsMAN" do
    newsman_mock_api.reply([{ "list_id" => "1" }])

    assert_equal [{ "list_id" => "1" }], Newsman::Rails.client.list.all
    assert_equal "list.all", newsman_mock_api.last_request.operation
  end

  test "the client of the mock keeps the settings of the configuration" do
    with_newsman_config(timeout: 9) do
      newsman_mock_api.reply([])

      assert_equal 9, Newsman::Rails.client.timeout
      assert_equal "12345", Newsman::Rails.client.user_id
    end
  end

  test "the mock works without a token in the configuration" do
    with_newsman_config(token: nil) do
      newsman_mock_api.reply([])

      assert_empty Newsman::Rails.client.list.all
    end
  end

  test "newsman_mock_api comes back after the client was reset" do
    api = newsman_mock_api
    Newsman::Rails.reset!
    api.reply([])

    assert_same api, newsman_mock_api
    assert_empty Newsman::Rails.client.list.all
  end

  test "with_newsman_mock_api puts the client of the configuration back" do
    before = Newsman::Rails.client
    with_newsman_mock_api do |api|
      api.reply([])

      refute_same before, Newsman::Rails.client
      Newsman::Rails.client.list.all
    end

    refute_nil Newsman::Rails.client
  end

  test "a request nobody prepared fails the test" do
    newsman_mock_api
    assert_raises(Newsman::Testing::UnexpectedRequestError) { Newsman::Rails.client.list.all }
  end
end
