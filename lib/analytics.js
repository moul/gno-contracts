// Set this to the moul.github.io property ID from a.moul.io.
const websiteId = "";
const network = new URLSearchParams(location.search).get("net");

if (websiteId && location.hostname === "moul.github.io" && network !== "moul-dev" && network !== "local") {
  window.gnoContractsBeforeSend = (_, payload) => {
    for (const field of ["url", "referrer"]) {
      if (typeof payload[field] === "string") {
        payload[field] = payload[field].split(/[?#]/, 1)[0];
      }
    }
    return payload;
  };

  const tracker = document.createElement("script");
  tracker.src = "https://a.moul.io/static/app.js?v=2";
  tracker.dataset.websiteId = websiteId;
  tracker.dataset.domains = "moul.github.io";
  tracker.dataset.doNotTrack = "true";
  tracker.dataset.excludeSearch = "true";
  tracker.dataset.excludeHash = "true";
  tracker.dataset.beforeSend = "gnoContractsBeforeSend";
  document.head.append(tracker);
}
