require "test_helper"

class Admin::EpisodeFormTest < ActionDispatch::IntegrationTest
  setup do
    post session_path, params: { email_address: users(:admin).email_address, password: "password" }
    @season   = seasons(:one)
    @location = locations(:one)
    @survivor = Survivor.create!(full_name: "Swap Me")
    @episode  = Episode.create!(season: @season, number_in_season: 5, title: "Edit target",
                                location: @location, air_date: Date.new(2025, 1, 1))
    @existing = @episode.appearances.create!(survivor: @survivor, role: "solo")
  end

  def episode_fields(extra = {})
    { season_id: @season.id, number_in_season: 6, title: "Brand new", location_id: @location.id }.merge(extra)
  end

  test "replacing a survivor's row (delete old, add new) keeps the survivor on the episode" do
    patch admin_episode_path(@episode), params: { episode: {
      appearances_attributes: {
        "0" => { id: @existing.id, _destroy: "1" },
        "1" => { survivor_id: @survivor.id, role: "duo" }
      }
    } }
    assert_redirected_to admin_episodes_path

    rows = @episode.reload.appearances.where(survivor_id: @survivor.id)
    assert_equal 1, rows.count, "the survivor must still be on the episode"
    assert_equal "duo", rows.first.role, "and it should be the replacement row"
  end

  test "the delete row may come after the replacement in the submission" do
    patch admin_episode_path(@episode), params: { episode: {
      appearances_attributes: {
        "0" => { survivor_id: @survivor.id, role: "trio" },
        "1" => { id: @existing.id, _destroy: "1" }
      }
    } }
    assert_redirected_to admin_episodes_path
    assert_equal ["trio"], @episode.reload.appearances.where(survivor_id: @survivor.id).pluck(:role)
  end

  test "a new row for a survivor who is already there (and not being deleted) is still dropped" do
    patch admin_episode_path(@episode), params: { episode: {
      appearances_attributes: { "0" => { survivor_id: @survivor.id, role: "duo" } }
    } }
    assert_redirected_to admin_episodes_path
    assert_equal 1, @episode.reload.appearances.where(survivor_id: @survivor.id).count
  end

  test "creating an episode with the same survivor listed twice saves it once instead of erroring" do
    assert_difference "Episode.count", 1 do
      post admin_episodes_path, params: { episode: episode_fields(
        appearances_attributes: {
          "0" => { survivor_id: @survivor.id, role: "solo" },
          "1" => { survivor_id: @survivor.id, role: "duo" }
        }
      ) }
    end
    created = Episode.find_by!(title: "Brand new")
    assert_equal 1, created.appearances.count
  end

  test "creating an episode whose number is already used in the season re-renders instead of a 500" do
    assert_no_difference "Episode.count" do
      post admin_episodes_path, params: { episode: episode_fields(number_in_season: 5) }
    end
    assert_response :unprocessable_entity
    assert_match(/duplicates an existing record/i, response.body)
  end

  test "edit form item rows include a remove button, destroy field, and d-flex layout" do
    item = Item.create!(name: "Remove-me pot")
    appearance_item = @existing.appearance_items.create!(item: item, source: "brought", quantity: 1)
    @episode.episode_shelters.create!(shelter_type: "Lean To")

    get edit_admin_episode_path(@episode)
    assert_response :success
    assert_select ".item-entry.d-flex .remove-item-btn", minimum: 1
    assert_select ".item-entry input[name*='[appearance_items_attributes]'][name*='[id]'][value=?]",
                  appearance_item.id.to_s
    assert_select ".item-entry input[name*='[appearance_items_attributes]'][name*='[_destroy]'][value='0']"
    assert_select ".remove-participant-btn", minimum: 1
    assert_select ".remove-row-btn", minimum: 1
  end

  test "saving an existing item with _destroy removes it from the episode" do
    item = Item.create!(name: "Destroyed pot")
    appearance_item = @existing.appearance_items.create!(item: item, source: "brought", quantity: 1)

    patch admin_episode_path(@episode), params: { episode: {
      appearances_attributes: {
        "0" => {
          id: @existing.id,
          survivor_id: @survivor.id,
          appearance_items_attributes: {
            "0" => { id: appearance_item.id, item_id: item.id, source: "brought", quantity: 1, _destroy: "1" }
          }
        }
      }
    } }
    assert_redirected_to admin_episodes_path
    assert_not AppearanceItem.exists?(appearance_item.id)
  end

  test "Wickiup is a shelter type option and a saved wickiup gets its own shelter page" do
    get edit_admin_episode_path(@episode)
    assert_response :success
    assert_select "select[name*='shelter_type'] option[value='Wickiup']"

    patch admin_episode_path(@episode), params: { episode: {
      episode_shelters_attributes: { "0" => { shelter_type: "Wickiup" } }
    } }
    assert_redirected_to admin_episodes_path
    assert_equal ["Wickiup"], @episode.reload.episode_shelters.pluck(:shelter_type)

    get shelter_path(shelter_type: "wickiup")
    assert_response :success
  end
end
