require "test_helper"

class Admin::DashboardRenderTest < ActionDispatch::IntegrationTest
  test "the dashboard renders with site and forum traffic present" do
    PageView.create!(path: "/a", controller_name: "x", action_name: "y", method: "GET",
                     ip_address: "8.8.8.8", forum: false, device_type: "Desktop", duration_seconds: 5)
    PageView.create!(path: "/forum/x", controller_name: "x", action_name: "y", method: "GET",
                     ip_address: "8.8.8.8", forum: true, device_type: "Mobile", duration_seconds: 5)

    post session_path, params: { email_address: users(:admin).email_address, password: "password" }
    get admin_root_path
    assert_response :success
  end

  test "the views chart loads Chart.js from our own origin, not a CDN" do
    post session_path, params: { email_address: users(:admin).email_address, password: "password" }
    get admin_root_path
    assert_response :success
    # Chart.js is injected once into <head> by admin_views_chart.js using this
    # same-origin asset path — not via a body <script> tag (Turbo was
    # re-executing that and wiping window.Chart) and not from a CDN.
    assert_select "canvas#admin-views-chart[data-chart-src^='/assets/chart.umd-']"
    assert_no_match(%r{cdn\.jsdelivr\.net/npm/chart\.js}, response.body)
    assert_select "script#admin-views-chart-data"
    assert_includes module_imports, "admin_views_chart"
  end

  test "the views chart payload covers complete days ending yesterday" do
    zone = ActiveSupport::TimeZone["America/Chicago"]
    3.times do |i|
      t = zone.now.beginning_of_day - (i + 1).days + 12.hours
      PageView.create!(path: "/day#{i}", controller_name: "x", action_name: "y", method: "GET",
                       created_at: t, forum: false, visitor_id: "v#{i}")
    end
    # Today's partial should not appear in the chart series.
    PageView.create!(path: "/today", controller_name: "x", action_name: "y", method: "GET",
                     forum: false, visitor_id: "today")

    post session_path, params: { email_address: users(:admin).email_address, password: "password" }
    get admin_root_path
    assert_response :success

    payload = JSON.parse(css_select("script#admin-views-chart-data").text)
    yesterday = (Date.current - 1).strftime("%-m/%-d")
    today     = Date.current.strftime("%-m/%-d")

    assert_equal yesterday, payload["labels"].last, "chart should end on yesterday"
    assert_not_includes payload["labels"], today, "chart must not include today's partial day"
    assert payload["views"].sum.positive?, "seeded completed days should appear as views"
  end

  def module_imports
    Nokogiri::HTML(response.body).css("script[type=module]").flat_map { |s|
      s.text.scan(/import "([^"]+)"/).flatten
    }
  end
end
