# frozen_string_literal: true

require "test_helper"

class ViewHelperTest < ActionView::TestCase
  include FactoryBot::Syntax::Methods
  include Newsman::Rails::ViewHelper
  include Newsman::Solidus::ViewHelper

  setup { @order = create(:completed_order_with_totals, user: create(:user, email: "john@example.org")) }

  test "the purchase script reports the buyer and the order, without a page view" do
    html = newsman_solidus_purchase_script(@order)

    assert_predicate html, :html_safe?
    assert_includes html, '_nzm.identify({"email":"john@example.org"'
    assert_includes html, "_nzm.run(\"ec:setAction\", \"purchase\", {\"id\":\"#{@order.number}\""
    refute_includes html, '"send", "pageview"'
  end

  test "pageview: true sends the page view too" do
    assert_includes newsman_solidus_purchase_script(@order, pageview: true), '_nzm.run("send", "pageview");'
  end

  test "nothing is printed without a remarketing id" do
    config = Rails.application.config.newsman
    saved = config.remarketing_id
    config.remarketing_id = nil

    assert_equal "", newsman_solidus_purchase_script(@order)
  ensure
    config.remarketing_id = saved
  end

  test "the partial prints the purchase right after the checkout only" do
    assert_equal "", render(partial: "newsman/solidus/purchase", locals: { order: @order }).strip
    flash["order_completed"] = true

    assert_includes render(partial: "newsman/solidus/purchase", locals: { order: @order }), "ec:setAction"
  end

  test "the partial with always: true prints it on every view" do
    assert_includes render(partial: "newsman/solidus/purchase", locals: { order: @order, always: true }), "purchase"
  end
end
