# app/models/appearance.rb
class Appearance < ApplicationRecord
  has_paper_trail
  belongs_to :survivor
  belongs_to :episode
  belongs_to :location, optional: true 
  has_many :appearance_items, dependent: :destroy
  has_many :items, through: :appearance_items
  accepts_nested_attributes_for :appearance_items, allow_destroy: true,
    reject_if: proc { |attrs| attrs['item_id'].blank? }

  # Convenience accessors
  has_many :brought_ais,  -> { where(source: "brought") }, class_name: "AppearanceItem"
  has_many :brought_items, through: :brought_ais, source: :item

  has_many :given_ais,   -> { where(source: "given") },  class_name: "AppearanceItem"
  has_many :given_items,  through: :given_ais,  source: :item

  enum :result, { success: "success", tap_out: "tap_out", medical_tap_out: "medical_tap_out", elimination: "elimination" }, prefix: true
  enum :role,   { duo: "duo", solo: "solo", trio: "trio", xl_team: "xl_team", frozen: "frozen" }, prefix: true

  validates :starting_psr, :ending_psr, numericality: { allow_nil: true, in: 0..10 }
  validates :days_lasted, numericality: { allow_nil: true, greater_than_or_equal_to: 0 }

  after_save :remove_later_continuous_appearances, if: -> { result.present? }

  # On a continuous season, a recorded exit means the survivor is done.
  # Drop leftover later-episode rows from the bulk import, unless that later
  # row itself records a result or items — those mean they actually appear.
  def remove_later_continuous_appearances
    return if result.blank?

    season = episode.season
    return unless season&.continuous_story_effective?
    return if episode.number_in_season.blank?

    Appearance.joins(:episode)
      .includes(:appearance_items)
      .where(survivor_id: survivor_id)
      .where(episodes: { season_id: season.id })
      .where("episodes.number_in_season > ?", episode.number_in_season)
      .find_each do |later|
        next if later.result.present?
        next if later.appearance_items.any?

        later.destroy
      end
  end
end
