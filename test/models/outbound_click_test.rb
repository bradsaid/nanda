require "test_helper"
require "minitest/mock"

class OutboundClickTest < ActiveSupport::TestCase
  PRODUCTS = [
    { item: "pot", category: "pot", product: "Named Pot", brand: "B", match: "confirmed", evidence_url: "https://e.com/n",
      buy: [ { store: "amazon", url: "https://www.amazon.com/dp/B000000001", asin: "B000000001" } ] }
  ].map(&:with_indifferent_access).freeze

  POT = ShopCatalog.anchor(PRODUCTS[0])

  def dest(url, host: "www.nakedandafraidfan.com")
    OutboundClick.outbound_destination(url, request_host: host)
  end

  test "external http(s) links are outbound" do
    uri = dest("https://www.youtube.com/watch?v=abc")
    assert_equal "www.youtube.com", uri.host
    assert_equal "/watch", uri.path

    uri = dest("http://open.spotify.com/show/xyz")
    assert_equal "open.spotify.com", uri.host
  end

  test "protocol-relative external links are outbound" do
    uri = dest("//www.instagram.com/nakedandafraid")
    assert_equal "www.instagram.com", uri.host
  end

  test "internal paths and our own hosts are not outbound" do
    assert_nil dest("/episodes")
    assert_nil dest("/shop")
    assert_nil dest("https://www.nakedandafraidfan.com/survivors")
    assert_nil dest("https://nakedandafraidfan.com/items")
    assert_nil dest("http://www.example.com/about", host: "www.example.com")
    assert_nil dest("#content")
    assert_nil dest("mailto:tips@example.com")
  end

  test "look-alike hosts are outbound" do
    uri = dest("https://nakedandafraidfan.com.evil.example/phish")
    assert_equal "nakedandafraidfan.com.evil.example", uri.host

    uri = dest("https://www.nakedandafraidfan.com.attacker.test/")
    assert_equal "www.nakedandafraidfan.com.attacker.test", uri.host
  end

  test "shop /go/ hops resolve to the catalog buy URL" do
    ShopCatalog.stub(:products, PRODUCTS) do
      uri = dest("/go/#{POT}")
      assert_equal "www.amazon.com", uri.host
      assert_match %r{/dp/B000000001}, uri.path

      uri = dest("https://www.example.com/go/#{POT}?from=shop", host: "www.example.com")
      assert_equal "www.amazon.com", uri.host
    end
  end

  test "an unknown /go/ slug is not recorded" do
    ShopCatalog.stub(:products, PRODUCTS) do
      assert_nil dest("/go/not-a-product")
    end
  end

  test "referring paths keep only a same-site path" do
    assert_equal "/podcasts", OutboundClick.sanitize_referring_path("/podcasts?utm=1#x")
    assert_nil OutboundClick.sanitize_referring_path("https://evil.example/podcasts")
    assert_nil OutboundClick.sanitize_referring_path("//evil.example/podcasts")
  end

  test "no IP address or user agent columns exist" do
    assert_empty OutboundClick.column_names & %w[ip_address remote_ip user_agent visitor_id session_id user_id]
  end
end
