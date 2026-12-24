# Links on Admin → Outbound Clicks. Stored destinations are already http(s)
# URLs that leave this site; these helpers still refuse anything else so a
# bad row cannot become a javascript: or protocol-relative href.
module OutboundClicksHelper
  HOST_NAME = /\A[a-z0-9](?:[a-z0-9.-]*[a-z0-9])?\z/

  def outbound_click_http_url(url)
    value = url.to_s.strip
    return if value.blank?

    uri = URI.parse(value)
    return unless uri.is_a?(URI::HTTP) && uri.host.present?

    value
  rescue URI::InvalidURIError
    nil
  end

  def outbound_click_host_url(host)
    name = host.to_s.strip.downcase
    return if name.blank? || name.include?("..") || !name.match?(HOST_NAME)

    "https://#{name}/"
  end

  def outbound_click_internal_path(path)
    OutboundClick.sanitize_referring_path(path)
  end
end
