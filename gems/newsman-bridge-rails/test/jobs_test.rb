# frozen_string_literal: true

require "test_helper"

class JobsTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  test "the subscribe job subscribes at once" do
    newsman_mock_api.reply("4321")
    result = Newsman::Rails::SubscribeJob.perform_now("ana@example.org", ip: "203.0.113.7", firstname: "Ana",
                                                                         props: { "city" => "Cluj" })

    request = newsman_mock_api.last_request

    assert_equal "4321", result
    assert_equal "subscriber.saveSubscribe", request.operation
    assert_equal 12_345, request.params["list_id"]
    assert_equal "ana@example.org", request.params["email"]
    assert_equal "Ana", request.params["firstname"]
    assert_equal "203.0.113.7", request.params["ip"]
    assert_equal({ "city" => "Cluj" }, request.params["props"])
  end

  test "the subscribe job with confirm asks for a confirmation first" do
    newsman_mock_api.reply(true)
    Newsman::Rails::SubscribeJob.perform_now("ana@example.org", ip: "203.0.113.7", list_id: 2000, confirm: true,
                                                                options: { "form_id" => 7 })

    request = newsman_mock_api.last_request

    assert_equal "subscriber.initSubscribe", request.operation
    assert_equal 2000, request.params["list_id"]
    assert_equal({ "form_id" => 7 }, request.params["options"])
  end

  test "the subscribe job takes config.newsman.default_ip when no ip is given" do
    newsman_mock_api.reply("4321")
    with_newsman_config(default_ip: "198.51.100.4") do
      newsman_mock_api
      Newsman::Rails::SubscribeJob.perform_now("ana@example.org")
    end

    assert_equal "198.51.100.4", newsman_mock_api.last_request.params["ip"]
  end

  test "the subscribe job without an ip is refused before anything is sent" do
    newsman_mock_api
    error = assert_raises(Newsman::InvalidArgumentError) do
      Newsman::Rails::SubscribeJob.perform_now("ana@example.org")
    end
    assert_match(/default_ip/, error.message)
    assert_empty newsman_mock_api.requests
  end

  test "the unsubscribe job unsubscribes at once, or asks for a confirmation" do
    newsman_mock_api.reply("4321").reply(true)
    Newsman::Rails::UnsubscribeJob.perform_now("ana@example.org", ip: "203.0.113.7")
    Newsman::Rails::UnsubscribeJob.perform_now("ana@example.org", confirm: true)

    first, second = newsman_mock_api.requests

    assert_equal "subscriber.saveUnsubscribe", first.operation
    assert_equal "203.0.113.7", first.params["ip"]
    assert_equal "subscriber.initUnsubscribe", second.operation
    assert_equal "ana@example.org", second.params["email"]
  end

  test "the jobs can be enqueued with keyword arguments and run later" do
    newsman_mock_api.reply("4321")
    assert_enqueued_with(job: Newsman::Rails::SubscribeJob, queue: "default") do
      Newsman::Rails::SubscribeJob.perform_later("ana@example.org", ip: "203.0.113.7")
    end
    perform_enqueued_jobs

    assert_equal "subscriber.saveSubscribe", newsman_mock_api.last_request.operation
  end

  test "the jobs run on config.newsman.queue_name" do
    with_newsman_config(queue_name: "newsman") do
      assert_enqueued_with(job: Newsman::Rails::OrderSyncJob, queue: "newsman") do
        Newsman::Rails::OrderSyncJob.perform_later({ "order_no" => "1" })
      end
    end
  end

  test "a job that hit the rate limit is tried again later" do
    newsman_mock_api.reply_error(15, "Too many requests", status: 429)
    Newsman::Rails::SubscribeJob.perform_now("ana@example.org", ip: "203.0.113.7")

    assert_enqueued_jobs 1, only: Newsman::Rails::SubscribeJob
  end

  test "the import job imports the subscribers into the list" do
    newsman_mock_api.reply("imp-1")
    ids = Newsman::Rails::ImportJob.perform_now([{ "email" => "ana@example.org", "firstname" => "Ana" }],
                                                segments: ["tag_vip"])

    request = newsman_mock_api.last_request

    assert_equal ["imp-1"], ids
    assert_equal "import.jsonl", request.operation
    assert_equal 12_345, request.params["list_id"]
    assert_equal ["tag_vip"], request.params["segments"]
    assert_includes request.params["json_lines"], "ana@example.org"
  end

  test "the order sync job saves one order at once" do
    order = Newsman::Order.create(order_no: 1042, email: "john@example.org", total: "89.97", currency: "EUR",
                                  products: [{ id: 23, quantity: 3, price: "24.99" }])
    newsman_mock_api.reply("p-1")
    saved = nil
    perform_enqueued_jobs { saved = Newsman::Rails::OrderSyncJob.perform_now(order) }
    request = newsman_mock_api.last_request

    assert_equal "p-1", saved
    assert_equal "remarketing.saveOrder", request.operation
    assert_equal 12_345, request.params["list_id"]
    assert_equal "1042", request.params["order_details"]["order_no"].to_s
    assert_nil request.params["order_details"]["products"]
    assert_equal(["23"], request.params["order_products"].map { |product| product["id"].to_s })
  end

  test "the order sync job runs from the queue" do
    newsman_mock_api.reply("p-1")
    order = { "order_no" => "7", "email" => "a@example.org", "total" => "1", "currency" => "EUR",
              "products" => [{ "id" => "23", "quantity" => 1, "price" => "1" }] }
    perform_enqueued_jobs { Newsman::Rails::OrderSyncJob.perform_later(order) }

    assert_equal "remarketing.saveOrder", newsman_mock_api.last_request.operation
  end

  test "the order sync job warns when NewsMAN does not save the order" do
    newsman_mock_api.reply(false)
    logged = StringIO.new
    logger = ::Rails.logger
    ::Rails.logger = Logger.new(logged)

    refute Newsman::Rails::OrderSyncJob.perform_now(
      { "order_no" => "7", "email" => "a@example.org", "total" => "1", "currency" => "EUR",
        "products" => [{ "id" => "23", "quantity" => 1, "price" => "1" }] }
    )
    assert_includes logged.string, "NewsMAN did not save the order 7."
  ensure
    ::Rails.logger = logger
  end

  test "the order sync job saves several orders in the background of NewsMAN" do
    orders = [1042, 1043].map do |number|
      Newsman::Order.create(order_no: number, email: "john@example.org", total: "1", currency: "EUR",
                            products: [{ id: 23, quantity: 1, price: "1" }])
    end
    newsman_mock_api.reply({ "1042" => { "saved" => "p-1", "errors" => [] },
                             "1043" => { "saved" => "p-2", "errors" => [] } })
    results = Newsman::Rails::OrderSyncJob.perform_now(orders)
    request = newsman_mock_api.last_request

    assert_equal %w[1042 1043], results.keys
    assert_equal "remarketing.saveOrders", request.operation
    assert_equal(%w[1042 1043], request.params["orders"].map { |sent| sent["order_no"].to_s })
  end

  test "the purchase status job sends the status, and the email to clear the cart" do
    newsman_mock_api.reply(true)
    perform_enqueued_jobs { Newsman::Rails::PurchaseStatusJob.perform_later("R1", "shipped") }

    assert_equal({ "list_id" => 12_345, "order_id" => "R1", "status" => "shipped" },
                 newsman_mock_api.last_request.params)
    newsman_mock_api.reply(true)
    Newsman::Rails::PurchaseStatusJob.perform_now("R1", "canceled", list_id: 77, email: "ana@example.org")

    assert_equal({ "list_id" => 77, "order_id" => "R1", "status" => "canceled", "email" => "ana@example.org" },
                 newsman_mock_api.last_request.params)
  end
end
