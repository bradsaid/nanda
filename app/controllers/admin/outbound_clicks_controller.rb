module Admin
  # Where visitors click off the site. Counts are anonymous (see OutboundClick).
  class OutboundClicksController < BaseController
    before_action :require_full_admin!

    def index
      @totals = {
        "Last 24 hours" => OutboundClick.since(24.hours.ago).count,
        "Last 7 days"   => OutboundClick.since(7.days.ago).count,
        "Last 30 days"  => OutboundClick.since(30.days.ago).count,
        "All time"      => OutboundClick.count
      }
      @top_hosts = OutboundClick.top_hosts(25)
      @top_pages = OutboundClick.top_referring_paths(25)
      @recent    = OutboundClick.order(created_at: :desc, id: :desc).limit(50)
    end
  end
end
