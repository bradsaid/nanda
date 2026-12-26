require "test_helper"

# Editing episode 2 of a season whose every episode already exists copied the
# FINALE's roster (the "latest" episode) rather than episode 1's, appended
# people already on the form, and then 500'd on the unique
# (survivor_id, episode_id) index when saved.
class Admin::EpisodeCastCopyTest < ActionDispatch::IntegrationTest
  setup do
    post session_path, params: { email_address: users(:admin).email_address, password: "password" }

    @series   = Series.create!(name: "Copy Test XL", continuous_story: true)
    @season   = Season.create!(series: @series, number: 1, year: 2020)
    # The fixture, not Location.create!: a new location geocodes itself with
    # a real HTTP call in after_validation, which made this file take nearly a
    # minute and depend on an external API.
    @location = locations(:one)

    @stayer  = Survivor.create!(full_name: "Stays In")
    @tapper  = Survivor.create!(full_name: "Taps Out")
    @joiner  = Survivor.create!(full_name: "Joins Later")

    @e1 = make_episode(1, "One",   Date.new(2020, 5, 24))
    @e2 = make_episode(2, "Two",   Date.new(2020, 5, 31))
    @e3 = make_episode(3, "Three", Date.new(2020, 6, 7))

    @e1.appearances.create!(survivor: @stayer)
    @e1.appearances.create!(survivor: @tapper, result: "tap_out")
    @e2.appearances.create!(survivor: @stayer)
    @e3.appearances.create!(survivor: @stayer)
    @e3.appearances.create!(survivor: @joiner)
  end

  def make_episode(n, title, date)
    Episode.create!(season: @season, number_in_season: n, title: title, air_date: date, location: @location)
  end

  def participants_for(exclude:)
    get latest_episode_participants_admin_season_path(@season, format: :json), params: { exclude_episode_id: exclude.id }
    assert_response :success
    JSON.parse(@response.body)
  end

  test "editing episode 2 copies from episode 1, not from the finale" do
    data = participants_for(exclude: @e2)
    assert_equal @e1.id, data.dig("from_episode", "id"), "must be the immediately preceding episode"
    names = data["participants"].map { |p| p["full_name"] }
    assert_not_includes names, "Joins Later", "someone who only appears later must not be copied backwards"
  end

  test "someone who tapped out is not copied forward" do
    names = participants_for(exclude: @e2)["participants"].map { |p| p["full_name"] }
    assert_includes names, "Stays In"
    assert_not_includes names, "Taps Out"
  end

  test "lists who has exited so the form can drop them from an imported roster" do
    data = participants_for(exclude: @e3)
    exited = data["exited"]
    assert_equal [ "Taps Out" ], exited.map { |x| x["full_name"] }
    assert_equal "tap_out", exited.first["result"]
    assert_equal 1, exited.first["number_in_season"]
  end

  test "an exit on a later episode does not count, even when air dates are missing" do
    @season.episodes.update_all(air_date: nil)
    @e3.appearances.find_by(survivor: @stayer).update!(result: "success")
    data = participants_for(exclude: @e2)
    assert_includes data["participants"].map { |p| p["full_name"] }, "Stays In"
    assert_equal [ "Taps Out" ], data["exited"].map { |x| x["full_name"] }
  end

  test "editing the first episode has nothing to copy from" do
    data = participants_for(exclude: @e1)
    assert_empty data["participants"]
  end

  test "adding a new episode still copies from the latest one" do
    get latest_episode_participants_admin_season_path(@season, format: :json)
    assert_equal @e3.id, JSON.parse(@response.body).dig("from_episode", "id")
  end

  # The 500. A survivor already on the episode submitted again as a new row.
  test "saving a duplicate survivor row does not 500 and keeps one row" do
    existing = @e2.appearances.find_by(survivor: @stayer)
    assert_no_difference "Appearance.count" do
      patch admin_episode_path(@e2), params: { episode: {
        title: "Two",
        appearances_attributes: {
          "0" => { id: existing.id, survivor_id: @stayer.id },
          "1" => { survivor_id: @stayer.id }   # the copy's duplicate
        }
      } }
    end
    assert_response :redirect, "a duplicate must be absorbed, not turned into an error"
    assert_equal 1, @e2.appearances.where(survivor: @stayer).count
  end

  test "two new rows for the same survivor collapse to one" do
    assert_difference "Appearance.count", 1 do
      patch admin_episode_path(@e2), params: { episode: {
        title: "Two",
        appearances_attributes: {
          "0" => { survivor_id: @joiner.id },
          "1" => { survivor_id: @joiner.id }
        }
      } }
    end
    assert_response :redirect
  end

  test "a genuinely new survivor still saves" do
    assert_difference "Appearance.count", 1 do
      patch admin_episode_path(@e2), params: { episode: {
        title: "Two", appearances_attributes: { "0" => { survivor_id: @joiner.id } }
      } }
    end
  end

  test "edit form hides a leftover row for someone who already exited earlier" do
    leftover = @e2.appearances.create!(survivor: @tapper)
    @e2.episode_shelters.create!(shelter_type: "Lean To")
    get edit_admin_episode_path(@e2)
    assert_response :success
    assert_select "tr.participant-row select[name*='[survivor_id]'] option[selected][value=?]", @stayer.id.to_s
    assert_select "tr.participant-row select[name*='[survivor_id]'] option[selected][value=?]", @tapper.id.to_s, count: 0
    assert_select "tr.leftover-prior-exit input[name*='[id]'][value=?]", leftover.id.to_s
    assert_select "tr.leftover-prior-exit input[name*='[_destroy]'][value='1']"
    assert_select ".builder-checkboxes label", text: "Stays In"
    assert_select ".builder-checkboxes label", text: "Taps Out", count: 0
  end

  test "a later appearance with items still shows, even after an earlier exit" do
    leftover = @e2.appearances.create!(survivor: @tapper)
    leftover.appearance_items.create!(item: Item.create!(name: "Kept knife"), source: "brought", quantity: 1)
    get edit_admin_episode_path(@e2)
    assert_response :success
    assert_select "tr.participant-row select[name*='[survivor_id]'] option[selected][value=?]", @tapper.id.to_s
    assert_select "tr.leftover-prior-exit", count: 0
  end

  test "the episode where someone taps still lists them" do
    get edit_admin_episode_path(@e1)
    assert_response :success
    assert_select "tr.participant-row select[name*='[survivor_id]'] option[selected][value=?]", @tapper.id.to_s
  end

  test "saving a tap on an earlier episode removes leftover later appearances" do
    leftover_e2 = @e2.appearances.create!(survivor: @tapper)
    leftover_e3 = @e3.appearances.create!(survivor: @tapper)
    tap_row = @e1.appearances.find_by!(survivor: @tapper)

    patch admin_episode_path(@e1), params: { episode: {
      title: "One",
      appearances_attributes: {
        "0" => { id: tap_row.id, survivor_id: @tapper.id, result: "tap_out", days_lasted: 4 }
      }
    } }

    assert_redirected_to admin_episodes_path
    assert_not Appearance.exists?(leftover_e2.id)
    assert_not Appearance.exists?(leftover_e3.id)
    assert Appearance.exists?(@e2.appearances.find_by!(survivor: @stayer).id)
  end

  test "saving the later episode drops the leftover prior-exit row" do
    leftover = @e2.appearances.create!(survivor: @tapper)
    stayer_row = @e2.appearances.find_by!(survivor: @stayer)
    patch admin_episode_path(@e2), params: { episode: {
      title: "Two",
      appearances_attributes: {
        "0" => { id: leftover.id, _destroy: "1" },
        "1" => { id: stayer_row.id, survivor_id: @stayer.id }
      }
    } }
    assert_redirected_to admin_episodes_path
    assert_not Appearance.exists?(leftover.id)
    assert Appearance.exists?(stayer_row.id)
  end
end
