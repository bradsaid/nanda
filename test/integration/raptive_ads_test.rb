require "test_helper"

# Raptive (AdThrive) head tag + Email Link ID must render as nonce'd inline scripts on
# public pages, stay off admin/forum/error surfaces, and ads.txt must 301 to AdThrive.
class RaptiveAdsTest < ActionDispatch::IntegrationTest
  SITE_ID     = "6aea11703b95dc19aff76ad0".freeze
  ADS_TXT_URL = "https://ads.adthrive.com/sites/#{SITE_ID}/ads.txt".freeze
  RAPTIVE_HOSTS = %w[
    https://ads.adthrive.com
    https://ads.rapt-c-0.net
    https://ads.rapt-c-1.net
  ].freeze

  def page(path = "/")
    get path
    assert_response :success
    Nokogiri::HTML(response.body)
  end

  def csp_directives
    header = response.headers["Content-Security-Policy"].to_s
    header.split(";").map(&:strip).to_h { |d| d.split(" ", 2) }
  end

  def csp_script_nonce
    directive = csp_directives["script-src"]
    assert directive, "no script-src in CSP header"
    directive[/'nonce-([^']+)'/, 1]
  end

  def raptive_head_scripts(doc)
    doc.css("script").select { |s| s.text.include?("w.adthrive.host = 'ads.adthrive.com'") }
  end

  def email_link_scripts(doc)
    doc.css("script").select { |s| s.text.include?("detectEmails") && s.text.include?("identityApi") }
  end

  test "public pages include the Raptive head tag with site id and failover hosts" do
    doc = page("/")
    scripts = raptive_head_scripts(doc)
    assert_equal 1, scripts.size
    body = scripts.first.text
    assert_includes body, SITE_ID
    assert_includes body, "ads.adthrive.com"
    assert_includes body, "ads.rapt-c-0.net"
    assert_includes body, "ads.rapt-c-1.net"
    assert_includes body, "ads.min.js"
    assert_equal "1", scripts.first["data-no-optimize"]
    assert_equal "false", scripts.first["data-cfasync"]
  end

  test "public pages include the Email Link ID script" do
    doc = page("/")
    scripts = email_link_scripts(doc)
    assert_equal 1, scripts.size
    assert_includes scripts.first.text, "adt_ei"
    assert_includes scripts.first.text, "history.replaceState"
  end

  test "Raptive scripts carry the CSP script-src nonce" do
    doc = page("/")
    nonce = csp_script_nonce
    assert nonce.present?, "script-src must carry a nonce"
    assert_equal nonce, raptive_head_scripts(doc).first["nonce"]
    assert_equal nonce, email_link_scripts(doc).first["nonce"]
  end

  test "Raptive tags appear on content pages and stay off error pages" do
    [ "/", "/survivors", "/episodes" ].each do |path|
      doc = page(path)
      assert_equal 1, raptive_head_scripts(doc).size, path
      assert_equal 1, email_link_scripts(doc).size, path
    end
  end

  test "ads are not rendered on auth pages" do
    get new_session_path
    assert_response :success
    doc = Nokogiri::HTML(response.body)
    assert_empty raptive_head_scripts(doc)
    assert_empty email_link_scripts(doc)
  end

  test "legacy AdSense meta and Funding Choices are gone" do
    doc = page("/")
    assert_empty doc.css("meta[name=google-adsense-account]")
    assert_empty doc.css("script[src*='fundingchoicesmessages.google.com']")
    assert_not_includes response.body, "googlefcPresent"
    assert_not_includes response.body, "ca-pub-7765489985293011"
  end

  test "ads.txt 301s to the AdThrive ads.txt URL" do
    get "/ads.txt"
    assert_response :redirect
    assert_equal 301, response.status
    assert_equal ADS_TXT_URL, response.headers["Location"]
  end

  test "no static public/ads.txt shadows the redirect" do
    assert_not Rails.public_path.join("ads.txt").exist?,
               "public/ads.txt must be removed or the static file server serves it ahead of the route"
  end

  test "CSP allowlists Raptive script, connect, img, and frame hosts" do
    page("/")
    directives = csp_directives
    RAPTIVE_HOSTS.each do |host|
      assert_includes directives["script-src"], host
      assert_includes directives["connect-src"], host
      assert_includes directives["img-src"], host
      assert_includes directives["frame-src"], host
    end
    assert_includes directives["frame-src"], "https://track.adthrive.com"
    assert_includes directives["script-src"], "https://securepubads.g.doubleclick.net"
  end
end
