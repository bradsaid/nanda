require "test_helper"
require "rack/mock"

# Visitor IP resolution behind Heroku, with and without Cloudflare in front.
#
# Heroku appends the address that connected to the router as the last
# X-Forwarded-For hop. Direct clients therefore cannot hide behind a spoofed
# header. Once Cloudflare proxies the site, that last hop is a Cloudflare
# edge, and both Rack::Attack (req.ip) and request.remote_ip have to skip it.
class CloudflareVisitorIpTest < ActionDispatch::IntegrationTest
  include ActiveSupport::Testing::TimeHelpers

  BROWSER_UA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 " \
               "(KHTML, like Gecko) Chrome/140.0 Safari/537.36".freeze

  VISITOR_A = "203.0.113.50".freeze
  VISITOR_B = "203.0.113.51".freeze
  DIRECT_CLIENT = "198.51.100.66".freeze
  CF_EDGE = "104.16.10.20".freeze
  CF_EDGE_V6 = "2606:4700::20".freeze
  VISITOR_V6 = "2001:db8::50".freeze

  setup do
    @was_cache = Rails.cache
    Rails.cache = ActiveSupport::Cache::MemoryStore.new

    @was_enabled = Rack::Attack.enabled
    @was_store   = Rack::Attack.cache.store
    Rack::Attack.enabled     = true
    Rack::Attack.cache.store = ActiveSupport::Cache::MemoryStore.new
  end

  teardown do
    Rails.cache = @was_cache
    Rack::Attack.reset!
    Rack::Attack.enabled     = @was_enabled
    Rack::Attack.cache.store = @was_store
  end

  def heroku_headers(connecting_ip:, forwarded_for:, cf_connecting_ip: nil)
    headers = {
      "REMOTE_ADDR" => connecting_ip,
      "HTTP_X_FORWARDED_FOR" => forwarded_for,
      "HTTP_USER_AGENT" => BROWSER_UA
    }
    headers["HTTP_CF_CONNECTING_IP"] = cf_connecting_ip if cf_connecting_ip
    headers
  end

  def rack_ip(headers)
    Rack::Request.new(Rack::MockRequest.env_for("/items", headers)).ip
  end

  def recorded_remote_ip(headers)
    get "/items", headers: headers
    assert_response :success
    PageView.order(:id).last.ip_address
  end

  def get_as(headers, path = "/items")
    get path, headers: headers
  end

  test "a direct-to-Heroku request keeps the connecting visitor IP" do
    headers = heroku_headers(
      connecting_ip: DIRECT_CLIENT,
      forwarded_for: DIRECT_CLIENT
    )

    assert_equal DIRECT_CLIENT, rack_ip(headers)
    assert_equal DIRECT_CLIENT, recorded_remote_ip(headers)
  end

  test "a Cloudflare-proxied request uses the visitor IP when CF-Connecting-IP is present" do
    headers = heroku_headers(
      connecting_ip: CF_EDGE,
      forwarded_for: "#{VISITOR_A}, #{CF_EDGE}",
      cf_connecting_ip: VISITOR_A
    )

    assert_equal VISITOR_A, rack_ip(headers)
    assert_equal VISITOR_A, recorded_remote_ip(headers)
  end

  test "a Cloudflare-proxied request uses the visitor IP when CF-Connecting-IP is absent" do
    headers = heroku_headers(
      connecting_ip: CF_EDGE,
      forwarded_for: "#{VISITOR_A}, #{CF_EDGE}"
    )

    assert_equal VISITOR_A, rack_ip(headers)
    assert_equal VISITOR_A, recorded_remote_ip(headers)
  end

  test "a Cloudflare-proxied IPv6 request uses the visitor IP" do
    headers = heroku_headers(
      connecting_ip: CF_EDGE_V6,
      forwarded_for: "#{VISITOR_V6}, #{CF_EDGE_V6}",
      cf_connecting_ip: VISITOR_V6
    )

    assert_equal VISITOR_V6, rack_ip(headers)
    assert_equal VISITOR_V6, recorded_remote_ip(headers)
  end

  test "a private Heroku router address still yields the Cloudflare visitor" do
    headers = heroku_headers(
      connecting_ip: "10.1.2.3",
      forwarded_for: "#{VISITOR_A}, #{CF_EDGE}",
      cf_connecting_ip: VISITOR_A
    )

    assert_equal VISITOR_A, rack_ip(headers)
    assert_equal VISITOR_A, recorded_remote_ip(headers)
  end

  test "a direct client cannot spoof CF-Connecting-IP or X-Forwarded-For" do
    headers = heroku_headers(
      connecting_ip: DIRECT_CLIENT,
      forwarded_for: "8.8.8.8, 1.1.1.1, #{DIRECT_CLIENT}",
      cf_connecting_ip: "9.9.9.9"
    )

    assert_equal DIRECT_CLIENT, rack_ip(headers)
    assert_equal DIRECT_CLIENT, recorded_remote_ip(headers)
  end

  test "a direct client cannot hide behind a forged Cloudflare hop" do
    headers = heroku_headers(
      connecting_ip: DIRECT_CLIENT,
      forwarded_for: "8.8.8.8, #{CF_EDGE}, #{DIRECT_CLIENT}",
      cf_connecting_ip: VISITOR_A
    )

    assert_equal DIRECT_CLIENT, rack_ip(headers)
    assert_equal DIRECT_CLIENT, recorded_remote_ip(headers)
  end

  test "two visitors through the same Cloudflare edge do not share a throttle bucket" do
    visitor_a = heroku_headers(
      connecting_ip: CF_EDGE,
      forwarded_for: "#{VISITOR_A}, #{CF_EDGE}",
      cf_connecting_ip: VISITOR_A
    )
    visitor_b = heroku_headers(
      connecting_ip: CF_EDGE,
      forwarded_for: "#{VISITOR_B}, #{CF_EDGE}",
      cf_connecting_ip: VISITOR_B
    )

    freeze_time do
      31.times { get_as visitor_a }
      assert_response :too_many_requests

      get_as visitor_b
      assert_response :success, "a different visitor on the same Cloudflare edge must be unaffected"
    end
  end

  test "the same visitor through Cloudflare still trips the burst throttle" do
    headers = heroku_headers(
      connecting_ip: CF_EDGE,
      forwarded_for: "#{VISITOR_A}, #{CF_EDGE}",
      cf_connecting_ip: VISITOR_A
    )

    freeze_time { 31.times { get_as headers } }
    assert_response :too_many_requests
  end
end
