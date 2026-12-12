# frozen_string_literal: true

module Newsman
  module Rails
    # Puts the SDK's fake API (Newsman::Testing::MockAPI) in place of NewsMAN in the tests of an
    # application. Nothing leaves the machine.
    #
    #   # test/test_helper.rb
    #   require "newsman/rails/test_helper"
    #
    #   class ActiveSupport::TestCase
    #     include Newsman::Rails::TestHelper
    #   end
    #
    #   # a test
    #   newsman_mock_api.reply(4321)
    #   post signups_path, params: { email: "ana@example.org" }
    #   assert_equal "subscriber.saveSubscribe", newsman_mock_api.last_request.operation
    #
    # The client of the application is the one of the mock until the test ends (Minitest), or
    # until the block of #with_newsman_mock_api ends (any test framework).
    module TestHelper
      # The fake API of this test; the first call puts it in place, and so does a call after
      # something put another client in place (Newsman::Rails.reset!).
      #
      # @return [Newsman::Testing::MockAPI]
      def newsman_mock_api
        @newsman_mock_api ||= Newsman::Testing::MockAPI.new
        unless @newsman_mock_client && Newsman::Rails.current_client.equal?(@newsman_mock_client)
          Newsman::Rails::TestHelper.install(@newsman_mock_api)
          @newsman_mock_client = Newsman::Rails.current_client
        end
        @newsman_mock_api
      end

      # Runs the block with a fake API in place, then puts the client of the configuration back.
      #
      #   with_newsman_mock_api do |api|
      #     api.reply([])
      #     ...
      #   end
      #
      # @param api [Newsman::Testing::MockAPI]
      # @yieldparam api [Newsman::Testing::MockAPI]
      # @return [Object] what the block returns
      def with_newsman_mock_api(api = Newsman::Testing::MockAPI.new)
        Newsman::Rails::TestHelper.install(api)
        yield api
      ensure
        Newsman::Rails.reset!
      end

      # Minitest calls it after each test.
      def after_teardown
        if @newsman_mock_api
          @newsman_mock_api = nil
          @newsman_mock_client = nil
          Newsman::Rails.reset!
        end
        super
      end

      # Makes the client of the application talk to the API given: the settings of the
      # configuration stay, the token is the configured one or a test one, no retry waits.
      #
      # @param api [Newsman::Testing::MockAPI]
      # @return [Newsman::Testing::MockAPI] the api
      def self.install(api)
        overrides = { transport: api, sleep: ->(_seconds) {}, logger: nil }
        client = begin
          Newsman::Rails.build_client(**overrides)
        rescue ConfigurationError, Newsman::InvalidArgumentError
          Newsman::Client.new(Newsman::Testing::MockAPI::DEFAULT_TOKEN,
                              **Newsman::Rails.client_settings, **overrides)
        end
        Newsman::Rails.client = client
        api
      end
    end
  end
end
