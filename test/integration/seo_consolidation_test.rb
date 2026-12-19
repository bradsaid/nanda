require "test_helper"

# Search Console showed ranking split across /episodes?season_id=N vs /seasons/N,
# and across mixed-case country URLs. These pages also needed tighter titles,
# descriptions, headings, internal links and structured data.
class SeoConsolidationTest < ActionDispatch::IntegrationTest
  def title = css_select("head title").first.text
  def description = css_select('head meta[name="description"]').first["content"]
  def canonical = css_select("link[rel=canonical]").first["href"]
  def json_ld = css_select('script[type="application/ld+json"]').flat_map { |n| parsed = JSON.parse(n.text); parsed.is_a?(Array) ? parsed : [ parsed ] }

  setup do
    @series = Series.create!(name: "Naked and Afraid Shipwrecked", continuous_story: true)
    @season = Season.create!(series: @series, number: 1, year: 2026, continuous_story: true)
    @loc = Location.create!(country: "Philippines", site: "Lost Coast", latitude: 10.0, longitude: 125.0)
    @survivor = Survivor.create!(full_name: "Casey Castaway")
    @episode = Episode.create!(season: @season, number_in_season: 1, title: "Adrift", air_date: Date.new(2026, 8, 2), location: @loc, scheduled_days: 35)
    Appearance.create!(episode: @episode, survivor: @survivor, ending_psr: 8.4, days_lasted: 35)
  end

  test "/episodes?season_id=N 301s to /seasons/N and drops unused sort and page params" do
    get "/episodes", params: { season_id: @season.id, sort: "newest", page: 3, utm_source: "gsc" }
    assert_response :moved_permanently
    assert_redirected_to season_path(@season)
  end

  test "series_id plus season number 301s to the same season page" do
    get "/episodes", params: { series_id: @series.id, season: @season.number }
    assert_response :moved_permanently
    assert_redirected_to season_path(@season)
  end

  test "season search stays on /episodes, is noindex, and canonicalises to the season page" do
    get "/episodes", params: { season_id: @season.id, q: "Adrift" }
    assert_response :success
    assert_select "meta[name=robots][content=?]", "noindex, follow"
    assert_equal "http://www.example.com#{season_path(@season)}", canonical
  end

  test "location-filtered /episodes keeps a clean canonical and does not redirect" do
    get "/episodes", params: { location_id: @loc.id, sort: "newest" }
    assert_response :success
    assert_equal "http://www.example.com/episodes?location_id=#{@loc.id}", canonical
  end

  test "/episodes overview links View all and the season heading to /seasons/:id" do
    4.times do |i|
      Episode.create!(season: @season, number_in_season: i + 2, title: "Later #{i}", air_date: Date.new(2026, 8, 9) + i, location: @loc)
    end
    get episodes_path
    assert_response :success
    assert_select "h1", text: "Naked and Afraid Episode Guide: All Seasons & Spin-Offs"
    assert_select "a[href=?]", season_path(@season), text: /View all/
    assert_select "a[href=?]", season_path(@season), text: /Shipwrecked/
    assert_select "a[href*='season_id=']", 0
    assert json_ld.any? { |s| s["@type"] == "BreadcrumbList" }
    assert_equal "Naked and Afraid Episode Guide: All Seasons & Spin-Offs", title
    assert_operator description.length, :<=, 160
    assert_match(/episode guide/i, description)
  end

  test "/seasons has a seasons-and-spin-offs title, data-driven description, heading and breadcrumbs" do
    get seasons_path
    assert_response :success
    assert_equal "Naked and Afraid Seasons: All Seasons & Spin-Offs", title
    assert_operator title.length, :<=, 60
    assert_operator description.length, :<=, 160
    assert_match(/spin-off/, description)
    assert_select "h1", text: "Naked and Afraid Seasons"
    assert_select "a[href=?]", episodes_path
    list = json_ld.find { |s| s["@type"] == "ItemList" }
    assert_equal Season.count, list["numberOfItems"]
    crumb = json_ld.find { |s| s["@type"] == "BreadcrumbList" }
    assert_equal "Seasons", crumb["itemListElement"].last["name"]
  end

  test "season pages use episode-guide titles, descriptions, cross-links and TVSeason cast" do
    get season_path(@season)
    assert_response :success
    assert_equal "Naked and Afraid Shipwrecked Season 1: Episode Guide & Cast", title
    assert_operator title.length, :<=, 60
    assert_operator description.length, :<=, 160
    assert_match(/episode guide/i, description)
    assert_select "a[href=?]", seasons_path
    assert_select "a[href=?]", episodes_path
    assert_select "a[href=?]", survivor_path(@survivor)
    season_ld = json_ld.find { |s| s["@type"] == "TVSeason" }
    assert_equal "Naked and Afraid Shipwrecked", season_ld.dig("partOfSeries", "name")
    assert_includes Array(season_ld["actor"]).map { |a| a["name"] }, "Casey Castaway"
    assert json_ld.any? { |s| s["@type"] == "BreadcrumbList" }
  end

  test "survivor pages put challenge counts in the title and stats in the description" do
    get survivor_path(@survivor)
    assert_response :success
    assert_equal "Casey Castaway: 1 Naked and Afraid Challenge", title
    assert_operator title.length, :<=, 60
    assert_includes description, "Casey Castaway appeared in 1 episode across 1 challenge"
    assert_includes description, "Highest PSR 8.4"
    assert_includes description, "Lasted 35 days"
    assert_operator description.length, :<=, 160
    assert_select "h1", text: "Casey Castaway"
    assert_select "a[href=?]", season_path(@season)
    person = json_ld.find { |s| s["@type"] == "Person" }
    assert_equal "Casey Castaway", person["name"]
    assert json_ld.any? { |s| s["@type"] == "BreadcrumbList" }
  end

  test "Australia case variants 301 to the lowercase country slug" do
    Location.create!(country: "Australia", site: "Outback", latitude: -25.0, longitude: 133.0)
    get "/episodes/by_country/Australia"
    assert_response :moved_permanently
    assert_redirected_to "/episodes/by_country/australia"
    get "/episodes/by_country/australia"
    assert_equal "http://www.example.com/episodes/by_country/australia", canonical
  end
end
