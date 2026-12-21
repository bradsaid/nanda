// Records clicks on links that leave this site. Fire-and-forget: the beacon
// never delays or cancels navigation. Bound once on document so Turbo Drive
// visits keep working; skipped on /admin to match page-view tracking.
(function () {
  if (window.__outboundClicksBound) return;
  window.__outboundClicksBound = true;

  function stripWww(host) {
    return String(host || "").toLowerCase().replace(/^www\./, "");
  }

  function ownHost(host) {
    var h = stripWww(host);
    return h === "nakedandafraidfan.com" || h === stripWww(location.hostname);
  }

  function outboundHref(anchor) {
    var href = anchor.getAttribute("href");
    if (!href) return null;
    var url;
    try {
      url = new URL(href, location.href);
    } catch (e) {
      return null;
    }
    if (url.protocol !== "http:" && url.protocol !== "https:") return null;
    if (ownHost(url.hostname)) {
      // Shop buy buttons stay on this host until /go/ redirects out.
      if (url.pathname.indexOf("/go/") === 0) return url.href;
      return null;
    }
    return url.href;
  }

  function send(payload) {
    var data = new FormData();
    data.append("destination_url", payload.destination_url);
    data.append("referring_path", payload.referring_path);
    if (payload.link_text) data.append("link_text", payload.link_text);

    try {
      if (navigator.sendBeacon) {
        navigator.sendBeacon("/outbound_click", data);
      } else {
        fetch("/outbound_click", { method: "POST", body: data, keepalive: true }).catch(function () {});
      }
    } catch (e) {
      // Tracking must never break the click.
    }
  }

  function onClick(event) {
    if (location.pathname.indexOf("/admin") === 0) return;
    if (event.type === "auxclick" && event.button !== 1) return;

    var anchor = event.target && event.target.closest && event.target.closest("a[href]");
    if (!anchor) return;

    var dest = outboundHref(anchor);
    if (!dest) return;

    send({
      destination_url: dest,
      referring_path: location.pathname,
      link_text: (anchor.textContent || "").replace(/\s+/g, " ").trim().slice(0, 200)
    });
  }

  document.addEventListener("click", onClick, true);
  document.addEventListener("auxclick", onClick, true);
})();
