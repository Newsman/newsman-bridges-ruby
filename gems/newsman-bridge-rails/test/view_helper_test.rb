# frozen_string_literal: true

require "test_helper"

class ViewHelperTest < ActionDispatch::IntegrationTest
  test "the layout helper prints the script with the CSP nonce of the request" do
    get "/plain"

    assert_response :ok
    assert_match(/\A<script nonce="nonce-for-tests">\n/, response.body)
    assert_includes response.body, '"1-12345-3-abcdef"'
    assert_includes response.body, '_nzm.run("send", "pageview");'
  end

  test "a block adds the events of the page" do
    get "/product"

    assert_includes response.body, "Elkton Jacket"
    assert_includes response.body, "nonce=\"nonce-for-tests\""
  end

  test "a script prepared by the controller is printed" do
    get "/prepared"

    assert_includes response.body, "john@example.org"
  end

  test "without a remarketing id nothing is printed" do
    with_newsman_config(remarketing_id: nil) do
      get "/plain"
    end

    assert_equal "", response.body.strip
  end
end

class ViewHelperUnitTest < ActionView::TestCase
  tests Newsman::Rails::ViewHelper

  test "the helper works without a Content Security Policy" do
    html = newsman_tracking_script

    assert_match(/\A<script>\n/, html)
    assert_predicate html, :html_safe?
  end

  test "something that is not a tracking script is refused" do
    assert_raises(Newsman::InvalidArgumentError) { newsman_tracking_script("<script>") }
  end

  test "the values of the page are encoded" do
    html = newsman_tracking_script { |script| script.track("note", { "text" => "</script><b>" }) }

    refute_includes html, "</script><b>"
  end
end
