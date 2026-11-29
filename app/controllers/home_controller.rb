class HomeController < ApplicationController
  include GearShelf

  # The headline numbers and per-country tallies are plain hashes of integers
  # that only move when someone edits an episode, yet were recomputed (nine
  # queries, two of them joins over every episode) on every home-page view.
  AGGREGATES_TTL = 10.minutes

  # The home page only features confirmed, photographed products that are on Amazon and not
  # out of stock or discontinued; everything else lives deeper in the site.
  HOME_MATCHES = %w[confirmed].freeze

  # How many rows the home page's "Top Countries" card shows.
  TOP_COUNTRIES = 5

  # { "Mexico" => 18, "Philippines" => 12, ... }: the `limit` countries with the most
  # challenges, highest first; countries with the same count are alphabetical (case-insensitive).
  def self.rank_countries(counts, limit: TOP_COUNTRIES)
    counts.reject { |country, _| country.blank? }
          .sort_by { |country, n| [ -n.to_i, country.to_s.downcase, country.to_s ] }
          .first(limit)
          .to_h
  end

  def index
    @counts, @top_countries, @challenges_by_country =
      Rails.cache.fetch("home/aggregates/v2", expires_in: AGGREGATES_TTL) { home_aggregates }

    @latest_episode =
      Episode
        .includes(:location, season: :series)
        .order(Arel.sql("air_date IS NULL, air_date DESC"))
        .first

    # Team-given items count once per episode (AppearanceItem.counted), not once per survivor.
    @top_items_brought = AppearanceItem.item_totals("brought").limit(5)
    @top_items_given   = AppearanceItem.item_totals("given").limit(5)

    build_home_shop_shelf

    @recent_episodes =
      Episode.includes(:location, season: :series)
             .order(Arel.sql("air_date IS NULL, air_date DESC"))
             .limit(5)

    # "Recently Active" = survivors ordered by the air date of their most
    # recent appearance. Whoever was on screen most recently leads.
    @active_survivors =
      Survivor.joins(appearances: :episode)
              .where.not(episodes: { air_date: nil })
              .where("episodes.air_date <= ?", Date.current)
              .with_attached_avatar
              .group("survivors.id")
              .order(Arel.sql("MAX(episodes.air_date) DESC, survivors.full_name ASC"))
              .limit(12)

    # 🔽 Sort Top Survivors by COLLAPSED, but also select TOTAL so the view can show both
    @top_survivors =
      Survivor
        .with_attached_avatar
        .left_joins(appearances: { episode: { season: :series } })
        .joins(appearance_exits_join)
        .select([
          "survivors.*",
          episodes_total_capped_sql("episodes_total_count"),
          collapsed_episodes_sql("episodes_collapsed_count")
        ].join(", "))
        .group("survivors.id")
        .order("episodes_collapsed_count DESC, episodes_total_count DESC, survivors.full_name ASC")
        .limit(6)
  end

  private

  # Featured gear: what was used in the latest episode when the catalog has products for
  # it; otherwise the gear survivors bring most, so the home page always has a shelf.
  def build_home_shop_shelf
    if @latest_episode
      build_gear_shelf(label: "Seen in the latest episode", episodes: [@latest_episode], max_groups: 3, limit: 2, matches: HOME_MATCHES, amazon_only: true, available_only: true, image_only: true) do |scope|
        scope.where(episodes: { id: @latest_episode.id })
      end
      @shop_heading = "Gear From the Latest Episode"
    end
    return if @shop_shelf && !@shop_shelf.empty?

    ids = Rails.cache.fetch("home/top-brought-item-ids/v1", expires_in: AGGREGATES_TTL) do
      AppearanceItem.where(source: "brought").group(:item_id).order(Arel.sql("SUM(quantity) DESC")).limit(25).pluck(:item_id)
    end
    by_id = Item.where(id: ids).index_by(&:id)
    items = ids.filter_map { |id| by_id[id] }
    @shop_shelf = ShopShelf.build(holders: items.index_with { [] }, rank: items.each_with_index.to_h { |item, i| [item, items.size - i] },
                                  max_groups: 3, limit: 2, matches: HOME_MATCHES, amazon_only: true, available_only: true, image_only: true)
    @shop_links = ShopLinks.build(@shop_shelf.products)
    @shop_heading = "Gear Survivors Bring Most"
  end

  def home_aggregates
    counts = {
      series:    Series.count,
      seasons:   Season.count,
      episodes:  Episode.count,
      survivors: Survivor.count,
      items:     Item.count,
      locations: Location.distinct.count(:country)
    }

    # Per-country challenge counts using the same continuous-story dedupe used
    # on the Locations index: one challenge per episode for standard seasons,
    # and one per (season, location) pair for continuous-story seasons/series.
    non_cont_by_country = Episode.joins(:location, season: :series)
                                 .where("COALESCE(seasons.continuous_story, false) = false AND COALESCE(series.continuous_story, false) = false")
                                 .where.not(locations: { country: [nil, ""] })
                                 .group("locations.country").count
    cont_by_country = Episode.joins(:location, season: :series)
                             .where("COALESCE(seasons.continuous_story, false) = true OR COALESCE(series.continuous_story, false) = true")
                             .where.not(locations: { country: [nil, ""] })
                             .distinct.pluck("locations.country", :season_id, :location_id)
                             .group_by(&:first).transform_values(&:size)
    challenges_by_country = non_cont_by_country.merge(cont_by_country) { |_k, a, b| a + b }

    # "Top Countries" is labelled Challenges and shows challenges_by_country, so it is ranked
    # by that same number. It used to be ranked by raw episode count, which disagreed with
    # the numbers shown (Philippines, 12, listed above Mexico, 18) whenever a country's
    # episodes collapse into fewer challenges (continuous-story seasons).
    top_countries = self.class.rank_countries(challenges_by_country, limit: TOP_COUNTRIES)

    [counts, top_countries, challenges_by_country]
  end
end
