require "test_helper"

class AppearanceTest < ActiveSupport::TestCase
  setup do
    @location = locations(:one)
    @tapper = Survivor.create!(full_name: "Cascade Tapper")
    @stayer = Survivor.create!(full_name: "Cascade Stayer")
  end

  test "recording a continuous-season tap removes leftover later appearances" do
    season = continuous_season("Cascade XL")
    e2 = make_episode(season, 2, "Two")
    e3 = make_episode(season, 3, "Three")
    e4 = make_episode(season, 4, "Four")

    exit_row = e2.appearances.create!(survivor: @tapper)
    e2.appearances.create!(survivor: @stayer)
    later_blank = e3.appearances.create!(survivor: @tapper)
    e3.appearances.create!(survivor: @stayer)
    later_also = e4.appearances.create!(survivor: @tapper)

    exit_row.update!(result: "tap_out", days_lasted: 4)

    assert_not Appearance.exists?(later_blank.id)
    assert_not Appearance.exists?(later_also.id)
    assert Appearance.exists?(e3.appearances.find_by!(survivor: @stayer).id)
    assert_equal "tap_out", exit_row.reload.result
  end

  test "a later appearance with items is kept after an earlier tap" do
    season = continuous_season("Cascade Items XL")
    e2 = make_episode(season, 2, "Two")
    e3 = make_episode(season, 3, "Three")
    exit_row = e2.appearances.create!(survivor: @tapper)
    later = e3.appearances.create!(survivor: @tapper)
    later.appearance_items.create!(item: Item.create!(name: "Cascade knife"), source: "brought", quantity: 1)

    exit_row.update!(result: "tap_out")

    assert Appearance.exists?(later.id)
  end

  test "a later appearance with its own result is kept after an earlier tap" do
    season = continuous_season("Cascade Result XL")
    e2 = make_episode(season, 2, "Two")
    e3 = make_episode(season, 3, "Three")
    exit_row = e2.appearances.create!(survivor: @tapper)
    later = e3.appearances.create!(survivor: @tapper, result: "success")

    exit_row.update!(result: "tap_out")

    assert Appearance.exists?(later.id)
  end

  test "a tap on a non-continuous season does not remove later appearances" do
    series = Series.create!(name: "Cascade Standalone", continuous_story: false)
    season = Season.create!(series: series, number: 1, year: 2015, continuous_story: false)
    e1 = make_episode(season, 1, "One")
    e2 = make_episode(season, 2, "Two")
    exit_row = e1.appearances.create!(survivor: @tapper)
    later = e2.appearances.create!(survivor: @tapper)

    exit_row.update!(result: "tap_out")

    assert Appearance.exists?(later.id)
  end

  private

  def continuous_season(name)
    series = Series.create!(name: name, continuous_story: true)
    Season.create!(series: series, number: 1, year: 2015)
  end

  def make_episode(season, number, title)
    Episode.create!(season: season, number_in_season: number, title: title, location: @location)
  end
end
