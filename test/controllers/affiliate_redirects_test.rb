require "test_helper"
require "minitest/mock"

# /go/:anchor counts a click on a buy button, then redirects to the catalog's own URL.
class AffiliateRedirectsTest < ActionDispatch::IntegrationTest
  TAG = "nanda-test-20".freeze
  BROWSER_UA = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 " \
               "(KHTML, like Gecko) Chrome/140.0 Safari/537.36".freeze
  IPHONE_UA  = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 " \
               "(KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1".freeze

  PRODUCTS = [
    { item: "pot", category: "pot", product: "Named Pot", brand: "B", match: "confirmed", evidence_url: "https://e.com/n",
      image: "https://m.media-amazon.com/images/I/test._AC_SL500_.jpg",
      buy: [{ store: "amazon", url: "https://www.amazon.com/dp/B000000001", asin: "B000000001" }] },
    { item: "knife", category: "blade", product: "Elsewhere Knife", brand: "C", match: "likely", evidence_url: "https://e.com/k",
      buy: [{ store: "rei.com", url: "https://www.rei.com/k" }, { store: "x.com", url: "https://x.com/k" }] }
  ].map(&:with_indifferent_access).freeze

  POT   = ShopCatalog.anchor(PRODUCTS[0])
  KNIFE = ShopCatalog.anchor(PRODUCTS[1])

  def with_products(&block) = ShopCatalog.stub(:products, PRODUCTS, &block)

  def with_tag(tag = TAG)
    was = ENV["AMAZON_ASSOCIATE_TAG"]
    ENV["AMAZON_ASSOCIATE_TAG"] = tag
    yield
  ensure
    ENV["AMAZON_ASSOCIATE_TAG"] = was
  end

  SAME_SITE_REFERER = "http://www.example.com/shop".freeze  # the integration-test host

  # What every modern browser sends on a click from one of our own pages.
  BROWSER_HEADERS = { "HTTP_SEC_FETCH_SITE" => "same-origin", "HTTP_ACCEPT_LANGUAGE" => "en-US,en;q=0.9" }.freeze

  def click(path, ua: BROWSER_UA, headers: {}, browser_headers: true)
    base = { "HTTP_USER_AGENT" => ua }
    base.merge!(BROWSER_HEADERS) if browser_headers
    get path, headers: base.merge(headers)
  end

  # A click as a real browser sends it from one of our own pages.
  def page_click(path, **opts)
    click path, **opts, headers: { "HTTP_REFERER" => SAME_SITE_REFERER }.merge(opts.fetch(:headers, {}))
  end

  def last_click = AffiliateClick.order(:id).last

  def with_memory_cache(&block) = Rails.stub(:cache, ActiveSupport::Cache::MemoryStore.new, &block)

  def sign_in(user)
    post session_path, params: { email_address: user.email_address, password: "password" }
  end

  # --- redirect ---------------------------------------------------------------

  test "redirects to the tagged Amazon URL with no caching" do
    with_products do
      with_tag do
        click go_path(POT, from: "shop")
        assert_response :found
        assert_equal "https://www.amazon.com/dp/B000000001?tag=#{TAG}", response.location
        assert_includes response.location, "tag="
        assert_match(/no-store/, response.headers["Cache-Control"])
      end
    end
  end

  test "an unknown anchor is a 404 and nothing is recorded" do
    with_products do
      assert_no_difference "AffiliateClick.count" do
        click go_path("p-not-a-product")
        assert_response :not_found
      end
    end
  end

  test "a raw url parameter is ignored: the destination only ever comes from the catalog" do
    with_products do
      click go_path(POT, url: "https://evil.example/phish", to: "https://evil.example/", store: "https://evil.example/")
      assert_response :found
      assert_match %r{\Ahttps://www\.amazon\.com/dp/B000000001}, response.location
      assert_no_match(/evil/, response.location)
    end
  end

  test "a store index picks that buy link, and an out-of-range index is a 404" do
    with_products do
      click go_path(KNIFE)
      assert_equal "https://www.rei.com/k", response.location
      click go_path(KNIFE, store: 1)
      assert_equal "https://x.com/k", response.location
      click go_path(KNIFE, store: 2)
      assert_response :not_found
    end
  end

  # --- recording --------------------------------------------------------------

  test "a click row is created with the placement and product details" do
    with_products do
      assert_difference "AffiliateClick.count", 1 do
        click go_path(POT, from: "guide"), headers: { "HTTP_REFERER" => "http://www.example.com/shop/guides/pot?x=1" }
      end
    end
    c = AffiliateClick.order(:id).last
    assert_equal POT, c.product_anchor
    assert_equal "Named Pot", c.product_name
    assert_equal "pot", c.item
    assert_equal "amazon", c.store
    assert_equal "www.amazon.com", c.destination_host
    assert_equal "guide", c.placement
    assert_equal "/shop/guides/pot", c.referring_path   # path only, no query
    assert_equal false, c.is_mobile
  end

  test "a non-Amazon click records the store name, and a phone is flagged mobile" do
    with_products do
      click go_path(KNIFE, store: 1, from: "item"), ua: IPHONE_UA
    end
    c = AffiliateClick.order(:id).last
    assert_equal "x.com", c.store
    assert_equal "x.com", c.destination_host
    assert_equal true, c.is_mobile
  end

  test "a junk placement is dropped and an external referrer is not stored" do
    with_products do
      click go_path(POT, from: "<script>alert(1)</script>"), headers: { "HTTP_REFERER" => "https://elsewhere.example/page" }
    end
    c = AffiliateClick.order(:id).last
    assert_nil c.placement
    assert_nil c.referring_path
  end

  test "known crawlers and command-line tools are redirected but not stored at all" do
    with_products do
      assert_no_difference "AffiliateClick.count" do
        [ "Googlebot/2.1 (+http://www.google.com/bot.html)", "AhrefsBot/7.0", "curl/8.4.0",
          "Mozilla/5.0 HeadlessChrome/120.0", "python-requests/2.31" ].each do |ua|
          page_click go_path(POT), ua: ua
          assert_response :found, "expected a redirect for #{ua.inspect}"
          assert_match %r{amazon\.com/dp/B000000001}, response.location
        end
      end
    end
  end

  # --- suspected_bot flag -----------------------------------------------------

  test "a same-site referer with a normal browser is counted and records the page path" do
    with_products do
      assert_difference "AffiliateClick.count", 1 do
        click go_path(POT, from: "shop"), headers: { "HTTP_REFERER" => "https://www.nakedandafraidfan.com/shop/guides/pot?utm=x#top" }
      end
      assert_response :found
    end
    assert_equal false, last_click.suspected_bot
    assert_equal "/shop/guides/pot", last_click.referring_path
  end

  test "every site host counts as same-site: bare domain, www, the request host, and localhost" do
    with_products do
      %w[https://nakedandafraidfan.com/a https://www.nakedandafraidfan.com/a http://www.example.com/a].each do |ref|
        click go_path(POT), headers: { "HTTP_REFERER" => ref }
        assert_equal false, last_click.suspected_bot, ref
        assert_equal "/a", last_click.referring_path, ref
      end
      host! "localhost"
      click go_path(POT), headers: { "HTTP_REFERER" => "http://localhost:3000/shop" }
      assert_equal false, last_click.suspected_bot
      assert_equal "/shop", last_click.referring_path
    end
  end

  test "no Referer is stored but flagged, and still redirects" do
    with_products do
      assert_difference "AffiliateClick.count", 1 do
        click go_path(POT, from: "shop")
      end
      assert_response :found
      assert_match %r{amazon\.com/dp/B000000001}, response.location
    end
    assert_equal true, last_click.suspected_bot
    assert_nil last_click.referring_path
  end

  test "a foreign Referer is flagged and never stored" do
    with_products do
      click go_path(POT), headers: { "HTTP_REFERER" => "https://elsewhere.example/page?q=1" }
      assert_response :found
    end
    assert_equal true, last_click.suspected_bot
    assert_nil last_click.referring_path
  end

  test "a look-alike host or a malformed Referer is flagged" do
    with_products do
      [ "https://nakedandafraidfan.com.evil.example/a", "https://evilnakedandafraidfan.com/a", "not a url ::", "/shop" ].each do |ref|
        click go_path(POT), headers: { "HTTP_REFERER" => ref }
        assert_response :found
        assert_equal true, last_click.suspected_bot, ref
        assert_nil last_click.referring_path, ref
      end
    end
  end

  test "automation and HTTP-library user agents are flagged even with a same-site Referer" do
    uas = %w[axios/1.6.0 node-fetch/1.0 Scrapy/2.11 aiohttp/3.9 python-httpx/0.27 okhttp/4.12.0 Java/17.0.2
             libwww-perl/6.67 Selenium/4.0 Playwright/1.40 Puppeteer/21 PhantomJS/2.1 Go-http-client/2.0]
    # The ones BOT_PATTERN already knows are not stored at all; the rest must be stored and flagged.
    stored = uas.reject { |ua| TrackPageViews::BOT_PATTERN.match?(ua) }
    assert_operator stored.size, :>=, 8
    with_products do
      stored.each do |ua|
        assert_difference "AffiliateClick.count", 1, ua do
          page_click go_path(POT), ua: ua
        end
        assert_response :found
        assert_equal true, last_click.suspected_bot, ua
      end
    end
  end

  test "a blank user agent is stored but flagged, and still redirects" do
    with_products do
      assert_difference "AffiliateClick.count", 1 do
        page_click go_path(POT), ua: ""
      end
      assert_response :found
      assert_match %r{amazon\.com/dp/B000000001}, response.location
    end
    assert_equal true, last_click.suspected_bot
  end

  test "an iPhone with a same-site Referer is counted" do
    with_products { page_click go_path(KNIFE, store: 1), ua: IPHONE_UA }
    assert_equal false, last_click.suspected_bot
    assert_equal true, last_click.is_mobile
  end

  # --- Referer shape and browser headers -------------------------------------

  def screen_reasons(path = "/go/x", headers = {})
    env = Rack::MockRequest.env_for("http://www.example.com#{path}", { "HTTP_USER_AGENT" => BROWSER_UA }.merge(headers))
    AffiliateClickScreen.new(ActionDispatch::Request.new(env)).reasons
  end

  test "an origin-only same-site Referer is flagged, stores no path, and still redirects" do
    with_products do
      [ "https://www.nakedandafraidfan.com", "https://nakedandafraidfan.com", "http://www.example.com", "https://www.nakedandafraidfan.com?x=1" ].each do |ref|
        assert_difference "AffiliateClick.count", 1, ref do
          click go_path(POT, from: "shop"), headers: { "HTTP_REFERER" => ref }
        end
        assert_response :found, ref
        assert_match %r{amazon\.com/dp/B000000001}, response.location
        assert_equal true, last_click.suspected_bot, ref
        assert_nil last_click.referring_path, ref
        assert_equal [ :origin_only_referer ], screen_reasons("/go/x", BROWSER_HEADERS.merge("HTTP_REFERER" => ref)), ref
      end
    end
  end

  test "a same-site Referer with a full page path is counted" do
    with_products do
      %w[/shop /survivors/12 /shop/guides/pot].each do |path|
        click go_path(POT, from: "shop"), headers: { "HTTP_REFERER" => "https://www.nakedandafraidfan.com#{path}" }
        assert_response :found
        assert_equal false, last_click.suspected_bot, path
        assert_equal path, last_click.referring_path
      end
    end
  end

  test "the home page's literal / path is a real path and is counted" do
    with_products do
      click go_path(POT, from: "home"), headers: { "HTTP_REFERER" => "https://www.nakedandafraidfan.com/" }
      assert_response :found
      assert_equal false, last_click.suspected_bot
      assert_equal "/", last_click.referring_path
      assert_equal "home", last_click.placement
    end
  end

  test "Sec-Fetch-Site other than same-origin is flagged but still redirects" do
    with_products do
      %w[cross-site none].each do |site|
        assert_difference "AffiliateClick.count", 1, site do
          page_click go_path(POT), headers: { "HTTP_SEC_FETCH_SITE" => site }
        end
        assert_response :found
        assert_equal true, last_click.suspected_bot, site
        assert_equal "/shop", last_click.referring_path, "path is still recorded for #{site}"
      end
    end
    assert_includes screen_reasons("/go/x", BROWSER_HEADERS.merge("HTTP_REFERER" => SAME_SITE_REFERER, "HTTP_SEC_FETCH_SITE" => "cross-site")),
                    :sec_fetch_mismatch
  end

  test "Sec-Fetch-Site same-origin (or same-site) is counted" do
    with_products do
      %w[same-origin same-site Same-Origin].each do |site|
        page_click go_path(POT), headers: { "HTTP_SEC_FETCH_SITE" => site }
        assert_equal false, last_click.suspected_bot, site
      end
    end
  end

  test "an older browser with Accept-Language but no Sec-Fetch headers is counted" do
    with_products do
      page_click go_path(POT), browser_headers: false, headers: { "HTTP_ACCEPT_LANGUAGE" => "en-US,en;q=0.9" }
      assert_equal false, last_click.suspected_bot
    end
  end

  test "a missing Accept-Language alone is not enough, but missing both browser headers is flagged" do
    with_products do
      page_click go_path(POT), browser_headers: false, headers: { "HTTP_SEC_FETCH_SITE" => "same-origin" }
      assert_equal false, last_click.suspected_bot, "Sec-Fetch-Site present, no Accept-Language"

      assert_difference "AffiliateClick.count", 1 do
        page_click go_path(POT), browser_headers: false
      end
      assert_response :found
      assert_equal true, last_click.suspected_bot
      assert_equal [ :missing_browser_headers ], screen_reasons("/go/x", "HTTP_REFERER" => SAME_SITE_REFERER)
    end
  end

  test "rate guard: more than 5 clicks a minute from one IP get flagged, but all redirect" do
    with_products do
      with_memory_cache do
        results = 7.times.map do
          page_click go_path(POT), headers: { "REMOTE_ADDR" => "203.0.113.9" }
          assert_response :found
          assert_match %r{amazon\.com/dp/B000000001}, response.location
          last_click.suspected_bot
        end
        assert_equal [ false ] * 5 + [ true ] * 2, results

        # A different visitor is unaffected.
        page_click go_path(POT), headers: { "REMOTE_ADDR" => "203.0.113.10" }
        assert_equal false, last_click.suspected_bot
      end
    end
  end

  test "rate guard keys never contain the IP and nothing about it is stored" do
    store = ActiveSupport::Cache::MemoryStore.new
    with_products do
      Rails.stub(:cache, store) { page_click go_path(POT), headers: { "REMOTE_ADDR" => "203.0.113.55" } }
    end
    keys = store.instance_variable_get(:@data).keys
    assert_equal 1, keys.size
    assert_match(/\Aaffiliate-click-rate:\d+:[0-9a-f]{64}\z/, keys.first)
    assert_no_match(/203\.0\.113\.55/, keys.first)
    assert_no_match(/203\.0\.113\.55/, AffiliateClick.order(:id).last.attributes.values.join(" "))
  end

  test "a cache failure in the rate guard does not flag or break the click" do
    broken = Object.new
    def broken.increment(*) = raise("cache down")
    with_products do
      Rails.stub(:cache, broken) { page_click go_path(POT) }
      assert_response :found
    end
    assert_equal false, last_click.suspected_bot
  end

  test "AffiliateClick.suspected_bot? takes a request" do
    good = ActionDispatch::Request.new(Rack::MockRequest.env_for("http://www.example.com/go/x",
             BROWSER_HEADERS.merge("HTTP_USER_AGENT" => BROWSER_UA, "HTTP_REFERER" => SAME_SITE_REFERER)))
    bad  = ActionDispatch::Request.new(Rack::MockRequest.env_for("http://www.example.com/go/x", "HTTP_USER_AGENT" => BROWSER_UA))
    assert_not AffiliateClick.suspected_bot?(good)
    assert AffiliateClick.suspected_bot?(bad)
  end

  test "no IP address or user agent is stored" do
    assert_empty AffiliateClick.column_names & %w[ip_address remote_ip user_agent visitor_id session_id user_id]
    with_products { click go_path(POT, from: "shop"), headers: { "REMOTE_ADDR" => "203.0.113.77" } }
    stored = AffiliateClick.order(:id).last.attributes.values.map(&:to_s).join(" ")
    assert_no_match(/203\.0\.113\.77/, stored)
    assert_no_match(/Chrome/, stored)
  end

  test "a database error does not break the redirect" do
    with_products do
      AffiliateClick.stub(:create!, ->(*) { raise ActiveRecord::StatementInvalid, "boom" }) do
        click go_path(POT)
        assert_response :found
        assert_match %r{amazon\.com/dp/B000000001}, response.location
      end
    end
  end

  test "a redirect is not recorded as a page view" do
    with_products do
      assert_no_difference "PageView.count" do
        click go_path(POT)
      end
    end
  end

  # --- robots -----------------------------------------------------------------

  test "robots.txt disallows /go/" do
    assert_match(%r{^Disallow: /go/$}, File.read(Rails.root.join("public/robots.txt")))
  end

  # --- cards link to /go/ -----------------------------------------------------

  test "shop page buttons point at the tracked redirect and keep their rel and target" do
    with_products do
      get shop_path
      assert_select "li.shop-product a.btn-warning[href=?][target=_blank][rel~=sponsored][rel~=noopener][rel~=nofollow][referrerpolicy=same-origin]",
                    go_path(POT, from: "shop"), text: "View on Amazon"
      assert_select "li.shop-product a.btn[href=?]", go_path(KNIFE, from: "shop"), text: "Buy at rei.com"
      assert_select "li.shop-product a.btn[href=?]", go_path(KNIFE, from: "shop", store: 1), text: "Buy at x.com"
      assert_no_match(/amazon\.com\/dp\/B000000001/, css_select(".shop-product-actions").to_s)
      # noreferrer would make the browser drop the Referer on the /go/ request.
      assert_select "li.shop-product a[href^='/go/'][rel~=noreferrer]", false
    end
  end

  test "an item page button carries the item placement" do
    Item.create!(name: "pot")
    with_products do
      get item_path(Item.find_by(name: "pot"))
      assert_select "#item-shop a.btn-warning[href=?]", go_path(POT, from: "item")
    end
  end

  test "a gear guide button carries the guide placement and follows through to the tagged URL" do
    product = ShopCatalog.products.find { |p| p[:category] == "blade" && ShopCatalog.amazon_link(p) }
    get shop_guide_path("blade")
    assert_select "li.shop-product a.btn-warning[href^='/go/'][href*='from=guide']", minimum: 1
    with_tag do
      click go_path(ShopCatalog.anchor(product), from: "guide")
      assert_response :found
      assert_includes response.location, "tag=#{TAG}"
    end
  end

  # --- admin ------------------------------------------------------------------

  test "the admin page is not available to the public or to ordinary members" do
    get admin_affiliate_clicks_path
    assert_redirected_to root_path
    sign_in users(:one)
    get admin_affiliate_clicks_path
    assert_redirected_to root_path
  end

  test "an admin sees totals, top products, placements and recent clicks" do
    AffiliateClick.create!(product_anchor: POT, product_name: "Named Pot", item: "pot", store: "amazon",
                           destination_host: "www.amazon.com", placement: "home", referring_path: "/")
    2.times do
      AffiliateClick.create!(product_anchor: KNIFE, product_name: "Elsewhere Knife", item: "knife", store: "rei.com",
                             destination_host: "www.rei.com", placement: "shop", referring_path: "/shop")
    end
    AffiliateClick.create!(product_anchor: POT, product_name: "Named Pot", placement: "shop", created_at: 10.days.ago)

    sign_in users(:admin)
    get admin_affiliate_clicks_path
    assert_response :success
    assert_select "h1", "Affiliate Clicks"
    counts = css_select(".card .h4").map { |n| n.text.strip }
    assert_equal %w[3 3 4 4], counts   # 24h, 7d, 30d, all time
    assert_select "td", text: "Elsewhere Knife"
    assert_select "td", text: "Named Pot"
    assert_select "td", text: "rei.com"
    assert_select "td", text: "home"
    assert_select "td", text: "/shop"
    assert_select "nav[aria-label=Admin] a[href=?]", admin_affiliate_clicks_path
  end

  test "the admin page leaves suspected bots out of every figure and shows how many were filtered" do
    AffiliateClick.create!(product_anchor: POT, product_name: "Named Pot", store: "amazon", placement: "home", referring_path: "/")
    3.times do
      AffiliateClick.create!(product_anchor: KNIFE, product_name: "Bot Knife", store: "botstore.example",
                             placement: "botplace", suspected_bot: true)
    end
    AffiliateClick.create!(product_anchor: KNIFE, product_name: "Bot Knife", suspected_bot: true, created_at: 10.days.ago)

    sign_in users(:admin)
    get admin_affiliate_clicks_path
    assert_response :success
    assert_equal %w[1 1 1 1], css_select(".card .h4").map { |n| n.text.strip }
    assert_select "td", text: "Named Pot"
    assert_select "td", text: "Bot Knife", count: 0
    assert_select "td", text: "botplace", count: 0
    assert_select "td", text: "botstore.example", count: 0
    assert_select "p", text: /Filtered \(suspected bots\): 4 all time, 3 in the last 24 hours/
  end
end
