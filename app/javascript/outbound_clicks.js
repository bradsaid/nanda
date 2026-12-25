// Records clicks on links that leave this site. Fire-and-forget: the beacon
// never delays or cancels navigation. Bound once on document so Turbo Drive
// visits keep working; skipped on /admin to match page-view tracking.
// When the layout's GA4 gtag is present, the same click is also sent as a
// GA4 `click` event with outbound:true. Link text stays on the first-party
// beacon only, so forum UGC is not copied to Google.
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

  // Same event name and parameters GA4 Enhanced Measurement uses for outbound
  // clicks, so reports stay comparable. transport_type beacon survives a
  // same-tab navigation. No-ops when gtag is missing (ad blockers, tests).
  function sendGa4(dest) {
    if (typeof window.gtag !== "function") return;
    var url;
    try {
      url = new URL(dest, location.href);
    } catch (e) {
      return;
    }
    try {
      window.gtag("event", "click", {
        outbound: true,
        link_url: url.href,
        link_domain: url.hostname,
        transport_type: "beacon"
      });
    } catch (e) {
      // Tracking must never break the click.
    }
  }

  // One physical click can surface as both click and auxclick, and Turbo Drive
  // keeps this listener across visits. Track each event once.
  var lastClickKey = "";
  var lastClickAt = 0;

  function onClick(event) {
    if (location.pathname.indexOf("/admin") === 0) return;
    if (event.type === "auxclick" && event.button !== 1) return;

    var anchor = event.target && event.target.closest && event.target.closest("a[href]");
    if (!anchor) return;

    var dest = outboundHref(anchor);
    if (!dest) return;

    var key = event.type + "|" + dest + "|" + (event.timeStamp || 0);
    var now = Date.now();
    if (key === lastClickKey && now - lastClickAt < 750) return;
    lastClickKey = key;
    lastClickAt = now;

    send({
      destination_url: dest,
      referring_path: location.pathname,
      link_text: (anchor.textContent || "").replace(/\s+/g, " ").trim().slice(0, 200)
    });
    sendGa4(dest);
  }

  document.addEventListener("click", onClick, true);
  document.addEventListener("auxclick", onClick, true);
})();
