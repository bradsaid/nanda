require "test_helper"

class EpisodeMatchingTest < ActiveSupport::TestCase
  setup do
    @series = Series.create!(name: "Matching Series")
    @season = Season.create!(series: @series, number: 1, year: 2022)
    @loc_a  = Location.create!(country: "Colombia", region: "Amazon", site: "River Bend", latitude: 1.0, longitude: -70.0)
    @loc_b  = Location.create!(country: "South Africa", region: "Kruger", site: "Bush Camp", latitude: -24.0, longitude: 31.0)
    @by_title = Episode.create!(season: @season, location: @loc_a, title: "Crocodile Crossing", number_in_season: 1)
    @by_syn   = Episode.create!(season: @season, location: @loc_a, title: "Quiet Night", number_in_season: 2,
                                synopsis: "<p>A badger raid ruins the shelter before dawn.</p>")
    @by_cast  = Episode.create!(season: @season, location: @loc_b, title: "Dust and Heat", number_in_season: 3)
    @plain    = Episode.create!(season: @season, location: @loc_b, title: "Nothing Special", number_in_season: 4)
    @survivor = Survivor.create!(full_name: "Jordan Matcher", aliases: ["Jordy"])
    Appearance.create!(episode: @by_cast, survivor: @survivor)
  end

  test "matching finds by title, synopsis, survivor name, alias, and location fields" do
    assert_includes Episode.matching("crocodile"), @by_title
    assert_includes Episode.matching("badger raid"), @by_syn
    assert_includes Episode.matching("Jordan"), @by_cast
    assert_includes Episode.matching("Jordy"), @by_cast
    assert_includes Episode.matching("Colombia"), @by_title
    assert_includes Episode.matching("River Bend"), @by_title
    assert_includes Episode.matching("Kruger"), @by_cast
  end

  test "matching does not return unrelated episodes" do
    assert_not_includes Episode.matching("crocodile"), @plain
    assert_not_includes Episode.matching("badger"), @plain
    assert_not_includes Episode.matching("Jordan"), @plain
    assert_empty Episode.matching("zzzz-no-match")
  end

  test "matching escapes LIKE wildcards" do
    pct = Episode.create!(season: @season, location: @loc_a, title: "100% Humidity", number_in_season: 5)
    underscore = Episode.create!(season: @season, location: @loc_a, title: "North_Edge", number_in_season: 6)
    assert_includes Episode.matching("%"), pct
    assert_not_includes Episode.matching("%"), @plain
    assert_includes Episode.matching("_"), underscore
    assert_not_includes Episode.matching("_"), @plain
  end

  test "order_matching_relevance puts title hits first" do
    titled = Episode.create!(season: @season, location: @loc_a, title: "Badger Encounter", number_in_season: 7)
    ordered = Episode.matching("badger").order_matching_relevance("badger").to_a
    assert_equal titled, ordered.first
    assert_includes ordered, @by_syn
  end
end
