# Resolve the real visitor IP when Cloudflare (or any other hop we trust)
# sits in front of Heroku.
#
# Heroku's router appends the address that connected to Heroku as the last
# X-Forwarded-For entry. Direct traffic therefore ends with the visitor (or a
# proxy the visitor chose, followed by the visitor). Cloudflare-proxied traffic
# ends with a Cloudflare edge IP. Trusting only Cloudflare's published ranges
# lets both Rack::Request#ip (Rack::Attack) and request.remote_ip skip that
# edge hop, while a client that hits Heroku directly cannot spoof its address
# by sending CF-Connecting-IP or a fake X-Forwarded-For.
#
# config.action_dispatch.trusted_proxies *replaces* the default private-range
# list, so the defaults have to be included. Rack::Request#ip_filter is
# wrapped rather than replaced so loopback, RFC1918, and unique-local IPv6
# stay trusted the way Rack already treats them.
#
# Initializers run before Zeitwerk autoloads lib/, so this file is required
# explicitly (same pattern as the middleware requires in config/application.rb).
require Rails.root.join("lib/cloudflare_ips")

cloudflare_ranges = CloudflareIps.ranges

Rails.application.config.action_dispatch.trusted_proxies =
  ActionDispatch::RemoteIp::TRUSTED_PROXIES + cloudflare_ranges

default_ip_filter = Rack::Request.ip_filter
Rack::Request.ip_filter = lambda { |ip|
  default_ip_filter.call(ip) || CloudflareIps.proxy?(ip)
}
