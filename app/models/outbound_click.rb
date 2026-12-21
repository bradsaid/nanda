require "uri"

# One click on a link that leaves this site, recorded by OutboundClicksController.
# Anonymous by design: destination, the page it was clicked from, the link text,
# a mobile flag, and the time. Shop buy buttons go through /go/; those hops are
# resolved to the catalog's own buy URL so Amazon/shop still show up here.
class OutboundClick < ApplicationRecord
  SELF_HOSTS = %w[nakedandafraidfan.com].freeze
  GO_PATH    = %r{\A/go/([a-z0-9-]+)\z}

  scope :since, ->(time) { where(created_at: time..) }

  def self.top_hosts(limit = 25)
    group(:destination_host).order(Arel.sql("COUNT(*) DESC"), :destination_host).limit(limit).count
  end

  def self.top_referring_paths(limit = 25)
    where.not(referring_path: [ nil, "" ])
      .group(:referring_path)
      .order(Arel.sql("COUNT(*) DESC"), :referring_path)
      .limit(limit)
      .count
  end

  # Absolute http(s) URL that leaves this site, or nil when the href stays here
  # (relative paths, our own hosts, mailto:, junk). /go/:slug is resolved to the
  # catalog buy URL. request_host covers localhost and the test host.
  def self.outbound_destination(raw, request_host: nil)
    uri = parse_http_uri(raw)
    return unless uri

    if own_host?(uri.host, request_host)
      return resolve_go(uri)
    end

    uri
  end

  def self.sanitize_referring_path(raw)
    path = raw.to_s.strip
    return if path.blank?
    return unless path.start_with?("/") && !path.start_with?("//")
    path.split("?", 2).first.to_s.split("#", 2).first.to_s.truncate(200).presence
  end

  def self.stored_url(uri)
    url = "#{uri.scheme}://#{uri.host}#{uri.path}"
    url += "?#{uri.query}" if uri.query.present?
    url.truncate(500)
  end

  def self.own_host?(host, request_host = nil)
    h = strip_www(host)
    return false if h.blank?
    return true if SELF_HOSTS.include?(h)
    request_host.present? && h == strip_www(request_host)
  end

  def self.strip_www(host) = host.to_s.downcase.sub(/\Awww\./, "")

  def self.parse_http_uri(raw)
    value = raw.to_s.strip.gsub(/[\u0000-\u001F\u007F]/, "")
    return if value.blank?
    value = "https:#{value}" if value.start_with?("//")

    uri = URI.parse(value)
    if uri.host.blank?
      return unless value.start_with?("/") && !value.start_with?("//")
      # Relative path: only /go/ is outbound. Fake a host so later checks work;
      # resolve_go only looks at path and query.
      uri = URI.parse("https://www.nakedandafraidfan.com#{value}")
    end
    return unless uri.is_a?(URI::HTTP) && uri.host.present?
    uri
  rescue URI::InvalidURIError
    nil
  end
  private_class_method :parse_http_uri

  def self.resolve_go(uri)
    slug = uri.path.to_s[GO_PATH, 1]
    return unless slug

    product = ShopCatalog.products.find { |p| ShopCatalog.anchor(p) == slug }
    return unless product

    links = ShopCatalog.buy_links(product)
    store = Rack::Utils.parse_query(uri.query.to_s)["store"].to_s
    index = store.match?(/\A\d+\z/) ? store.to_i : 0
    link  = links[index]
    url   = link && ShopCatalog.buy_url(link)
    dest  = parse_http_uri(url)
    dest if dest && !own_host?(dest.host)
  end
  private_class_method :resolve_go
end
