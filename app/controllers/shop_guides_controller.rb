# Gear guides: one public landing page per catalog category ("Knives, Machetes & Blades Used
# on Naked and Afraid"), built from config/shop_products.yml.
class ShopGuidesController < ApplicationController
  def index
    @guides = ShopCatalog.guides
    @counts = ShopCatalog.products.group_by { |p| p[:category].to_s }.transform_values(&:size)
  end

  def show
    @guide = ShopCatalog.guide(params[:slug])
    return render(plain: "Guide not found", status: :not_found) unless @guide

    rank = ShopCatalog::MATCHES.each_with_index.to_h
    list = ShopCatalog.products.select { |p| p[:category].to_s == @guide.category }
    # One section per item (A to Z); strongest evidence first inside each.
    @groups = list.group_by { |p| p[:item].to_s }
                  .sort_by { |item, _| item.downcase }
                  .map { |item, ps| [item, ps.sort_by { |p| [rank.fetch(p[:match], 99), p[:product].to_s.downcase] }] }
    @products = @groups.flat_map(&:last)
    @items_by_name = Item.where("LOWER(name) IN (?)", @groups.map { |name, _| name.downcase }).index_by { |i| i.name.downcase }
    @links = ShopLinks.build(@products)
    @other_guides = ShopCatalog.guides.reject { |g| g.slug == @guide.slug }
    load_guide_database_facts
  end

  private

  # First-party usage for the items this guide covers, shown above the product cards.
  def load_guide_database_facts
    item_ids = @items_by_name.values.map(&:id)
    @guide_brought = 0
    @guide_given = 0
    @guide_episode_count = 0
    @guide_top_countries = []
    @guide_top_climates = []
    @guide_notable_survivors = []
    return if item_ids.empty?

    rows = AppearanceItem.where(item_id: item_ids)
                         .joins(appearance: [ :survivor, { episode: :location } ])
                         .includes(appearance: [ :survivor, { episode: :location } ])
    @guide_brought = rows.where(source: "brought").distinct.count("appearances.episode_id")
    @guide_given   = rows.where(source: "given").distinct.count("appearances.episode_id")
    @guide_episode_count = rows.distinct.count("appearances.episode_id")
    loaded = rows.to_a
    @guide_top_countries = loaded.map { |ai| ai.appearance&.episode&.location&.country }.compact_blank
                                 .tally.sort_by { |_, n| -n }.first(5)
    @guide_top_climates = loaded.filter_map { |ai| climate_band_for(ai.appearance&.episode&.location) }
                                .tally.sort_by { |_, n| -n }
    @guide_notable_survivors = loaded.map { |ai| ai.appearance&.survivor }.compact.uniq
                                     .sort_by { |s| s.full_name.to_s }.first(8)
  end

  def climate_band_for(location)
    lat = location&.latitude
    return nil if lat.blank?
    abs = lat.to_f.abs
    if abs < 23.5 then "Tropical"
    elsif abs < 35 then "Subtropical"
    elsif abs < 66.5 then "Temperate"
    else "Polar / subpolar"
    end
  end
end
