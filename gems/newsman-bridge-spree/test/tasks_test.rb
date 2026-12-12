# frozen_string_literal: true

require "test_helper"

class TasksTest < ActiveSupport::TestCase
  test "the past orders are sent in calls of the size asked" do
    first = create(:completed_order_with_totals, store: store)
    second = create(:completed_order_with_totals, store: store)
    newsman_mock_api.reply({ first.number => { "saved" => true, "errors" => [] } })
                    .reply({ second.number => { "saved" => false, "errors" => ["Invalid email"] } })
    out = StringIO.new
    result = Newsman::Spree::Tasks.orders(orders_per_call: 1, out: out)

    first_call, second_call = newsman_mock_api.requests

    assert_equal 2, newsman_mock_api.requests.length
    assert_equal([first.number], first_call.params["orders"].map { |order| order["order_no"] })
    assert_equal([second.number], second_call.params["orders"].map { |order| order["order_no"] })
    assert_equal({ "sent" => 2, "saved" => 1, "skipped" => [], "failed" => { second.number => ["Invalid email"] } },
                 result)
    assert_includes out.string, "Order #{second.number} not saved: Invalid email"
  end

  test "SINCE leaves out the older orders, and an order that cannot be sent is skipped" do
    old = create(:completed_order_with_totals, store: store)
    old.update_column(:completed_at, Time.zone.parse("2024-01-01 10:00"))
    empty = create(:order, store: store, completed_at: Time.current)
    recent = create(:completed_order_with_totals, store: store)
    newsman_mock_api.reply({ recent.number => { "saved" => true, "errors" => [] } })
    out = StringIO.new
    result = Newsman::Spree::Tasks.orders(since: "2025-01-01", list_id: 77, out: out)

    assert_equal 77, newsman_mock_api.last_request.params["list_id"]
    assert_equal([recent.number], newsman_mock_api.last_request.params["orders"].map { |order| order["order_no"] })
    assert_equal 1, result["sent"]
    assert_equal [empty.number], result["skipped"]
    assert_includes out.string, "Order #{empty.number} skipped"
  end

  test "an orders call with no order sends nothing" do
    newsman_mock_api
    result = Newsman::Spree::Tasks.orders(out: StringIO.new)

    assert_empty newsman_mock_api.requests
    assert_equal 0, result["sent"]
  end

  test "a SINCE that is not a date is refused" do
    assert_raises(Newsman::InvalidArgumentError) { Newsman::Spree::Tasks.orders(since: "soon", out: StringIO.new) }
  end
end
