# frozen_string_literal: true

require "test_helper"

class MapperTest < ActiveSupport::TestCase
  def order_for(**attributes)
    create(:completed_order_with_totals, store: store, **attributes)
  end

  test "a placed order is mapped to the order NewsMAN takes" do
    store
    customer = create(:customer, email: "john@example.org", first_name: "John", last_name: "Doe")
    order = order_for(customer: customer, email: "john@example.org")
    order.update_column(:completed_at, Time.zone.parse("2026-12-08 21:30:05"))
    line = order.line_items.first
    sent = Newsman::Spree.to_order(order)

    assert_equal order.number, sent["order_no"]
    assert_equal "john@example.org", sent["email"]
    assert_equal %w[John Doe], [sent["firstname"], sent["lastname"]]
    assert_equal "555-555-0199", sent["phone"]
    assert_equal "placed", sent["status"]
    assert_equal "2026-12-08 21:30:05", sent["created_at"]
    assert_equal "USD", sent["currency"]
    assert_equal order.total, BigDecimal(sent["total"])
    assert_equal [{ "id" => line.variant.product.prefixed_id, "quantity" => 1, "price" => "10",
                    "variation_code" => line.variant.sku }], sent["products"]
    refute sent.key?("discount")
  end

  test "the time is the one of the time zone of the application" do
    order = order_for
    order.update_column(:completed_at, Time.utc(2026, 12, 8, 21, 30, 5))

    Time.use_zone("Europe/Bucharest") do
      assert_equal "2026-12-08 23:30:05", Newsman::Spree.to_order(order)["created_at"]
    end
  end

  test "use_sku sends the SKU as the product id, with no variation code" do
    order = order_for
    sku = order.line_items.first.variant.sku

    assert_equal [{ "id" => sku, "quantity" => 1, "price" => "10", "variation_code" => "" }],
                 Newsman::Spree.to_order(order, use_sku: true)["products"]
  end

  test "an added sales tax is in the price of a piece, and the delivery carries its tax" do
    order = order_for(line_items_price: BigDecimal("20.00"))
    order.line_items.first.update_columns(quantity: 2, additional_tax_total: BigDecimal("4.00"),
                                          pre_tax_amount: BigDecimal("40.00"))
    order.update_columns(delivery_total: BigDecimal("15"))
    order.fulfillments.first&.update_columns(additional_tax_total: BigDecimal("1.5"))
    sent = Newsman::Spree.to_order(order.reload)

    assert_equal "22", sent["products"].first["price"]
    assert_equal(order.fulfillments.any? ? "16.5" : "15", sent["shipping"])
  end

  test "the discounts and the coupon code" do
    order = order_for
    order.update_columns(coupon_code: "SAVE10")
    Spree::Discount.create!(order: order, line_item: order.line_items.first, amount: -10, kind: "promotion",
                            label: "Promotion (SAVE10)", code: "SAVE10")
    sent = Newsman::Spree.to_order(order.reload)

    assert_equal "10", sent["discount"]
    assert_equal "save10", sent["discount_code"] # Spree keeps codes in lower case
  end

  test "the fees of the order" do
    order = order_for
    order.update_columns(fee_total: BigDecimal("2.5"))

    assert_equal "2.5", Newsman::Spree.to_order(order)["fees"]
  end

  test "a guest order takes the name of the billing address" do
    order = order_for(customer: nil, email: "guest@example.org")
    order.bill_address.update_columns(first_name: "Ana", last_name: "Pop")

    assert_equal({ email: "guest@example.org", firstname: "Ana", lastname: "Pop" },
                 Newsman::Spree.to_subscriber(order.reload))
  end

  test "a customer is a subscriber" do
    store
    customer = create(:customer, email: "ana@example.org", first_name: "Ana", last_name: "Pop")

    assert_equal({ email: "ana@example.org", firstname: "Ana", lastname: "Pop" }, Newsman::Spree.to_subscriber(customer))
  end

  test "something that is not an order is refused, and so is an order without lines" do
    store
    error = assert_raises(Newsman::InvalidArgumentError) { Newsman::Spree.to_order(create(:customer)) }
    assert_match(/not a Spree order/, error.message)
    assert_raises(Newsman::InvalidArgumentError) do
      Newsman::Spree.to_order(create(:order, store: store, completed_at: Time.current))
    end
  end

  test "the status is Spree's own word" do
    order = order_for

    assert_equal "placed", Newsman::Spree.status_of(order)
    order.payment_status = "paid"

    assert_equal "paid", Newsman::Spree.status_of(order)
    %w[fulfilled delivered].each do |status|
      order.fulfillment_status = status

      assert_equal status, Newsman::Spree.status_of(order)
    end
    %w[partially_refunded refunded voided].each do |status|
      order.payment_status = status

      assert_equal status, Newsman::Spree.status_of(order)
    end
    order.status = "canceled"

    assert_equal "canceled", Newsman::Spree.status_of(order)
  end

  test "config.newsman_spree.status gives the status of the store" do
    order = order_for

    with_spree_config(status: ->(_order) { "processing" }) do
      assert_equal "processing", Newsman::Spree.to_order(order)["status"]
    end
  end

  test "the purchase data, for a storefront that reports it itself" do
    store
    customer = create(:customer, email: "john@example.org", first_name: "John", last_name: "Doe")
    order = order_for(customer: customer, email: "john@example.org")
    data = Newsman::Spree::Mapper.purchase_data(order)
    product = order.line_items.first.variant.product

    assert_equal({ "id" => order.number, "revenue" => order.total, "tax" => BigDecimal(0),
                   "shipping" => Newsman::Spree::Mapper.shipping(order) }, data["order"])
    assert_equal product.prefixed_id, data["products"].first["id"]
    assert_equal product.name, data["products"].first["name"]
    assert_equal({ "email" => "john@example.org", "first_name" => "John", "last_name" => "Doe" }, data["customer"])
    assert_equal "USD", data["currency"]
  end
end
