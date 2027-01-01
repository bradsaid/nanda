require "ipaddr"
require "yaml"

# Cloudflare's published edge ranges, loaded from config/cloudflare_ips.yml.
# Used to decide whether a connecting address is a Cloudflare proxy hop.
module CloudflareIps
  module_function

  def config_path
    File.expand_path("../config/cloudflare_ips.yml", __dir__)
  end

  def cidrs
    @cidrs ||= load_cidrs
  end

  def ranges
    @ranges ||= cidrs.map { |cidr| IPAddr.new(cidr) }
  end

  def proxy?(ip)
    return false if ip.nil? || ip.to_s.strip.empty?

    addr = IPAddr.new(ip.to_s)
    ranges.any? { |range| range.include?(addr) }
  rescue IPAddr::Error, ArgumentError
    false
  end

  def reload!
    @cidrs = nil
    @ranges = nil
    cidrs
  end

  def load_cidrs
    data = YAML.safe_load_file(config_path) || {}
    Array(data["ipv4"]) + Array(data["ipv6"])
  end
  private_class_method :load_cidrs
end
