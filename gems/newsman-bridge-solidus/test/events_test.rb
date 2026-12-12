# frozen_string_literal: true

require "test_helper"
require "spree/testing_support/order_walkthrough"

class EventsTest < ActiveSupport::TestCase
  # An order through the checkout of Solidus to its end, which publishes order_finalized.
  def complete_order
    order = Spree::TestingSupport::OrderWalkthrough.up_to(:payment)
    order.update_column(:last_ip_address, "203.0.113.7")
    order.complete!
    order
  end

  test "a completed order is queued for NewsMAN and saved by the job" do
    order = complete_order

    jobs = jobs_of(Newsman::Rails::OrderSyncJob)

    assert_equal 1, jobs.length
    newsman_mock_api.reply("p-1")
    perform_enqueued_jobs
    request = newsman_mock_api.last_request
    sent = request.params["order_details"]

    assert_equal "remarketing.saveOrder", request.operation
    assert_equal 12_345, request.params["list_id"]
    assert_equal order.number, sent["order_no"]
    assert_equal "complete", sent["status"]
    assert_equal order.total.to_s("F").delete_suffix(".0"), sent["total"].to_s
    assert_equal order.line_items.first.variant.product_id.to_s, request.params["order_products"].first["id"]
  end

  test "no order is sent when sync_orders is off" do
    with_solidus_config(sync_orders: false) { complete_order }

    assert_empty jobs_of(Newsman::Rails::OrderSyncJob)
  end

  test "the buyer is subscribed when the order carries the opt-in" do
    with_solidus_config(opt_in: ->(_order) { true }) { complete_order }

    job = jobs_of(Newsman::Rails::SubscribeJob).first

    assert job
    newsman_mock_api.reply("4321")
    perform_enqueued_jobs(only: Newsman::Rails::SubscribeJob)
    request = newsman_mock_api.last_request

    assert_equal "subscriber.saveSubscribe", request.operation
    assert_equal "solidus@example.com", request.params["email"]
    assert_equal "203.0.113.7", request.params["ip"]
    assert_equal "John", request.params["firstname"]
  end

  test "opt_in names an attribute of the order, and confirm_opt_in asks for a confirmation" do
    Spree::Order.class_eval { attribute :newsman_test_newsletter, :boolean, default: false }
    with_solidus_config(opt_in: :newsman_test_newsletter, confirm_opt_in: true) do
      complete_order

      assert_empty jobs_of(Newsman::Rails::SubscribeJob)
      order = create(:order_with_line_items, last_ip_address: "203.0.113.8")
      order.newsman_test_newsletter = true
      Newsman::Solidus::Events.order_completed(order)
    end

    newsman_mock_api.reply(true)
    perform_enqueued_jobs(only: Newsman::Rails::SubscribeJob)

    assert_equal "subscriber.initSubscribe", newsman_mock_api.last_request.operation
  end

  test "no subscribe without the opt-in" do
    complete_order

    assert_empty jobs_of(Newsman::Rails::SubscribeJob)
  end

  test "a canceled order sends the status canceled" do
    order = create(:completed_order_with_totals)
    Spree::Bus.publish(:order_canceled, order: order.tap { |o| o.state = "canceled" })

    job = jobs_of(Newsman::Rails::PurchaseStatusJob).first

    assert_equal [order.number, "canceled"], job["arguments"].first(2)
    newsman_mock_api.reply(true)
    perform_enqueued_jobs(only: Newsman::Rails::PurchaseStatusJob)
    request = newsman_mock_api.last_request

    assert_equal "remarketing.setPurchaseStatus", request.operation
    assert_equal({ "list_id" => 12_345, "order_id" => order.number, "status" => "canceled" }, request.params)
  end

  test "canceling an order in Solidus sends its status" do
    order = create(:order_ready_to_ship)
    order.canceled_by(create(:admin_user))

    assert_equal([[order.number, "canceled"]], jobs_of(Newsman::Rails::PurchaseStatusJob).map do |job|
      job["arguments"].first(2)
    end)
  end

  test "a shipped carton sends the status shipped" do
    order = create(:order_ready_to_ship)
    order.shipping.ship_shipment(order.shipments.first)

    assert_equal([[order.number, "shipped"]], jobs_of(Newsman::Rails::PurchaseStatusJob).map do |job|
      job["arguments"].first(2)
    end)
  end

  test "a reimbursed order sends the status refunded" do
    reimbursement = create(:reimbursement)
    order = reimbursement.order
    order.update_columns(state: "complete", completed_at: Time.current)
    create(:refund, payment: order.payments.first, amount: 5)
    Spree::Bus.publish(:reimbursement_reimbursed, reimbursement: reimbursement)

    assert_equal([[order.number, "refunded"]], jobs_of(Newsman::Rails::PurchaseStatusJob).map do |job|
      job["arguments"].first(2)
    end)
  end

  test "no status for an order that is not completed, or when send_statuses is off" do
    Newsman::Solidus::Events.status_changed(create(:order_with_line_items))
    with_solidus_config(send_statuses: false) do
      Newsman::Solidus::Events.status_changed(create(:completed_order_with_totals))
    end

    assert_empty jobs_of(Newsman::Rails::PurchaseStatusJob)
  end

  test "an order that cannot be mapped does not stop the checkout" do
    order = create(:order, email: "john@example.org", completed_at: Time.current)
    Newsman::Solidus::Events.order_completed(order)

    assert_empty jobs_of(Newsman::Rails::OrderSyncJob)
  end

  test "the status job passes the email to clear the cart" do
    newsman_mock_api.reply(true)
    Newsman::Rails::PurchaseStatusJob.perform_now("R1", "shipped", list_id: 77, email: "ana@example.org")

    assert_equal({ "list_id" => 77, "order_id" => "R1", "status" => "shipped", "email" => "ana@example.org" },
                 newsman_mock_api.last_request.params)
  end
end
