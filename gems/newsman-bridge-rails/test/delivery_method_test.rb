# frozen_string_literal: true

require "test_helper"

class DeliveryMethodTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  QUEUED = [{ "email" => "john@example.org", "status" => "queued", "send_id" => "d28a6e4a" }].freeze

  test "the message goes to NewsMAN as the MIME text Rails built" do
    newsman_mock_api.reply(QUEUED)
    message = OrderMailer.confirmation.deliver_now

    request = newsman_mock_api.last_request

    assert_equal "transactional.messageSendRaw", request.operation
    assert_equal 12_345, request.params["list_id"]
    refute request.params.key?("account_id")
    assert_equal %w[john@example.org ana@example.org audit@example.org], request.params["recipients"]
    mime = request.params["mime_message"]

    assert_match(/^Subject: Your order\r$/, mime)
    assert_match(/^Cc: ana@example.org\r$/, mime)
    assert_match(/^Reply-To: help@example.org\r$/, mime)
    assert_match(/filename=invoice.txt/, mime)
    assert_match(%r{text/html}, mime)
    refute_match(/^Bcc:/i, mime)
    assert_equal QUEUED, message.newsman_results
  end

  test "the newsman_settings of a mailer pick another list and SMTP account" do
    newsman_mock_api.reply(QUEUED)
    InvoiceMailer.invoice.deliver_now

    params = newsman_mock_api.last_request.params

    assert_equal 2000, params["list_id"]
    assert_equal "smtp-2", params["account_id"]
  end

  test "the delivery_method_options of one message pick another list" do
    newsman_mock_api.reply(QUEUED)
    OrderMailer.other_list.deliver_now

    assert_equal 3000, newsman_mock_api.last_request.params["list_id"]
  end

  test "deliver_later sends through NewsMAN when the job runs" do
    newsman_mock_api.reply(QUEUED)
    perform_enqueued_jobs { OrderMailer.confirmation.deliver_later }

    assert_equal "transactional.messageSendRaw", newsman_mock_api.last_request.operation
  end

  test "a refused send raises the API error" do
    newsman_mock_api.reply_error(101, "Not allowed for list_id = 12345")
    assert_raises(Newsman::APIError) { OrderMailer.confirmation.deliver_now }
  end

  test "without a list the delivery is a configuration error" do
    with_newsman_config(list_id: nil) do
      newsman_mock_api
      assert_raises(Newsman::Rails::ConfigurationError) { OrderMailer.confirmation.deliver_now }
    end
  end

  test "the delivery method is registered for every mailer" do
    assert_equal Newsman::Rails::DeliveryMethod, ActionMailer::Base.delivery_methods[:newsman]
    assert_equal :newsman, OrderMailer.delivery_method
  end
end
