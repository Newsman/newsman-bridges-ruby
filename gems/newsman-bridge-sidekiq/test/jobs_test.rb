# frozen_string_literal: true

require "test_helper"

class JobsTest < JobTestCase
  test "the subscribe job subscribes at once" do
    @api.reply("4321")
    result = Newsman::Sidekiq::SubscribeJob.new.perform(
      "ana@example.org", { "ip" => "203.0.113.7", "firstname" => "Ana", "props" => { "city" => "Cluj" } }
    )
    request = @api.last_request

    assert_equal "4321", result
    assert_equal "subscriber.saveSubscribe", request.operation
    assert_equal 12_345, request.params["list_id"]
    assert_equal "ana@example.org", request.params["email"]
    assert_equal "Ana", request.params["firstname"]
    assert_equal "203.0.113.7", request.params["ip"]
    assert_equal({ "city" => "Cluj" }, request.params["props"])
  end

  test "the subscribe job with confirm asks for a confirmation first" do
    @api.reply(true)
    Newsman::Sidekiq::SubscribeJob.new.perform("ana@example.org", { "ip" => "203.0.113.7", "list_id" => 2000,
                                                                    "confirm" => true,
                                                                    "options" => { "form_id" => 7 } })
    request = @api.last_request

    assert_equal "subscriber.initSubscribe", request.operation
    assert_equal 2000, request.params["list_id"]
    assert_equal({ "form_id" => 7 }, request.params["options"])
  end

  test "the subscribe job takes config.default_ip when no ip is given" do
    @api.reply("4321")
    Newsman::Sidekiq.config.default_ip = "198.51.100.4"
    Newsman::Sidekiq::SubscribeJob.new.perform("ana@example.org")

    assert_equal "198.51.100.4", @api.last_request.params["ip"]
  end

  test "a job without an ip or with an unknown option is refused before anything is sent" do
    error = assert_raises(Newsman::InvalidArgumentError) do
      Newsman::Sidekiq::SubscribeJob.new.perform("ana@example.org")
    end
    assert_match(/default_ip/, error.message)
    error = assert_raises(Newsman::InvalidArgumentError) do
      Newsman::Sidekiq::SubscribeJob.new.perform("ana@example.org", { "ip" => "203.0.113.7", "frist_name" => "A" })
    end
    assert_match(/frist_name/, error.message)
    assert_empty @api.requests
  end

  test "the unsubscribe job unsubscribes at once, or asks for a confirmation" do
    @api.reply("4321").reply(true)
    Newsman::Sidekiq::UnsubscribeJob.new.perform("ana@example.org", { "ip" => "203.0.113.7" })
    Newsman::Sidekiq::UnsubscribeJob.new.perform("ana@example.org", { "confirm" => true })
    first, second = @api.requests

    assert_equal "subscriber.saveUnsubscribe", first.operation
    assert_equal "203.0.113.7", first.params["ip"]
    assert_equal "subscriber.initUnsubscribe", second.operation
    assert_equal "ana@example.org", second.params["email"]
  end

  test "the import job imports the subscribers into the list" do
    @api.reply("imp-1")
    ids = Newsman::Sidekiq::ImportJob.new.perform([{ "email" => "ana@example.org", "firstname" => "Ana" }],
                                                  { "segments" => ["tag_vip"] })
    request = @api.last_request

    assert_equal ["imp-1"], ids
    assert_equal "import.jsonl", request.operation
    assert_equal 12_345, request.params["list_id"]
    assert_equal ["tag_vip"], request.params["segments"]
    assert_includes request.params["json_lines"], "ana@example.org"
  end

  test "the order sync job saves one order or several" do
    order = Newsman::Order.create(order_no: 1042, email: "john@example.org", total: "89.97", currency: "EUR",
                                  products: [{ id: 23, quantity: 3, price: "24.99" }])
    @api.reply("p-1")
    Newsman::Sidekiq::OrderSyncJob.perform_async(order)
    Newsman::Sidekiq::OrderSyncJob.drain
    request = @api.last_request

    assert_equal "remarketing.saveOrder", request.operation
    assert_equal 12_345, request.params["list_id"]
    assert_equal "1042", request.params["order_details"]["order_no"].to_s
    assert_equal(["23"], request.params["order_products"].map { |product| product["id"].to_s })

    @api.reply({ "1042" => { "saved" => "p-1", "errors" => [] }, "1043" => { "saved" => "p-2", "errors" => [] } })
    results = Newsman::Sidekiq::OrderSyncJob.new.perform([order, order.merge("order_no" => "1043")])
    request = @api.last_request

    assert_equal %w[1042 1043], results.keys
    assert_equal "remarketing.saveOrders", request.operation
    assert_equal(%w[1042 1043], request.params["orders"].map { |sent| sent["order_no"].to_s })
  end

  test "the order sync job warns when NewsMAN does not save the order" do
    @api.reply(false)
    logged = StringIO.new
    job = Newsman::Sidekiq::OrderSyncJob.new
    job.define_singleton_method(:logger) { Logger.new(logged) }

    refute job.perform({ "order_no" => "7", "email" => "a@example.org", "total" => "1", "currency" => "EUR",
                         "products" => [{ "id" => "23", "quantity" => 1, "price" => "1" }] })
    assert_includes logged.string, "NewsMAN did not save the order 7."
  end

  test "the send email job sends through the list and the account" do
    Newsman::Sidekiq.config.account_id = "smtp-2"
    @api.reply([{ "email" => "john@example.org", "status" => "queued", "send_id" => "s-1" }])
    results = Newsman::Sidekiq::SendEmailJob.new.perform(
      { "from" => { "email" => "shop@example.org", "name" => "My Shop" }, "to" => "john@example.org",
        "subject" => "Your order", "html" => "<p>Thank you.</p>" }
    )
    request = @api.last_request

    assert_equal "queued", results.first["status"]
    assert_equal "transactional.messageSend", request.operation
    assert_equal 12_345, request.params["list_id"]
    assert_equal "smtp-2", request.params["account_id"]
    assert_equal "Your order", request.params["message"]["subject"]
  end

  test "the send email job refuses an email that is not a Hash" do
    assert_raises(Newsman::InvalidArgumentError) { Newsman::Sidekiq::SendEmailJob.new.perform("hello") }
    assert_empty @api.requests
  end

  test "the jobs are enqueued with JSON arguments and run by Sidekiq" do
    @api.reply("4321").reply("4322")
    Newsman::Sidekiq::SubscribeJob.perform_async("ana@example.org", { "ip" => "203.0.113.7" })
    Newsman::Sidekiq::UnsubscribeJob.perform_async("john@example.org", { "ip" => "203.0.113.7" })

    assert_equal 1, Newsman::Sidekiq::SubscribeJob.jobs.size
    assert_equal "default", Newsman::Sidekiq::SubscribeJob.jobs.first["queue"]
    assert_equal 10, Newsman::Sidekiq::SubscribeJob.jobs.first["retry"]

    Sidekiq::Job.drain_all

    assert_equal(%w[subscriber.saveSubscribe subscriber.saveUnsubscribe], @api.requests.map(&:operation))
  end

  test "the token is never part of a job" do
    Newsman::Sidekiq::SubscribeJob.perform_async("ana@example.org", { "ip" => "203.0.113.7" })

    refute_includes Sidekiq.dump_json(Newsman::Sidekiq::SubscribeJob.jobs.first), "testkey"
  end
end
