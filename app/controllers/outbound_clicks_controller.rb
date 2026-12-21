require "openssl"
require "uri"

# POST /outbound_click — fire-and-forget beacon from outbound_clicks.js.
# Always 204: a tracking failure must never interrupt the click.
class OutboundClicksController < ApplicationController
  skip_forgery_protection only: :create
  skip_after_action :record_page_view

  RATE_LIMIT  = 60
  RATE_WINDOW = 60

  def create
    record_click
    head :no_content
  end

  private

  def record_click
    return if known_bot?
    return if request.user_agent.blank?
    return if rate_limited?

    dest = OutboundClick.outbound_destination(params[:destination_url], request_host: request.host)
    return unless dest

    referring_path = OutboundClick.sanitize_referring_path(params[:referring_path])
    referring_path ||= path_from_referer
    return if referring_path.to_s.start_with?("/admin")

    OutboundClick.create!(
      destination_url:  OutboundClick.stored_url(dest),
      destination_host: dest.host.to_s.downcase.truncate(100),
      destination_path: dest.path.to_s.truncate(200).presence,
      referring_path:   referring_path,
      link_text:        params[:link_text].to_s.squish.truncate(200).presence,
      is_mobile:        UserAgent.parse(request.user_agent.to_s).mobile?
    )
  rescue StandardError => e
    Rails.logger.warn("OutboundClick tracking failed: #{e.message}")
  end

  def known_bot?
    TrackPageViews::BOT_PATTERN.match?(request.user_agent.to_s)
  end

  def path_from_referer
    return if request.referer.blank?
    uri = URI.parse(request.referer)
    return unless uri.host.present? && OutboundClick.own_host?(uri.host, request.host)
    OutboundClick.sanitize_referring_path(uri.path)
  rescue URI::InvalidURIError
    nil
  end

  # Salted HMAC of the IP as a short-lived cache key; the IP is not stored.
  def rate_limited?
    ip = request.remote_ip.to_s
    return false if ip.blank?
    bucket = Time.now.to_i / RATE_WINDOW
    salt   = Rails.application.key_generator.generate_key("outbound-click-rate")
    key    = "outbound-click-rate:#{bucket}:#{OpenSSL::HMAC.hexdigest('SHA256', salt, ip)}"
    Rails.cache.increment(key, 1, expires_in: RATE_WINDOW * 2).to_i > RATE_LIMIT
  rescue StandardError => e
    Rails.logger.warn("OutboundClick rate guard failed: #{e.class}")
    false
  end
end
