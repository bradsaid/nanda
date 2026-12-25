// Executes app/javascript/outbound_clicks.js against a tiny fake DOM so we can
// assert first-party beacons and GA4 click events without a browser.
"use strict";

const fs = require("fs");
const path = require("path");
const vm = require("vm");

const source = fs.readFileSync(
  path.join(__dirname, "../../app/javascript/outbound_clicks.js"),
  "utf8"
);

function makeAnchor(href, text) {
  return {
    textContent: text || "",
    getAttribute: function (name) {
      return name === "href" ? href : null;
    },
    closest: function (selector) {
      return selector === "a[href]" ? this : null;
    }
  };
}

function loadTracker(options) {
  const opts = options || {};
  const listeners = {};
  const beacons = [];
  const gtagCalls = [];

  const location = {
    href: opts.href || "https://www.nakedandafraidfan.com/podcasts",
    hostname: opts.hostname || "www.nakedandafraidfan.com",
    pathname: opts.pathname || "/podcasts"
  };

  const windowObj = {
    __outboundClicksBound: false,
    location: location
  };
  if (opts.gtag !== false) {
    windowObj.gtag = function () {
      gtagCalls.push(Array.prototype.slice.call(arguments));
    };
  }

  const context = {
    window: windowObj,
    location: location,
    document: {
      addEventListener: function (type, handler) {
        listeners[type] = handler;
      }
    },
    navigator: {
      sendBeacon: function (url, data) {
        beacons.push({ url: url, data: data });
        return true;
      }
    },
    FormData: FormData,
    URL: URL,
    fetch: function () {
      return Promise.resolve();
    }
  };
  context.gtag = windowObj.gtag;
  vm.createContext(context);
  vm.runInContext(source, context);

  return {
    listeners: listeners,
    beacons: beacons,
    gtagCalls: gtagCalls,
    click: function (href, text, eventOpts) {
      const ev = Object.assign(
        { type: "click", button: 0, target: makeAnchor(href, text) },
        eventOpts || {}
      );
      listeners.click(ev);
    }
  };
}

function formValue(formData, key) {
  return formData.get(key);
}

function assert(cond, message) {
  if (!cond) {
    throw new Error(message);
  }
}

function gaEvent(tracker) {
  assert(tracker.gtagCalls.length === 1, "expected one gtag call, got " + tracker.gtagCalls.length);
  const call = tracker.gtagCalls[0];
  assert(call[0] === "event", "gtag command should be event");
  assert(call[1] === "click", "GA4 event name should be click");
  return call[2];
}

// External click: first-party beacon + GA4 outbound click, no link text to Google.
(function () {
  const t = loadTracker();
  t.click("https://www.youtube.com/watch?v=abc", "Watch on YouTube");
  assert(t.beacons.length === 1, "external click should send the first-party beacon");
  assert(t.beacons[0].url === "/outbound_click", "beacon posts to /outbound_click");
  assert(formValue(t.beacons[0].data, "destination_url") === "https://www.youtube.com/watch?v=abc", "beacon keeps destination");
  assert(formValue(t.beacons[0].data, "link_text") === "Watch on YouTube", "beacon keeps link text");
  const params = gaEvent(t);
  assert(params.outbound === true, "GA4 event must set outbound:true");
  assert(params.link_url === "https://www.youtube.com/watch?v=abc", "GA4 link_url is the destination");
  assert(params.link_domain === "www.youtube.com", "GA4 link_domain is the destination host");
  assert(params.transport_type === "beacon", "GA4 hit uses beacon transport");
  assert(params.link_text === undefined, "GA4 event must not include link text");
})();

// Internal links are ignored by both trackers.
(function () {
  const t = loadTracker();
  t.click("/episodes", "Episodes");
  t.click("https://www.nakedandafraidfan.com/items", "Items");
  assert(t.beacons.length === 0, "internal clicks must not beacon");
  assert(t.gtagCalls.length === 0, "internal clicks must not reach GA4");
})();

// Shop /go/ hops count as outbound even though they stay on this host.
(function () {
  const t = loadTracker({ href: "https://www.nakedandafraidfan.com/shop", pathname: "/shop" });
  t.click("/go/p-named-pot?from=shop", "View on Amazon");
  assert(t.beacons.length === 1, "/go/ click should send the first-party beacon");
  const params = gaEvent(t);
  assert(params.outbound === true, "/go/ GA4 event must set outbound:true");
  assert(params.link_url.indexOf("/go/p-named-pot") !== -1, "/go/ GA4 link_url is the hop URL");
})();

// Admin pages skip both trackers.
(function () {
  const t = loadTracker({
    href: "https://www.nakedandafraidfan.com/admin/episodes",
    pathname: "/admin/episodes"
  });
  t.click("https://www.youtube.com/watch?v=abc", "Watch");
  assert(t.beacons.length === 0, "admin clicks must not beacon");
  assert(t.gtagCalls.length === 0, "admin clicks must not reach GA4");
})();

// Missing gtag (ad blocker) must not break the first-party beacon.
(function () {
  const t = loadTracker({ gtag: false });
  t.click("https://www.instagram.com/nakedandafraid", "Instagram");
  assert(t.beacons.length === 1, "first-party beacon still fires without gtag");
  assert(t.gtagCalls.length === 0, "no gtag calls when gtag is absent");
})();

// Middle-click (auxclick button 1) is tracked; other aux buttons are not.
(function () {
  const t = loadTracker();
  t.listeners.auxclick({
    type: "auxclick",
    button: 1,
    target: makeAnchor("https://example.com/out", "Out")
  });
  assert(t.beacons.length === 1, "middle click should beacon");
  assert(t.gtagCalls.length === 1, "middle click should reach GA4");
  t.listeners.auxclick({
    type: "auxclick",
    button: 2,
    target: makeAnchor("https://example.com/out", "Out")
  });
  assert(t.beacons.length === 1, "right-click auxclick must be ignored");
})();

// The same click must not fire two GA4 events if the handler runs twice.
(function () {
  const t = loadTracker();
  const ev = { type: "click", button: 0, timeStamp: 42, target: makeAnchor("https://www.youtube.com/watch?v=abc", "Watch") };
  t.listeners.click(ev);
  t.listeners.click(ev);
  assert(t.beacons.length === 1, "duplicate handler invocation must not double-beacon");
  assert(t.gtagCalls.length === 1, "duplicate handler invocation must not double-fire GA4");
})();

console.log("ok");
