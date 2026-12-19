require "test_helper"

# /episodes?q= filters the public listing by title, synopsis, cast, or location.
# It stands alone (a flat, paged list) and combines with the location and season filters.
class EpisodesSearchTest < ActionDispatch::IntegrationTest
  setup do
    @series = Series.create!(name: "Search Series")
    @s1     = Season.create!(series: @series, number: 1, year: 2020)
    @s2     = Season.create!(series: @series, number: 2, year: 2021)
    @peru   = Location.create!(country: "Peru", site: "Search Jungle", latitude: -9.1, longitude: -75.0)
    @chile  = Location.create!(country: "Chile", site: "Search Desert", latitude: -33.4, longitude: -70.6)
    @belize = Location.create!(country: "Belize", site: "Coastal Camp", latitude: 17.2, longitude: -88.7)
    @zebra  = Episode.create!(season: @s1, location: @peru,  title: "Zebra Crossing", number_in_season: 1, air_date: Date.new(2020, 3, 1))
    @other  = Episode.create!(season: @s1, location: @peru,  title: "Other Title",    number_in_season: 2, air_date: Date.new(2020, 3, 8))
    @plains = Episode.create!(season: @s2, location: @chile, title: "Zebra Plains",   number_in_season: 1, air_date: Date.new(2021, 4, 1))
    @pct    = Episode.create!(season: @s2, location: @chile, title: "100% Rain",      number_in_season: 2, air_date: Date.new(2021, 4, 8))
    @shore  = Episode.create!(season: @s2, location: @chile, title: "North_Shore",    number_in_season: 3, air_date: Date.new(2021, 4, 15))
    @bite   = Episode.create!(season: @s2, location: @belize, title: "Quiet Camp", number_in_season: 4,
                              air_date: Date.new(2021, 4, 22),
                              synopsis: "A survivor takes a snake bite on day three and calls for medical.")
    @anastasia = Survivor.create!(full_name: "Anastasia Searcher", aliases: ["Stasia"])
    Appearance.create!(episode: @other, survivor: @anastasia)
  end

  def episode_hrefs
    css_select("a[href^='/episodes/']").map { |a| a["href"] }.grep(%r{\A/episodes/[^/]+\z}).uniq
  end

  test "the overview has a search box and is unchanged without a query" do
    get episodes_path
    assert_response :success
    assert_select "form[role=search] input[name=q][placeholder=?]", "Search episodes…"
    assert_select "select#season-jump"
    assert_select "meta[name=robots][content='noindex, follow']", false
  end

  test "search matches episode titles case-insensitively and partially" do
    get episodes_path(q: "  ZEBRA  ")
    assert_response :success
    assert_includes episode_hrefs, episode_path(@zebra)
    assert_includes episode_hrefs, episode_path(@plains)
    assert_not_includes episode_hrefs, episode_path(@other)
    assert_select "h1", text: "Episodes"
    assert_match(/Episodes matching/, response.body)
    assert_select "meta[name=robots][content=?]", "noindex, follow"
    assert_equal "http://www.example.com/episodes", css_select("link[rel=canonical]").first["href"]
    assert_select "a[href=?]", episodes_path(anchor: "episode-results"), text: "Reset"
    assert_select "select#season-jump", false
  end

  test "search matches survivor names on the episode" do
    get episodes_path(q: "Anastasia")
    assert_response :success
    assert_includes episode_hrefs, episode_path(@other)
    assert_not_includes episode_hrefs, episode_path(@zebra)
  end

  test "search matches survivor aliases on the episode" do
    get episodes_path(q: "Stasia")
    assert_response :success
    assert_includes episode_hrefs, episode_path(@other)
    assert_not_includes episode_hrefs, episode_path(@zebra)
  end

  test "search matches synopsis text" do
    get episodes_path(q: "snake bite")
    assert_response :success
    assert_includes episode_hrefs, episode_path(@bite)
    assert_not_includes episode_hrefs, episode_path(@zebra)
  end

  test "search matches location country" do
    get episodes_path(q: "Belize")
    assert_response :success
    assert_includes episode_hrefs, episode_path(@bite)
    assert_not_includes episode_hrefs, episode_path(@zebra)
    assert_not_includes episode_hrefs, episode_path(@plains)
  end

  test "a blank query is the season overview" do
    get episodes_path(q: "   ")
    assert_response :success
    assert_select "select#season-jump"
  end

  test "search combines with the season filter" do
    get episodes_path(season_id: @s1.id, q: "zebra")
    assert_response :success
    assert_includes episode_hrefs, episode_path(@zebra)
    assert_not_includes episode_hrefs, episode_path(@plains)
    assert_not_includes episode_hrefs, episode_path(@other)
    assert_select "input[name=season_id][value=?]", @s1.id.to_s
    assert_select "a[href=?]", season_path(@s1), text: "Reset"
    assert_equal "http://www.example.com#{season_path(@s1)}", css_select("link[rel=canonical]").first["href"]
  end

  test "search combines with series and season number" do
    get episodes_path(series_id: @series.id, season: @s1.number, q: "zebra")
    assert_response :success
    assert_includes episode_hrefs, episode_path(@zebra)
    assert_not_includes episode_hrefs, episode_path(@plains)
  end

  test "search combines with the location filter" do
    get episodes_path(location_id: @chile.id, q: "zebra")
    assert_response :success
    assert_includes episode_hrefs, episode_path(@plains)
    assert_not_includes episode_hrefs, episode_path(@zebra)
    assert_select "input[name=location_id][value=?]", @chile.id.to_s
  end

  test "season filter still applies when the match is via synopsis or cast" do
    get episodes_path(season_id: @s1.id, q: "Anastasia")
    assert_response :success
    assert_includes episode_hrefs, episode_path(@other)
    assert_not_includes episode_hrefs, episode_path(@bite)

    get episodes_path(season_id: @s1.id, q: "snake bite")
    assert_response :success
    assert_empty episode_hrefs.grep(%r{/episodes/})
  end

  test "like wildcards in the query are matched literally" do
    get episodes_path(q: "%")
    assert_response :success
    assert_includes episode_hrefs, episode_path(@pct)
    assert_not_includes episode_hrefs, episode_path(@other)
    assert_not_includes episode_hrefs, episode_path(@zebra)

    get episodes_path(q: "_")
    assert_response :success
    assert_includes episode_hrefs, episode_path(@shore)
    assert_not_includes episode_hrefs, episode_path(@other)
  end

  test "a search with no matches is a 200 and says so" do
    get episodes_path(q: "zzzz-no-such-episode")
    assert_response :success
    assert_match(/No episodes match "zzzz-no-such-episode"/, response.body)
    assert_empty episode_hrefs.grep(%r{/episodes/})
    assert_select "ul.pagination", false
  end

  test "search results paginate and keep q in the page links" do
    per = EpisodesController::SEARCH_PER_PAGE
    season = Season.create!(series: @series, number: 9, year: 2030)
    loc = Location.create!(country: "Searchland", site: "Search Camp", latitude: 1.0, longitude: 2.0)
    (per + 1).times do |i|
      Episode.create!(season: season, location: loc, title: format("Pagedhunt %02d", i + 1),
                      number_in_season: i + 1, air_date: Date.new(2030, 1, 1) + i)
    end

    get episodes_path(q: "Pagedhunt")
    assert_response :success
    assert_equal per, css_select("#episode-results a").map(&:text).grep(/\APagedhunt /).size
    assert_select "a.page-link[rel=next][href*='q=Pagedhunt']"

    get episodes_path(q: "Pagedhunt", page: 2)
    assert_response :success
    assert_equal ["Pagedhunt 25"], css_select("#episode-results a").map(&:text).grep(/\APagedhunt /).map { |t| t.sub(/ #\d+\z/, "") }

    get episodes_path(q: "Pagedhunt", page: 3)
    assert_response :not_found
  end

  test "a bad page value on a search redirects and keeps the query" do
    get "/episodes", params: { q: "zebra", page: "abc" }
    assert_response :moved_permanently
    assert_redirected_to "http://www.example.com/episodes?q=zebra"
  end
end
