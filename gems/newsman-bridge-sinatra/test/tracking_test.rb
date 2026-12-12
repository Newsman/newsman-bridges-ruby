# frozen_string_literal: true

require "test_helper"

class TrackingTest < SinatraTestCase
  test "the script reports a page view for the remarketing id of the settings" do
    make_app do
      set :newsman_remarketing_id, REMARKETING_ID
      get("/") { newsman_tracking_script }
    end
    get "/"

    assert_match(/\A<script>\n/, last_response.body)
    assert_includes last_response.body, REMARKETING_ID
    assert_includes last_response.body, '_nzm.run("send", "pageview");'
  end

  test "without a remarketing id the helper gives nothing, or says what to set when a block adds events" do
    make_app do
      get("/") { "[#{newsman_tracking_script}]" }
      get("/product") { newsman_tracking_script { |script| script.view_product({ "id" => "S-003" }) } }
    end
    get "/"

    assert_equal "[]", last_response.body

    get "/product"

    assert_kind_of Newsman::Sinatra::ConfigurationError, last_request.env["sinatra.error"]
  end

  test "a block adds the events of the page, and values cannot break out of the script" do
    make_app do
      set :newsman_remarketing_id, REMARKETING_ID
      get("/product") do
        newsman_tracking_script { |script| script.view_product({ "id" => "S-003", "name" => "</script><b>" }) }
      end
    end
    get "/product"

    assert_includes last_response.body, "S-003"
    refute_includes last_response.body, "</script><b>"
  end

  test "a prepared script is rendered as it is" do
    make_app do
      get("/thanks") do
        script = Newsman::TrackingScript.new(REMARKETING_ID).without_pageview
        newsman_tracking_script(script)
      end
      get("/bad") { newsman_tracking_script("<script>") }
    end
    get "/thanks"

    refute_includes last_response.body, "pageview"

    get "/bad"

    assert_kind_of Newsman::InvalidArgumentError, last_request.env["sinatra.error"]
  end

  test "the nonce comes from the argument, a helper of the application, or the env" do
    make_app do
      set :newsman_remarketing_id, REMARKETING_ID
      get("/given") { newsman_tracking_script(nonce: "abc") }
      get("/env") { newsman_tracking_script }
    end
    get "/given"

    assert_match(/\A<script nonce="abc">/, last_response.body)

    get "/env", {}, { "newsman.csp_nonce" => "from-env" }

    assert_match(/\A<script nonce="from-env">/, last_response.body)

    app.helpers { def content_security_policy_nonce = "from-helper" }
    get "/env", {}, { "newsman.csp_nonce" => "from-env" }

    assert_match(/\A<script nonce="from-helper">/, last_response.body)
  end
end
