# frozen_string_literal: true

require "test_helper"

class MapperTest < ActiveSupport::TestCase
  test "a completed order is mapped to the order NewsMAN takes" do
    order = create(:completed_order_with_totals, user: create(:user, email: "john@example.org"))
    order.update_column(:completed_at, Time.zone.parse("2026-12-08 21:30:05"))
    sent = Newsman::Solidus.to_order(order)
    line = order.line_items.first

    assert_equal order.number, sent["order_no"]
    assert_equal "john@example.org", sent["email"]
    assert_equal "John", sent["firstname"]
    assert_equal "Von Doe", sent["lastname"]
    assert_equal "555-555-0199", sent["phone"]
    assert_equal "complete", sent["status"]
    assert_equal "2026-12-08 21:30:05", sent["created_at"]
    assert_equal "100", sent["shipping"]
    assert_equal "110", sent["total"]
    assert_equal "USD", sent["currency"]
    assert_equal [{ "id" => line.variant.product_id.to_s, "quantity" => 1, "price" => "10", "variation_code" => "" }],
                 sent["products"]
    refute sent.key?("discount")
  end

  test "the time is the one of the time zone of the application" do
    order = create(:completed_order_with_totals)
    order.update_column(:completed_at, Time.utc(2026, 12, 8, 21, 30, 5))

    Time.use_zone("Europe/Bucharest") do
      assert_equal "2026-12-08 23:30:05", Newsman::Solidus.to_order(order)["created_at"]
    end
  end

  test "a variant goes as the product with the SKU of the variant as variation code" do
    order = create(:order_with_line_items, line_items_attributes: [{ variant: create(:variant, sku: "TS-RED-M") }])
    order.update_columns(state: "complete", completed_at: Time.current)
    product = order.line_items.first.variant.product

    assert_equal [{ "id" => product.id.to_s, "quantity" => 1, "price" => "10", "variation_code" => "TS-RED-M" }],
                 Newsman::Solidus.to_order(order)["products"]
  end

  test "use_sku sends the SKU as the product id, with no variation code" do
    order = create(:order_with_line_items, line_items_attributes: [{ variant: create(:variant, sku: "TS-RED-M") }])

    assert_equal [{ "id" => "TS-RED-M", "quantity" => 1, "price" => "10", "variation_code" => "" }],
                 Newsman::Solidus.to_order(order, use_sku: true)["products"]
    with_solidus_config(use_sku: true) do
      assert_equal "TS-RED-M", Newsman::Solidus.to_order(order)["products"].first["id"]
    end
  end

  test "an added sales tax is in the price of a piece" do
    order = create(:completed_order_with_totals, line_items_price: BigDecimal("20.00"))
    line = order.line_items.first
    line.update_columns(quantity: 2, additional_tax_total: BigDecimal("4.00"))
    order.line_items.reload

    assert_equal "22", Newsman::Solidus.to_order(order)["products"].first["price"]
  end

  test "the shipping cost carries its added tax" do
    order = create(:completed_order_with_totals)
    order.shipments.first.update_column(:additional_tax_total, BigDecimal("7.5"))
    order.shipments.reload

    assert_equal "107.5", Newsman::Solidus.to_order(order)["shipping"]
  end

  test "a promotion with a code is the discount" do
    promotion = create(:promotion, :with_order_adjustment, code: "SAVE10")
    order = create(:completed_order_with_promotion, promotion: promotion)
    order.recalculate
    sent = Newsman::Solidus.to_order(order)

    assert_equal "10", sent["discount"]
    assert_equal "save10", sent["discount_code"]
    assert_equal "100", sent["total"]
  end

  test "manual adjustments: a charge is a fee, a reduction is a discount" do
    order = create(:completed_order_with_totals)
    order.adjustments.create!(order: order, adjustable: order, amount: 4, label: "Gift wrap")
    order.adjustments.create!(order: order, adjustable: order, amount: -3, label: "Goodwill")
    order.all_adjustments.reload
    sent = Newsman::Solidus.to_order(order)

    assert_equal "4", sent["fees"]
    assert_equal "3", sent["discount"]
    assert_nil sent["discount_code"]
  end

  test "a guest order takes the name of the shipping address when the billing one has none" do
    order = create(:completed_order_with_totals, user: nil, email: "guest@example.org")
    # Solidus addresses cannot be changed once saved.
    Spree::Address.where(id: order.bill_address_id).update_all(name: "")
    Spree::Address.where(id: order.ship_address_id).update_all(name: "Ana Pop")
    order.reload

    assert_equal({ email: "guest@example.org", firstname: "Ana", lastname: "Pop" },
                 Newsman::Solidus.to_subscriber(order))
  end

  test "a user is a subscriber with the name of its billing address" do
    user = create(:user_with_addresses, email: "ana@example.org")
    Spree::Address.where(id: user.bill_address.id).update_all(name: "Ana Maria Pop")

    assert_equal({ email: "ana@example.org", firstname: "Ana", lastname: "Maria Pop" },
                 Newsman::Solidus.to_subscriber(user.reload))
  end

  test "something that is not an order is refused" do
    error = assert_raises(Newsman::InvalidArgumentError) { Newsman::Solidus.to_order(create(:user)) }
    assert_match(/not a Solidus order/, error.message)
  end

  test "an order without lines is refused by the SDK" do
    order = create(:order, email: "john@example.org")

    assert_raises(Newsman::InvalidArgumentError) { Newsman::Solidus.to_order(order) }
  end

  test "the status is Solidus's own word" do
    order = create(:completed_order_with_totals)

    assert_equal "complete", Newsman::Solidus.status_of(order)
    order.shipment_state = "shipped"

    assert_equal "shipped", Newsman::Solidus.status_of(order)
    order.shipment_state = "partial"

    assert_equal "complete", Newsman::Solidus.status_of(order)
    %w[canceled returned awaiting_return].each do |state|
      order.state = state

      assert_equal state, Newsman::Solidus.status_of(order)
    end
  end

  test "an order with a refund is refunded" do
    order = create(:order_ready_to_ship)
    payment = order.payments.first
    create(:refund, payment: payment, amount: 5)
    order.payments.reload

    assert_equal "refunded", Newsman::Solidus.status_of(order)
  end

  test "config.newsman_solidus.status gives the status of the store" do
    order = create(:completed_order_with_totals)

    with_solidus_config(status: ->(o) { o.payment_state == "paid" ? "paid" : "pending" }) do
      assert_equal "pending", Newsman::Solidus.to_order(order)["status"]
    end
  end

  test "the purchase event lists the products with their names" do
    order = create(:completed_order_with_totals, user: create(:user, email: "john@example.org"))
    script = Newsman::Solidus::Mapper.purchase(Newsman::TrackingScript.new("1-12345-3-abcdef"), order)
    js = script.render_js

    product = order.line_items.first.variant.product

    assert_includes js, '_nzm.identify({"email":"john@example.org","first_name":"John","last_name":"Von Doe"});'
    assert_includes js, %({"id":"#{product.id}","name":"#{product.name}","price":10,"quantity":1})
    assert_includes js, %("purchase", {"id":"#{order.number}","revenue":110,"tax":0,"shipping":100})
    assert_includes js, '_nzm.run("set", "currencyCode", "USD");'
  end
end
