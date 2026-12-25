class ItemsController < ApplicationController
  include GearShelf
  include SlugRedirects

  # Cache TTL for expensive aggregations on the index page. Data only changes
  # when someone edits an episode's items in admin, so 15 min is safe.
  INDEX_CACHE_TTL = 15.minutes

  def index
    @q       = params[:q].to_s.strip.first(100)
    @country = params[:country].presence
    # "Both" (the default) is no filter at all, so the handful of rows with
    # other sources (found/earned/foraged) still show up rather than being
    # silently dropped by a brought-OR-given clause.
    @source  = params[:source].to_s.presence_in(%w[brought given])
    @limit   = (params[:limit].presence || 20).to_i.clamp(1, 200)

    @countries = Location.where.not(country: [nil, ""]).distinct.order(:country).pluck(:country)

    # Cache key varies by filter params + latest write timestamp on the
    # underlying data. Any edit to items/appearance_items busts the cache.
    #
    # Row counts are part of the version because MAX(updated_at) cannot see a
    # deletion: remove the newest-touched item and the max stays put, so the
    # page served the deleted rows for up to INDEX_CACHE_TTL.
    data_version = [
      Item.maximum(:updated_at)&.to_i,
      AppearanceItem.maximum(:updated_at)&.to_i,
      Item.count,
      AppearanceItem.count
    ].join("-")
    # Hashed so a long or odd search string cannot make an unbounded key.
    cache_key_base = "items#index/" +
      Digest::SHA256.hexdigest([@q, @country, @source, @limit, data_version].join("/"))[0, 32]

    # Base (used for your other lists)
    ai = AppearanceItem.joins(:item, appearance: { episode: [:location, { season: :series }] })
    ai = ai.where("items.name ILIKE ?", "%#{ActiveRecord::Base.sanitize_sql_like(@q)}%") if @q.present?
    ai = ai.where(locations: { country: @country }) if @country.present?
    ai = ai.where(appearance_items: { source: @source }) if @source.present?

    # ===== Top lists =====
    # AppearanceItem.item_totals sums quantities with team-given items counted
    # once per episode (see AppearanceItem.counted); brought rows are unchanged.
    top_brought_scope = AppearanceItem.item_totals("brought")
    top_given_scope   = AppearanceItem.item_totals("given")
    if @country.present?
      top_brought_scope = top_brought_scope.joins(appearance: { episode: :location })
                                           .where(locations: { country: @country })
      top_given_scope   = top_given_scope.joins(appearance: { episode: :location })
                                         .where(locations: { country: @country })
    end

    @top_brought = Rails.cache.fetch("#{cache_key_base}/top_brought", expires_in: INDEX_CACHE_TTL) do
      top_brought_scope.to_a
    end

    @top_given = Rails.cache.fetch("#{cache_key_base}/top_given", expires_in: INDEX_CACHE_TTL) do
      top_given_scope.to_a
    end

    # ===== Given in episodes (unique & adjusted) =====
    @given_in_episodes = Rails.cache.fetch("#{cache_key_base}/given_in_episodes", expires_in: INDEX_CACHE_TTL) do
      ai
        .select("items.id, items.name, #{per_episode_presence_sql('total')}")
        .group("items.id, items.name")
        .order("total DESC")
        .limit(@limit)
        .to_a
    end

    @given_in_episodes_adj = Rails.cache.fetch("#{cache_key_base}/given_in_episodes_adj", expires_in: INDEX_CACHE_TTL) do
      ai
        .select("items.id, items.name, #{collapsed_episode_presence_sql('total_adj')}")
        .group("items.id, items.name")
        .order("total_adj DESC")
        .limit(@limit)
        .to_a
    end

    # ===== Rarest (existing logic preserved) =====
    @rarest = Rails.cache.fetch("#{cache_key_base}/rarest", expires_in: INDEX_CACHE_TTL) do
      ai
        .select([
          "items.id, items.name",
          adjusted_presence_sql(total_alias: "total"),
          adjusted_presence_for_source_sql("brought", total_alias: "brought_total"),
          adjusted_presence_for_source_sql("given",   total_alias: "given_total")
        ].join(", "))
        .group("items.id, items.name")
        .having("#{adjusted_presence_expr} > 0")
        .order("total ASC, items.name ASC")
        .limit(@limit)
        .to_a
    end

    # ===== Items per country (unique per episode) and adjusted =====
    @items_by_country = Rails.cache.fetch("#{cache_key_base}/items_by_country", expires_in: INDEX_CACHE_TTL) do
      ai
        .select([
          "locations.country AS country",
          "items.id   AS item_id",
          "items.name AS item_name",
          per_episode_presence_sql("total")
        ].join(", "))
        .group("locations.country, items.id, items.name")
        .order("locations.country ASC, total DESC")
        .to_a
        .group_by(&:country)
        .transform_values { |arr| arr.first(10) }
    end

    @items_by_country_adj = Rails.cache.fetch("#{cache_key_base}/items_by_country_adj", expires_in: INDEX_CACHE_TTL) do
      ai
        .select([
          "locations.country AS country",
          "items.id   AS item_id",
          "items.name AS item_name",
          collapsed_episode_presence_sql("total_adj")
        ].join(", "))
        .group("locations.country, items.id, items.name")
        .order("locations.country ASC, total_adj DESC")
        .to_a
        .group_by(&:country)
        .transform_values { |arr| arr.first(10) }
    end

    @items_by_type = Rails.cache.fetch("#{cache_key_base}/items_by_type", expires_in: INDEX_CACHE_TTL) do
      if @country.present? || @source.present?
        join = @country.present? ? { appearance_items: { appearance: { episode: :location } } } : :appearance_items
        rel  = Item.where.not(item_type: [nil, ""]).joins(join)
        rel  = rel.where(locations: { country: @country })       if @country.present?
        rel  = rel.where(appearance_items: { source: @source })  if @source.present?
        rel.group(:item_type)
           .order(Arel.sql("COUNT(DISTINCT items.id) DESC"))
           .distinct
           .count("items.id")
      else
        Item.where.not(item_type: [nil, ""])
            .group(:item_type)
            .order(Arel.sql("COUNT(*) DESC"))
            .count
      end
    end

    # ===== Search results: episode-level detail (not cached — search-specific) =====
    if @q.present?
      @search_results = ai
        .joins(appearance: [:survivor])
        .includes(:item, appearance: [:survivor, { episode: [:location, { season: :series }] }])
        .order("episodes.air_date DESC NULLS LAST, survivors.full_name")
    end

    # Shop cards: for a search, the matching items' products; otherwise the most-brought
    # items that have products, so the index doubles as a "what can I buy" page.
    if @q.present?
      candidates = Item.where("name ILIKE ?", "%#{ActiveRecord::Base.sanitize_sql_like(@q)}%").limit(30).to_a
      rank = nil
    else
      ids = @top_brought.first(25).map(&:id)
      by_id = Item.where(id: ids).index_by(&:id)
      candidates = ids.filter_map { |id| by_id[id] }
      rank = candidates.each_with_index.to_h { |item, i| [item, candidates.size - i] }
    end
    # Promoted cards: confirmed products with photos only (full catalog lives on /shop).
    @shop_shelf = ShopShelf.build(holders: candidates.index_with { [] }, rank: rank,
                                  max_groups: @q.present? ? 6 : 4, limit: @q.present? ? 3 : 2,
                                  matches: %w[confirmed], image_only: true)
    @shop_links = ShopLinks.build(@shop_shelf.products)
  end

  def show
    # By slug, by an old slug (history) or by numeric id; the last two 301 to the slug URL.
    @item = find_by_slug_or_id(Item, params[:id])
    return if redirect_to_current_slug(@item)
    @country = params[:country].presence

    # Base scope with all joins needed (series join required for adjusted logic)
    scope = @item.appearance_items
                .joins(appearance: [{ episode: [:location, { season: :series }] }, :survivor])
                .includes(appearance: [:survivor, episode: [{ season: :series }, :location]])

    scope = scope.where(locations: { country: @country }) if @country.present?

    # Split by source
    @brought_ai = scope.where(source: "brought")
                       .order("episodes.air_date NULLS LAST, survivors.full_name")
    @given_ai   = scope.where(source: "given")
                       .order("episodes.air_date NULLS LAST, survivors.full_name")

    @given_episode_ids   = @given_ai.reorder(nil).distinct.pluck("appearances.episode_id")
    @brought_episode_ids = @brought_ai.reorder(nil).distinct.pluck("appearances.episode_id")

    # ---------- Challenges (a continuous-story season counts as ONE challenge) ----------
    # Same rule as the locations pages: one key per normal episode, one key per
    # continuous season (not per series, which would lump unrelated seasons).
    @given_keys   = challenge_keys(@given_ai)
    @brought_keys = challenge_keys(@brought_ai)
    @brought_challenges = @brought_keys.size
    @given_challenges   = @given_keys.size
    # Same bar as the home / items shelves: confirmed + photographed.
    @shop_products = ShopCatalog.for_item(@item.name).select { |p| p[:match] == "confirmed" && ShopCatalog.imaged?(p) }
    @shop_links    = ShopLinks.build(@shop_products) if @shop_products.any?

    # ---------- By country (adjusted totals) ----------
    # .counted: one team-given item is one item, however many survivors' rows record it.
    @by_country = @item.appearance_items
                      .counted
                      .joins(appearance: { episode: [:location, { season: :series }] })
                      .select("locations.country AS country, #{adjusted_total_sql}")
                      .group("locations.country")
                      .order("total DESC")

    usage = Array(@given_ai) + Array(@brought_ai)
    @top_countries = usage.map { |ai| ai.appearance&.episode&.location&.country }.compact_blank
                          .tally.sort_by { |_, n| -n }.first(5)
    @top_climates = usage.filter_map { |ai| climate_band(ai.appearance&.episode&.location) }
                         .tally.sort_by { |_, n| -n }
    @notable_survivors = usage.map { |ai| ai.appearance&.survivor }.compact.uniq
                              .sort_by { |s| s.full_name.to_s }.first(8)
  end

  def type
    # /items/types/fire-starting-tool; the old /items/types/fire%20starting%20tool 301s to it.
    match = resolve_name_slug!(:item_type, params[:item_type]) { |slug| type_items_path(item_type: slug) } or return
    @item_type = match.name
    @country   = params[:country].presence

    # ✅ Correct join syntax (array under :appearance)
    ai = AppearanceItem
          .joins(:item, appearance: [{ episode: [:location, { season: :series }] }, :survivor])
          .where(items: { item_type: @item_type })

    ai = ai.where(locations: { country: @country }) if @country

    @given_ai   = ai.where(source: "given").includes(appearance: [:episode, :survivor])
    @brought_ai = ai.where(source: "brought").includes(appearance: [:episode, :survivor])

    @given_episode_ids   = @given_ai.select("DISTINCT appearances.episode_id").pluck("appearances.episode_id")
    @brought_episode_ids = @brought_ai.select("DISTINCT appearances.episode_id").pluck("appearances.episode_id")

    @by_country = ai
      .select("locations.country AS country, COUNT(DISTINCT appearances.episode_id) AS total")
      .group("locations.country")
      .order("total DESC")

    @items_in_type = Item.where(item_type: @item_type).order(:name)
    @items_in_type_count = @items_in_type.size

    # Shop cards for this type's gear (within the chosen country, if any), busiest first.
    build_gear_shelf(label: "Seen in #{@country || 'the show'}", max_groups: 8, limit: 3) do |scope|
      scope = scope.where(items: { item_type: @item_type })
      @country ? scope.where(locations: { country: @country }) : scope
    end
  end

  private

  def climate_band(location)
    lat = location&.latitude
    return nil if lat.blank?
    abs = lat.to_f.abs
    if abs < 23.5 then "Tropical"
    elsif abs < 35 then "Subtropical"
    elsif abs < 66.5 then "Temperate"
    else "Polar / subpolar"
    end
  end

  # Distinct challenge keys for a set of appearance_items. Normal episodes are
  # one challenge each; every episode of a continuous-story season (or series)
  # collapses into a single "season-<id>" challenge. Several survivors bringing
  # the same item in one challenge still count once.
  def challenge_keys(appearance_items)
    appearance_items.map do |ai|
      ep     = ai.appearance.episode
      season = ep.season
      continuous = !!(season&.continuous_story || season&.series&.continuous_story)
      continuous ? "season-#{season.id}" : "episode-#{ep.id}"
    end.uniq
  end

  # For brought items:
  # - Count per survivor (appearance) within each episode.
  # - Collapse across continuous story by counting once per series instead of per episode
  #   when seasons.continuous_story OR series.continuous_story.
  # Emits DISTINCT rows of (grp_key, item_id, appearance_id).
  def brought_subquery(country, q)
    key_sql = <<~SQL.squish
      CASE
        WHEN COALESCE(seasons.continuous_story, FALSE) OR COALESCE(series.continuous_story, FALSE)
          THEN series.id::text
        ELSE episodes.id::text
      END
    SQL

    rel = AppearanceItem
            .where(source: "brought")
            .joins(:item, appearance: { episode: [:location, { season: :series }] })

    rel = rel.where("items.name ILIKE ?", "%#{ActiveRecord::Base.sanitize_sql_like(q)}%") if q.present?
    rel = rel.where(locations: { country: country }) if country.present?

    rel.select("DISTINCT (#{key_sql}) AS grp_key, appearance_items.item_id, appearance_items.appearance_id")
  end

  # For given items:
  # - Shared, so count once per episode.
  # - Collapse across continuous story by counting once per series instead of per episode
  #   when seasons.continuous_story OR series.continuous_story.
  # Emits DISTINCT rows of (grp_key, item_id).
  def given_subquery(country, q)
    key_sql = <<~SQL.squish
      CASE
        WHEN COALESCE(seasons.continuous_story, FALSE) OR COALESCE(series.continuous_story, FALSE)
          THEN series.id::text
        ELSE episodes.id::text
      END
    SQL

    rel = AppearanceItem
            .where(source: "given")
            .joins(:item, appearance: { episode: [:location, { season: :series }] })

    rel = rel.where("items.name ILIKE ?", "%#{ActiveRecord::Base.sanitize_sql_like(q)}%") if q.present?
    rel = rel.where(locations: { country: country }) if country.present?

    rel.select("DISTINCT (#{key_sql}) AS grp_key, appearance_items.item_id")
  end
end
