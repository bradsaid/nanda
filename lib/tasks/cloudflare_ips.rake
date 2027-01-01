require "json"
require "net/http"
require "yaml"

namespace :cloudflare do
  desc "Refresh config/cloudflare_ips.yml from Cloudflare's published IP ranges"
  task refresh_ips: :environment do
    uri = URI("https://api.cloudflare.com/client/v4/ips")
    payload = JSON.parse(Net::HTTP.get(uri))
    raise "Cloudflare IP API request failed: #{payload.inspect}" unless payload["success"]

    result = payload.fetch("result")
    ipv4 = Array(result["ipv4_cidrs"])
    ipv6 = Array(result["ipv6_cidrs"])
    raise "Cloudflare IP API returned an empty list" if ipv4.empty? || ipv6.empty?

    etag = result["etag"].to_s
    refreshed_on = Time.now.utc.strftime("%Y-%m-%d")

    yaml = +<<~YAML
      # Cloudflare's published reverse-proxy ranges.
      #
      # Trust these (and only these) as proxies so Rack::Request#ip and
      # ActionDispatch::Request#remote_ip can recover the real visitor IP after
      # Cloudflare's orange-cloud proxy is enabled. Direct-to-Heroku clients are
      # outside these ranges, so a spoofed CF-Connecting-IP or X-Forwarded-For
      # cannot override the connecting IP Heroku appends.
      #
      # Refresh from Cloudflare's official lists:
      #   bin/rails cloudflare:refresh_ips
      # Sources:
      #   https://www.cloudflare.com/ips-v4
      #   https://www.cloudflare.com/ips-v6
      #   https://api.cloudflare.com/client/v4/ips
      #
      # Last refreshed: #{refreshed_on}
      # etag: #{etag}

      ipv4:
    YAML
    ipv4.each { |cidr| yaml << "  - #{cidr}\n" }
    yaml << "\nipv6:\n"
    ipv6.each { |cidr| yaml << "  - #{cidr}\n" }

    File.write(CloudflareIps.config_path, yaml)
    CloudflareIps.reload!
    puts "Wrote #{ipv4.size} IPv4 and #{ipv6.size} IPv6 ranges to #{CloudflareIps.config_path}"
  end
end
