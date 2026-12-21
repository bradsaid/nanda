require "test_helper"
require "open3"

# Existing outbound_clicks.js also mirrors external clicks into GA4 when the
# layout's gtag is on the page. The Google tag itself is covered by GoogleTagTest.
class OutboundClicksGa4Test < ActionDispatch::IntegrationTest
  test "outbound_clicks.js fires a GA4 click event with outbound true" do
    src = Rails.root.join("app/javascript/outbound_clicks.js").read
    assert_match(/window\.gtag\("event", "click"/, src)
    assert_match(/outbound:\s*true/, src)
    assert_match(/transport_type:\s*"beacon"/, src)
    assert_match(/link_url:/, src)
    assert_match(/link_domain:/, src)
    ga4 = src[/function sendGa4\(dest\) \{.*?\n  \}/m]
    assert ga4, "sendGa4 helper should be present"
    assert_no_match(/link_text/, ga4)
    assert_match(/typeof window\.gtag !== "function"/, src)
  end

  test "the GA4 outbound helper runs against a fake DOM" do
    harness = Rails.root.join("test/javascript/outbound_clicks_ga4_harness.js")
    stdout, stderr, status = Open3.capture3("node", harness.to_s)
    assert status.success?, "outbound GA4 harness failed:\n#{stdout}\n#{stderr}"
    assert_equal "ok", stdout.strip
  end

  test "a public page still loads gtag once and the outbound click module" do
    get "/"
    assert_response :success
    doc = Nokogiri::HTML(response.body)
    assert_equal 1, doc.css("script[src*='googletagmanager.com/gtag/js']").size
    map = JSON.parse(doc.at_css("script[type=importmap]").text)["imports"]
    assert map.key?("outbound_clicks")
    app = Rails.root.join("app/javascript/app.js").read
    assert_match(/import "outbound_clicks"/, app)
  end
end
