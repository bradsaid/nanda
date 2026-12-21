// Only code needed on every page lives here. Heavier page-specific modules are
// fetched lazily via dynamic import() when their DOM marker is present:
//   locations_map (+ leaflet)  -> #locations-map (layout still tags map pages too)
//   episode_form               -> #participants-table (admin episode form)
//   forum_mentions             -> textarea[data-mentions]
//   admin_views_chart          -> #admin-views-chart
// Dynamic import runs in this already-trusted module, so Turbo Drive visits keep
// working under per-request CSP nonces (a fresh inline javascript_import_module_tag
// would carry a nonce that no longer matches the document).
// Ad-bearing public pages emit <meta name="turbo-visit-control" content="reload">
// so Raptive re-initializes on every pageview; admin/forum/auth keep Drive.
// Google Analytics (gtag.js) is loaded by the layout's <head>, not from here.
import "@hotwired/turbo-rails";
import "controllers";
import "sort_table";
import "page_timer";
import "outbound_clicks";
import "survivors_search";
import "items_search";
import "forum_clickable";
import "forum_promo";
import "locations_search";
import "consent";
Turbo.session.progressBarDelay = Infinity;

function importPageModules() {
  if (document.querySelector("#participants-table")) import("episode_form");
  if (document.querySelector("textarea[data-mentions]")) import("forum_mentions");
  if (document.getElementById("admin-views-chart")) import("admin_views_chart");
  if (document.getElementById("locations-map")) import("locations_map");
}

document.addEventListener("turbo:load", importPageModules);
