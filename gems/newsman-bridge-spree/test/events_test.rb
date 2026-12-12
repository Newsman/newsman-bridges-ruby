# frozen_string_literal: true

require "test_helper"

class EventsTest < ActiveSupport::TestCase
  # A draft order placed through Spree's completion workflow, which publishes order.placed.
  def place_order(**attributes)
    order = create(:order_with_line_items, store: store, last_ip_address: "203.0.113.7", **attributes)
    order.update_columns(status: "draft", completed_at: nil)
    result = Spree::Orders::Complete.new.call(order: order.reload, payment_pending: true)

    assert_predicate result, :success?, -> { result.error.to_s }
    order.reload
  end

  def statuses_sent
    jobs_of(Newsman::Rails::PurchaseStatusJob).map { |job| job["arguments"].first(2) }
  end

  test "a placed order is queued for NewsMAN and saved by the job" do
    order = place_order

    assert_equal 1, jobs_of(Newsman::Rails::OrderSyncJob).length
    newsman_mock_api.reply("p-1")
    perform_enqueued_jobs(only: Newsman::Rails::OrderSyncJob)
    request = newsman_mock_api.last_request
    product = request.params["order_products"].first

    assert_equal "remarketing.saveOrder", request.operation
    assert_equal 12_345, request.params["list_id"]
    assert_equal order.number, request.params["order_details"]["order_no"]
    assert_equal order.line_items.first.variant.product.prefixed_id, product["id"]
    assert_equal order.line_items.first.variant.sku, product["variation_code"]
  end

  test "no order is sent when sync_orders is off" do
    with_spree_config(sync_orders: false) { place_order }

    assert_empty jobs_of(Newsman::Rails::OrderSyncJob)
  end

  test "the accept marketing box of the checkout subscribes the buyer through Spree's newsletter list" do
    # Spree puts a customer who ticks it on its list at once (a guest after its confirmation
    # email); the address confirmed is subscribed, once, with the IP address of the consent.
    order = place_order(accept_marketing: true)

    assert_equal 1, jobs_of(Newsman::Rails::SubscribeJob).length
    newsman_mock_api.reply("4321")
    perform_enqueued_jobs(only: Newsman::Rails::SubscribeJob)
    request = newsman_mock_api.last_request

    assert_equal "subscriber.saveSubscribe", request.operation
    assert_equal order.email, request.params["email"]
    assert_equal "203.0.113.7", request.params["ip"]
  end

  test "opt_in subscribes at checkout too, with confirm_opt_in as a double opt-in" do
    with_spree_config(opt_in: :accept_marketing?, confirm_opt_in: true, newsletter: false) do
      place_order(accept_marketing: true)
      place_order
    end

    jobs = jobs_of(Newsman::Rails::SubscribeJob)

    assert_equal 1, jobs.length
    assert jobs.first["arguments"].last["confirm"]
    assert_equal "203.0.113.7", jobs.first["arguments"].last["ip"]
  end

  test "no subscribe without the box" do
    place_order

    assert_empty jobs_of(Newsman::Rails::SubscribeJob)
  end

  test "a canceled order sends the status canceled" do
    order = place_order
    result = Spree::Orders::Cancel.new.call(order: order)

    assert_predicate result, :success?, -> { result.error.to_s }
    assert_equal [[order.number, "canceled"]], statuses_sent
    newsman_mock_api.reply(true)
    perform_enqueued_jobs(only: Newsman::Rails::PurchaseStatusJob)

    assert_equal({ "list_id" => 12_345, "order_id" => order.number, "status" => "canceled" },
                 newsman_mock_api.last_request.params)
  end

  test "a payment voided by a cancellation sends nothing more" do
    order = place_order
    payment = create(:payment, order: order, amount: order.total)
    Spree::Orders::Cancel.new.call(order: order)
    payment.publish_event("payment.voided")

    assert_equal [[order.number, "canceled"]], statuses_sent
  end

  test "a fulfilled or delivered order sends its fulfillment status" do
    order = place_order
    order.update_columns(fulfillment_status: "fulfilled")
    order.publish_event("order.fulfilled")
    order.update_columns(fulfillment_status: "delivered")
    order.publish_event("order.delivered")

    assert_equal [[order.number, "fulfilled"], [order.number, "delivered"]], statuses_sent
  end

  test "a refunded payment sends the payment status of the order" do
    order = place_order
    payment = create(:payment, order: order, amount: order.total)
    payment.update_columns(status: "completed")
    create(:refund, payment: payment, amount: order.total)
    # Spree's own subscriber derives the payment status of the order first ("refunded").
    payment.publish_event("payment.refunded")

    assert_includes statuses_sent, [order.number, "refunded"]
  end

  test "no status for a draft order, or when send_statuses is off" do
    order = create(:order_with_line_items, store: store)
    order.update_columns(status: "draft", completed_at: nil)
    Newsman::Spree::Events.status_changed(order)
    with_spree_config(send_statuses: false) { Newsman::Spree::Events.status_changed(place_order) }

    assert_empty statuses_sent
  end

  test "a confirmed address of Spree's newsletter is subscribed; a removed one unsubscribed" do
    store
    customer = create(:customer, email: "ana@example.org", first_name: "Ana", last_name: "Pop")
    subscriber = Spree::NewsletterSubscriber.create!(email: "ana@example.org", customer: customer, store: store)
    Spree::Newsletter::Verify.new(subscriber: subscriber).call

    job = jobs_of(Newsman::Rails::SubscribeJob).first

    assert_equal "ana@example.org", job["arguments"].first
    assert_equal "Ana", job["arguments"].last["firstname"]
    subscriber.reload.destroy!

    assert_equal "ana@example.org", jobs_of(Newsman::Rails::UnsubscribeJob).first["arguments"].first
  end

  test "an address never confirmed is not unsubscribed, and newsletter off sends nothing" do
    Spree::NewsletterSubscriber.create!(email: "ion@example.org", store: store).destroy!
    with_spree_config(newsletter: false) do
      subscriber = Spree::NewsletterSubscriber.create!(email: "ana@example.org", store: store)
      Spree::Newsletter::Verify.new(subscriber: subscriber).call
    end

    assert_empty jobs_of(Newsman::Rails::SubscribeJob)
    assert_empty jobs_of(Newsman::Rails::UnsubscribeJob)
  end

  test "an order that cannot be mapped does not stop the store" do
    order = create(:order, store: store, completed_at: Time.current)
    Newsman::Spree::Events.order_placed(order)

    assert_empty jobs_of(Newsman::Rails::OrderSyncJob)
  end
end
