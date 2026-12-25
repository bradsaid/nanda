require "test_helper"
require "minitest/mock"

# Acceptance checks for the December 2026 Search Central / CWV / affiliation pass.
class SeoSearchCentralTest < ActionDispatch::IntegrationTest
  def json_ld
    css_select('script[type="application/ld+json"]').flat_map { |n| parsed = JSON.parse(n.text); parsed.is_a?(Array) ? parsed : [ parsed ] }
  end

  def schema(type) = json_ld.find { |s| s["@type"] == type }

  def assert_images_sized(path)
    get path
    follow_redirect! while response.redirect?
    assert_response :success, path
    css_select("img").each do |img|
      assert img["alt"].present?, "#{path} img missing alt: #{img['src']}"
      assert img["width"].present?, "#{path} img missing width: #{img['src']}"
      assert img["height"].present?, "#{path} img missing height: #{img['src']}"
    end
  end

  setup do
    @series = Series.create!(name: "Naked and Afraid")
    @season = Season.create!(series: @series, number: 1, year: 2013)
    @location = Location.create!(country: "Panama", region: "Darien", site: "Camp", latitude: 8.5, longitude: -78.0)
    @episode = Episode.create!(season: @season, number_in_season: 1, title: "Pilot", air_date: Date.new(2013, 6, 1),
                               location: @location, synopsis: "Two survivalists start a 21-day challenge.")
    @survivor = Survivor.create!(full_name: "Ann Pilot")
    @appearance = Appearance.create!(episode: @episode, survivor: @survivor)
    @item = Item.create!(name: "machete", item_type: "blade")
    AppearanceItem.create!(appearance: @appearance, item: @item, source: "brought")
  end

  test "FAQPage JSON-LD is gone from episode, survivor, latest season and localized guides" do
    get episode_path(@episode)
    assert_response :success
    assert_nil schema("FAQPage")
    assert_select "h2", text: /Frequently Asked Questions/

    get survivor_path(@survivor)
    assert_response :success
    assert_nil schema("FAQPage")
    assert_select "h2", text: /Frequently Asked Questions/

    get "/seasons/latest"
    assert_response :success
    assert_nil schema("FAQPage")
    assert_select "h2", text: /Quick answers/

    EpisodeGuides::PATHS.each_value do |path|
      get path
      assert_response :success, path
      assert_nil json_ld.find { |n| n["@type"] == "FAQPage" }, path
      assert_select "details summary", minimum: 1
    end
  end

  test "shop, guides, items and episode images have width, height and alt" do
    product = { item: "machete", category: "blade", product: "Test Machete", brand: "Acme", match: "confirmed",
                image: "https://m.media-amazon.com/images/I/test._AC_SL500_.jpg",
                buy: [ { store: "amazon", url: "https://www.amazon.com/dp/B000TEST", asin: "B000TEST" } ] }.with_indifferent_access
    ShopCatalog.stub(:products, [ product ].freeze) do
      ShopCatalog.stub(:for_item, [ product ]) do
        assert_images_sized(shop_path)
        assert_images_sized(items_path)
        assert_images_sized(item_path(@item))
        assert_images_sized(episode_path(@episode))
      end
    end
    ShopCatalog.guides.each { |guide| assert_images_sized(shop_guide_path(guide.slug)) }
  end

  test "item pages title-case the name in title, h1 and description" do
    get item_path(@item)
    assert_response :success
    title = css_select("head title").first.text
    assert_match(/\AMachete on Naked and Afraid/, title)
    h1 = css_select("h1").first
    assert_includes h1.text, "Machete"
    assert_select "h1 [aria-hidden=true]"
    assert_includes css_select('meta[name=description]').first["content"], "Machete"
  end

  test "forum topic h1 is only the title, even when pinned" do
    ENV["FORUM_ENABLED"] = "true"
    topic = Forum::Topic.create!(forum_category: forum_categories(:general), user: users(:one), title: "Welcome", pinned: true)
    topic.posts.create!(user: users(:one), body: "Hello forum.")
    get forum_topic_path(topic)
    assert_response :success
    assert_equal "Welcome", css_select("h1").first.text.squish
    assert_select ".badge", text: "pinned"
    posting = schema("DiscussionForumPosting")
    assert_equal "Welcome", posting["headline"]
    assert posting["author"]["name"].present?
    assert posting["datePublished"].present?
    assert posting["text"].present?
    assert posting["interactionStatistic"].present?
    assert schema("BreadcrumbList")
  ensure
    ENV["FORUM_ENABLED"] = nil
  end

  test "breadcrumbs validate on shop, guides, items, locations, survivors and forum" do
    ENV["FORUM_ENABLED"] = "true"
    {
      shop_path => "Shop",
      shop_guides_path => "Guides",
      items_path => "Items",
      locations_path => "Locations",
      survivors_path => "Survivors",
      forum_path => "Forum"
    }.each do |path, last|
      get path
      assert_response :success, path
      crumb = schema("BreadcrumbList")
      assert crumb, "#{path} missing BreadcrumbList"
      names = crumb["itemListElement"].map { |e| e["name"] }
      assert_includes names, last, "#{path} breadcrumb names: #{names.inspect}"
    end
    ShopCatalog.guides.first(1).each do |guide|
      get shop_guide_path(guide.slug)
      assert schema("BreadcrumbList"), guide.slug
      refute json_ld.any? { |s| s["@type"] == "Product" }
      refute json_ld.any? { |s| s["@type"] == "Offer" }
    end
  ensure
    ENV["FORUM_ENABLED"] = nil
  end

  test "forum profile emits ProfilePage JSON-LD" do
    ENV["FORUM_ENABLED"] = "true"
    get forum_profile_path(username: users(:one).username)
    assert_response :success
    page = schema("ProfilePage")
    assert page
    assert_equal users(:one).username, page.dig("mainEntity", "name")
    assert schema("BreadcrumbList")
  ensure
    ENV["FORUM_ENABLED"] = nil
  end

  test "affiliate buy links keep sponsored noopener nofollow" do
    get shop_path
    assert_response :success
    css_select("a[href^='/go/']").each do |a|
      rel = a["rel"].to_s
      assert_includes rel, "sponsored"
      assert_includes rel, "noopener"
      assert_includes rel, "nofollow"
    end
  end

  test "about page names the maintainer, compilation, corrections and Amazon Associates" do
    get about_path
    assert_response :success
    body = response.body
    assert_match(/Brad Said/, body)
    assert_match(/watching the episodes/, body)
    assert_match(/PSR/, body)
    assert_match(/contact form/, body)
    assert_match(/Amazon Associate/, body)
  end

  test "content pages do not carry nosnippet or noarchive" do
    [ root_path, shop_path, items_path, item_path(@item), episode_path(@episode), about_path ].each do |path|
      get path
      robots = css_select('meta[name=robots]').map { |n| n["content"].to_s }.join(" ")
      refute_match(/nosnippet|noarchive/, robots, path)
    end
  end

  test "item and guide pages lead with first-party database facts above product cards" do
    product = { item: "machete", category: "blade", product: "Test Machete", brand: "Acme", match: "confirmed",
                image: "https://m.media-amazon.com/images/I/test._AC_SL500_.jpg",
                buy: [ { store: "amazon", url: "https://www.amazon.com/dp/B000TEST", asin: "B000TEST" } ] }.with_indifferent_access
    ShopCatalog.stub(:for_item, [ product ]) do
      get item_path(@item)
      body = response.body
      facts = body.index('id="item-show-facts"')
      shop = body.index('id="item-shop"')
      assert facts, "item page missing first-party facts"
      assert shop, "item page missing shop card"
      assert_operator facts, :<, shop
      assert_select "#item-show-facts", text: /Panama/
      assert_select "#item-show-facts", text: /Ann Pilot/
      assert_select ".shop-disclosure", /Amazon Associate/
    end
  end
end
