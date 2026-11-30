// Renders the admin dashboard's Views vs Unique Visitors line chart.
// Preloads the full daily series from the server, then slices client-side
// based on a range slider so dragging is instant. Also overlays a linear-
// regression trend line on the Views series.

// Chart.js is loaded once into <head> (not via a body <script> tag). Turbo
// re-executes body scripts on every visit to /admin, which replaced
// window.Chart with a fresh UMD build and wiped the chart registry — so the
// canvas went blank after sign-in or any in-app navigation back to the
// dashboard. A head script survives body swaps and is only injected once.

let chartInstance = null;
let fullPayload = null;
let chartLoader = null;
let sliderBound = false;

function linearTrend(values) {
  const n = values.length;
  if (n < 2) return values.map(() => null);
  let sumX = 0, sumY = 0, sumXY = 0, sumXX = 0;
  for (let i = 0; i < n; i++) {
    sumX += i;
    sumY += values[i];
    sumXY += i * values[i];
    sumXX += i * i;
  }
  const denom = n * sumXX - sumX * sumX;
  if (denom === 0) return values.map(() => sumY / n);
  const slope = (n * sumXY - sumX * sumY) / denom;
  const intercept = (sumY - slope * sumX) / n;
  return values.map((_, i) => Math.max(0, intercept + slope * i));
}

function sliceWindow(payload, days) {
  const n = payload.labels.length;
  const take = Math.min(Math.max(1, days), n);
  return {
    labels:  payload.labels.slice(n - take),
    views:   payload.views.slice(n - take),
    uniques: payload.uniques.slice(n - take)
  };
}

function buildChart(canvas, sliced) {
  const ctx = canvas.getContext("2d");
  const trend = linearTrend(sliced.views);
  return new window.Chart(ctx, {
    type: "line",
    data: {
      labels: sliced.labels,
      datasets: [
        {
          label: "Views",
          data: sliced.views,
          borderColor: "#0e3f24",
          backgroundColor: "rgba(14, 63, 36, 0.15)",
          fill: true,
          tension: 0.25,
          pointRadius: 2
        },
        {
          label: "Unique Visitors",
          data: sliced.uniques,
          borderColor: "#b88070",
          backgroundColor: "rgba(184, 128, 112, 0.15)",
          fill: true,
          tension: 0.25,
          pointRadius: 2
        },
        {
          label: "Views Trend",
          data: trend,
          borderColor: "rgba(33, 37, 41, 0.65)",
          borderDash: [6, 4],
          borderWidth: 2,
          backgroundColor: "transparent",
          fill: false,
          pointRadius: 0,
          tension: 0
        }
      ]
    },
    options: {
      responsive: true,
      maintainAspectRatio: false,
      interaction: { mode: "index", intersect: false },
      plugins: {
        legend: { position: "bottom" },
        tooltip: {
          callbacks: {
            label: function(ctx) {
              const y = ctx.parsed.y;
              if (y == null) return `${ctx.dataset.label}: —`;
              return `${ctx.dataset.label}: ${y.toLocaleString()}`;
            }
          }
        }
      },
      scales: {
        x: { grid: { display: false } },
        y: { beginAtZero: true, ticks: { precision: 0 } }
      }
    }
  });
}

function refresh(days) {
  if (!chartInstance || !fullPayload) return;
  const sliced = sliceWindow(fullPayload, days);
  const trend  = linearTrend(sliced.views);
  chartInstance.data.labels = sliced.labels;
  chartInstance.data.datasets[0].data = sliced.views;
  chartInstance.data.datasets[1].data = sliced.uniques;
  chartInstance.data.datasets[2].data = trend;
  chartInstance.update("none");

  const label = document.getElementById("admin-views-chart-range-label");
  if (label) label.textContent = `Last ${days} ${days === 1 ? "day" : "days"}`;
}

function showError(canvas, message) {
  const holder = canvas.parentElement;
  if (holder && !holder.querySelector(".admin-views-chart-error")) {
    const p = document.createElement("p");
    p.className = "admin-views-chart-error text-danger small mb-0";
    p.textContent = message;
    holder.appendChild(p);
  }
}

function ensureChart(src) {
  if (typeof window.Chart === "function") return Promise.resolve();
  if (chartLoader) return chartLoader;

  const existing = document.querySelector("script[data-admin-chart-umd]");
  if (existing) {
    chartLoader = new Promise((resolve, reject) => {
      let tries = 0;
      const poll = () => {
        if (typeof window.Chart === "function") return resolve();
        if (tries++ > 50) return reject(new Error("Chart.js global not present after 5s"));
        setTimeout(poll, 100);
      };
      poll();
    });
    return chartLoader;
  }

  if (!src) return Promise.reject(new Error("missing Chart.js asset path"));

  chartLoader = new Promise((resolve, reject) => {
    const script = document.createElement("script");
    script.src = src;
    script.dataset.adminChartUmd = "true";
    script.onload = () => resolve();
    script.onerror = () => reject(new Error("Chart.js failed to load"));
    // Head survives Turbo body swaps, so the UMD bundle is not re-executed
    // (and window.Chart is not replaced) on later visits to /admin.
    document.head.appendChild(script);
  });
  return chartLoader;
}

function destroyChart(canvas) {
  if (typeof window.Chart === "function" && canvas) {
    const bound = window.Chart.getChart(canvas);
    if (bound) {
      try { bound.destroy(); } catch (_) { /* noop */ }
    }
  }
  if (chartInstance) {
    try { chartInstance.destroy(); } catch (_) { /* noop */ }
    chartInstance = null;
  }
}

function renderChart(canvas, dataEl) {
  try { fullPayload = JSON.parse(dataEl.textContent); } catch (e) {
    console.error("[admin_views_chart] payload parse error:", e);
    return;
  }
  if (!fullPayload || !fullPayload.labels) {
    console.warn("[admin_views_chart] empty payload:", fullPayload);
    return;
  }

  destroyChart(canvas);

  const slider = document.getElementById("admin-views-chart-range");
  const initialDays = slider ? Number(slider.value) : Math.min(30, fullPayload.labels.length);
  chartInstance = buildChart(canvas, sliceWindow(fullPayload, initialDays));

  if (slider && !sliderBound) {
    slider.addEventListener("input", (e) => {
      refresh(Number(e.target.value));
    });
    sliderBound = true;
  }
}

function init() {
  const canvas = document.getElementById("admin-views-chart");
  const dataEl = document.getElementById("admin-views-chart-data");
  if (!canvas || !dataEl) return;

  ensureChart(canvas.dataset.chartSrc)
    .then(() => renderChart(canvas, dataEl))
    .catch((err) => {
      console.error("[admin_views_chart]", err);
      showError(canvas, "Chart library failed to load. Try reloading the page.");
    });
}

// ES modules execute deferred, so DOMContentLoaded may have already fired by
// the time this file runs. Call init() right away in that case, otherwise wait
// for the DOM. Also re-init on Turbo navigations so going from another admin
// page back to /admin re-builds the chart.
if (document.readyState !== "loading") {
  init();
} else {
  document.addEventListener("DOMContentLoaded", () => init());
}
document.addEventListener("turbo:load", () => init());
