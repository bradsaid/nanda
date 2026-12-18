require "test_helper"

# Raptive (AdThrive) head tag + Email Link ID must render on public pages, stay
# off admin/forum/error surfaces, and ads.txt must 301 to AdThrive. Ad-page
# script-src allows 'unsafe-inline' and omits the nonce so friendly Google
# iframes can fill; non-ad pages keep the nonce-based policy.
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

  test "Raptive scripts still render on ad pages whose script-src omits the nonce" do
    doc = page("/")
    script_src = csp_directives["script-src"].to_s
    assert_includes script_src, "'unsafe-inline'"
    assert_not_includes script_src, "'nonce-"
    assert_equal 1, raptive_head_scripts(doc).size
    assert_equal 1, email_link_scripts(doc).size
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
    end
    assert_includes directives["script-src"], "https://securepubads.g.doubleclick.net"
  end

  def csp_tokens(directives, name)
    directives[name].to_s.split
  end

  AD_PAGE_PATHS = [ "/", "/survivors", "/episodes", "/survivors/test-survivor-a", "/shop" ].freeze

  test "ad pages loosen CSP for Raptive eval, frames, workers, and video" do
    AD_PAGE_PATHS.each do |path|
      page(path)
      directives = csp_directives
      script_src = csp_tokens(directives, "script-src")
      frame_src  = csp_tokens(directives, "frame-src")
      worker_src = csp_tokens(directives, "worker-src")
      media_src  = csp_tokens(directives, "media-src")

      assert_includes script_src, "'unsafe-eval'", path
      assert_includes script_src, "'unsafe-inline'", path
      assert_includes script_src, "'self'", path
      assert_includes script_src, "https:", path
      assert_not_includes directives["script-src"].to_s, "'nonce-",
                          "#{path}: script-src must omit the nonce so 'unsafe-inline' is honored"
      assert_includes frame_src, "'self'", path
      assert_includes frame_src, "https:", path
      assert_includes worker_src, "'self'", path
      assert_includes worker_src, "blob:", path
      assert_includes worker_src, "https:", path
      assert_includes media_src, "'self'", path
      assert_includes media_src, "https:", path
      assert_includes media_src, "data:", path
      assert_includes media_src, "blob:", path
    end
  end

  test "ad pages force a full reload so Turbo Drive cannot strip Raptive slots" do
    AD_PAGE_PATHS.each do |path|
      doc = page(path)
      meta = doc.at_css("meta[name='turbo-visit-control']")
      assert meta, "#{path} must emit turbo-visit-control"
      assert_equal "reload", meta["content"], path
    end
  end

  test "non-ad pages keep the tighter CSP and Turbo Drive" do
    ENV["FORUM_ENABLED"] = "true"

    get new_session_path
    assert_response :success
    assert_non_ad_csp_and_turbo("/session/new")

    get forum_path
    assert_response :success
    assert_non_ad_csp_and_turbo("/forum")

    post session_path, params: { email_address: users(:admin).email_address, password: "password" }
    get admin_root_path
    assert_response :success
    assert_non_ad_csp_and_turbo("/admin")

    get edit_admin_episode_path(episodes(:one))
    assert_response :success
    assert_non_ad_csp_and_turbo("admin episode form")
    assert_select "#participants-table"
  ensure
    ENV["FORUM_ENABLED"] = nil
  end

  def assert_non_ad_csp_and_turbo(label)
    directives = csp_directives
    script_src = csp_tokens(directives, "script-src")
    frame_src  = csp_tokens(directives, "frame-src")
    worker_src = csp_tokens(directives, "worker-src")
    media_src  = csp_tokens(directives, "media-src")

    assert_not_includes script_src, "'unsafe-eval'", label
    assert_not_includes script_src, "'unsafe-inline'", label
    assert_includes directives["script-src"].to_s, "'nonce-",
                    "#{label}: non-ad script-src must keep the per-request nonce"
    assert csp_script_nonce.present?, "#{label}: script-src nonce must be present"
    assert_includes frame_src, "https://www.googletagmanager.com", label
    assert_includes frame_src, "https://ads.adthrive.com", label
    assert_not_includes frame_src, "https:", "#{label}: frame-src should stay an explicit host allowlist"
    assert_equal %w['self'], worker_src, label
    assert_equal %w['self'], media_src, label

    doc = Nokogiri::HTML(response.body)
    assert_nil doc.at_css("meta[name='turbo-visit-control']"), "#{label} must keep Turbo Drive"
    assert_empty raptive_head_scripts(doc), label
  end
end
