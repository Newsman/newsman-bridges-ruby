# frozen_string_literal: true

require "test_helper"

class ViewHelperTest < ActionView::TestCase
  include FactoryBot::Syntax::Methods
  include NewsmanSpreeTestSupport
  include Newsman::Rails::ViewHelper
  include Newsman::Spree::ViewHelper

  setup do
    store
    customer = create(:customer, email: "john@example.org", first_name: "John", last_name: "Doe")
    @order = create(:completed_order_with_totals, store: store, customer: customer, email: "john@example.org")
  end

  test "the purchase script reports the buyer and the order, without a page view" do
    html = newsman_spree_purchase_script(@order)

    assert_predicate html, :html_safe?
    assert_includes html, '_nzm.identify({"email":"john@example.org","first_name":"John","last_name":"Doe"});'
    assert_includes html, "\"purchase\", {\"id\":\"#{@order.number}\""
    refute_includes html, '"send", "pageview"'
  end

  test "pageview: true sends the page view too" do
    assert_includes newsman_spree_purchase_script(@order, pageview: true), '_nzm.run("send", "pageview");'
  end

  test "the partial prints the purchase right after the checkout only" do
    assert_equal "", render(partial: "newsman/spree/purchase", locals: { order: @order }).strip
    flash[:order_completed] = true

    assert_includes render(partial: "newsman/spree/purchase", locals: { order: @order }), "ec:setAction"
    assert_includes render(partial: "newsman/spree/purchase", locals: { order: @order, always: true }), "purchase"
  end
end
