require "test_helper"

class CloudflareIpsTest < ActiveSupport::TestCase
  test "published IPv4 and IPv6 edges are recognised as proxies" do
    assert CloudflareIps.proxy?("104.16.10.20")
    assert CloudflareIps.proxy?("172.64.1.2")
    assert CloudflareIps.proxy?("2606:4700::1")
    assert CloudflareIps.proxy?("2a06:98c0::1")
  end

  test "ordinary visitor addresses are not treated as Cloudflare" do
    assert_not CloudflareIps.proxy?("203.0.113.50")
    assert_not CloudflareIps.proxy?("8.8.8.8")
    assert_not CloudflareIps.proxy?("198.51.100.66")
    assert_not CloudflareIps.proxy?("2001:db8::50")
  end

  test "blank or invalid values are not treated as Cloudflare" do
    assert_not CloudflareIps.proxy?(nil)
    assert_not CloudflareIps.proxy?("")
    assert_not CloudflareIps.proxy?("not-an-ip")
  end

  test "the checked-in list still covers the ranges used in request specs" do
    cidrs = CloudflareIps.cidrs
    assert_includes cidrs, "104.16.0.0/13"
    assert_includes cidrs, "2606:4700::/32"
    assert_operator cidrs.size, :>=, 20
  end

  test "Rails keeps the default private proxies after adding Cloudflare" do
    proxies = Rails.application.config.action_dispatch.trusted_proxies
    assert proxies.any? { |proxy| proxy === "10.0.0.1" }
    assert proxies.any? { |proxy| proxy === "192.168.1.1" }
    assert proxies.any? { |proxy| proxy === "104.16.10.20" }
    assert proxies.any? { |proxy| proxy === "2606:4700::1" }
  end
end
