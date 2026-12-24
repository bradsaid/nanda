require "test_helper"
require "minitest/mock"

class OutboundClicksControllerTest < ActionDispatch::IntegrationTest
  BROWSER_UA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 " \
               "(KHTML, like Gecko) Chrome/140.0 Safari/537.36".freeze
  IPHONE_UA  = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 " \
               "(KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1".freeze

  PRODUCTS = [
    { item: "pot", category: "pot", product: "Named Pot", brand: "B", match: "confirmed", evidence_url: "https://e.com/n",
      buy: [ { store: "amazon", url: "https://www.amazon.com/dp/B000000001", asin: "B000000001" } ] }
  ].map(&:with_indifferent_access).freeze

  POT = ShopCatalog.anchor(PRODUCTS[0])

  def ping(destination, referring: "/podcasts", text: "Watch on YouTube", ua: BROWSER_UA, headers: {})
    post outbound_click_path,
         params: { destination_url: destination, referring_path: referring, link_text: text },
         headers: { "HTTP_USER_AGENT" => ua }.merge(headers)
  end

  def last_click = OutboundClick.order(:id).last

  def sign_in(user)
    post session_path, params: { email_address: user.email_address, password: "password" }
  end

  test "an external click is stored and the response is empty" do
    assert_difference "OutboundClick.count", 1 do
      ping "https://www.youtube.com/watch?v=abc"
    end
    assert_response :no_content

    click = last_click
    assert_equal "www.youtube.com", click.destination_host
    assert_equal "https://www.youtube.com/watch?v=abc", click.destination_url
    assert_equal "/watch", click.destination_path
    assert_equal "/podcasts", click.referring_path
    assert_equal "Watch on YouTube", click.link_text
    assert_equal false, click.is_mobile
  end

  test "internal links are not treated as outbound" do
    assert_no_difference "OutboundClick.count" do
      ping "/episodes", referring: "/"
      ping "https://www.example.com/survivors", referring: "/"
      ping "https://www.nakedandafraidfan.com/items", referring: "/"
      ping "mailto:tips@example.com", referring: "/"
    end
    assert_response :no_content
  end

  test "a shop /go/ click is stored as the catalog destination" do
    ShopCatalog.stub(:products, PRODUCTS) do
      assert_difference "OutboundClick.count", 1 do
        ping "/go/#{POT}?from=shop", referring: "/shop", text: "View on Amazon"
      end
    end
    click = last_click
    assert_equal "www.amazon.com", click.destination_host
    assert_match %r{amazon\.com/dp/B000000001}, click.destination_url
    assert_equal "/shop", click.referring_path
  end

  test "clicks from admin pages are not stored" do
    assert_no_difference "OutboundClick.count" do
      ping "https://www.youtube.com/watch?v=abc", referring: "/admin/episodes"
    end
    assert_response :no_content
  end

  test "known bots are not stored" do
    assert_no_difference "OutboundClick.count" do
      ping "https://www.youtube.com/watch?v=abc",
           ua: "Mozilla/5.0 (compatible; Googlebot/2.1; +http://www.google.com/bot.html)"
    end
    assert_response :no_content
  end

  test "a mobile user agent is flagged without storing the agent" do
    ping "https://www.instagram.com/nakedandafraid", ua: IPHONE_UA
    assert last_click.is_mobile
    stored = last_click.attributes.values.map(&:to_s).join(" ")
    assert_no_match(/iPhone/, stored)
  end

  test "the beacon is not recorded as a page view" do
    assert_no_difference "PageView.count" do
      ping "https://www.youtube.com/watch?v=abc"
    end
  end

  test "a database error still returns no content" do
    OutboundClick.stub(:create!, ->(*) { raise ActiveRecord::StatementInvalid, "boom" }) do
      ping "https://www.youtube.com/watch?v=abc"
      assert_response :no_content
    end
  end

  test "the admin page is not available to the public or to ordinary members" do
    get admin_outbound_clicks_path
    assert_redirected_to root_path
    sign_in users(:one)
    get admin_outbound_clicks_path
    assert_redirected_to root_path
  end

  test "an admin sees totals, top hosts, referring pages and recent clicks" do
    OutboundClick.create!(destination_url: "https://www.youtube.com/watch?v=abc",
                          destination_host: "www.youtube.com", destination_path: "/watch",
                          referring_path: "/podcasts", link_text: "Watch on YouTube")
    2.times do
      OutboundClick.create!(destination_url: "https://www.amazon.com/dp/B000000001",
                            destination_host: "www.amazon.com", destination_path: "/dp/B000000001",
                            referring_path: "/shop", link_text: "View on Amazon")
    end
    OutboundClick.create!(destination_url: "https://www.instagram.com/x",
                          destination_host: "www.instagram.com", referring_path: "/",
                          created_at: 10.days.ago)

    sign_in users(:admin)
    get admin_outbound_clicks_path
    assert_response :success
    assert_select "h1", "Outbound Clicks"
    counts = css_select(".card .h4").map { |n| n.text.strip }
    assert_equal %w[3 3 4 4], counts
    assert_select "td", text: "www.youtube.com"
    assert_select "td", text: "www.amazon.com"
    assert_select "td", text: "/podcasts"
    assert_select "td", text: "/shop"
    assert_select "nav[aria-label=Admin] a[href=?]", admin_outbound_clicks_path
  end

  test "an admin can open destination URLs, hosts, and referring pages from the clicks list" do
    OutboundClick.create!(destination_url: "https://www.youtube.com/watch?v=abc",
                          destination_host: "www.youtube.com", destination_path: "/watch",
                          referring_path: "/podcasts", link_text: "Watch on YouTube")
    OutboundClick.create!(destination_url: "javascript:alert(1)",
                          destination_host: "evil.example", referring_path: "https://evil.example/")

    sign_in users(:admin)
    get admin_outbound_clicks_path
    assert_response :success

    assert_select "a[href=?][target=_blank][rel=?]", "https://www.youtube.com/", "noopener noreferrer",
                  text: "www.youtube.com"
    assert_select "a[href=?][target=_blank][rel=?]", "https://www.youtube.com/watch?v=abc",
                  "noopener noreferrer", text: "www.youtube.com"
    assert_select "a[href=?][target=_blank][rel=?]", "https://www.youtube.com/watch?v=abc",
                  "noopener noreferrer", text: "https://www.youtube.com/watch?v=abc"
    assert_select "a[href=?]", "/podcasts", text: "/podcasts"
    assert_select "a[href=?]", "javascript:alert(1)", count: 0
    assert_select "a[href=?]", "https://evil.example/", text: "https://evil.example/", count: 0
    assert_select "td", text: "javascript:alert(1)"
    assert_select "td", text: "https://evil.example/"
  end
end
