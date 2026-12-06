// Fills download, version, checksum and link placeholders from config.json.
// The page works without JavaScript (links fall back to the values in the HTML) and makes no other requests.
(function () {
  "use strict";

  function isSafeLink(value) {
    if (typeof value !== "string" || value.length === 0) return false;
    // Allow https URLs and same-site relative pages and downloads only. No "..", no leading slash,
    // no scheme-relative "//host": a mis-edited config must not be able to point somewhere else.
    if (/^https:\/\//i.test(value)) return true;
    if (value.indexOf("..") !== -1) return false;
    return /^[a-z0-9][a-z0-9._\-/]*\.(html|dmg|zip|sha256)(#[a-z0-9\-]*)?$/i.test(value);
  }

  // Marks the download links as unavailable while no published build exists, instead of offering a 404.
  function applyAvailability(published) {
    document.querySelectorAll("[data-unpublished]").forEach(function (element) {
      element.hidden = published;
    });
    document.querySelectorAll("[data-requires-download]").forEach(function (element) {
      if (published) {
        element.removeAttribute("aria-disabled");
        element.classList.remove("disabled");
        return;
      }
      element.removeAttribute("href");
      element.setAttribute("aria-disabled", "true");
      element.classList.add("disabled");
    });
  }

  function apply(config) {
    document.querySelectorAll("[data-config]").forEach(function (element) {
      var value = config[element.getAttribute("data-config")];
      if (typeof value === "string" && value.length > 0) {
        element.textContent = value;
      }
    });
    document.querySelectorAll("[data-link]").forEach(function (element) {
      var value = config[element.getAttribute("data-link")];
      if (isSafeLink(value)) {
        element.setAttribute("href", value);
      }
    });
    if (config.checksum === "REPLACE_WITH_SHA256" || config.zipChecksum === "REPLACE_WITH_SHA256") {
      document.querySelectorAll(".checksum").forEach(function (element) {
        element.setAttribute("data-placeholder", "true");
      });
    }
    applyAvailability(config.downloadsPublished === true);
  }

  fetch("config.json", { cache: "no-cache", credentials: "omit" })
    .then(function (response) {
      if (!response.ok) throw new Error("config.json unavailable");
      return response.json();
    })
    .then(apply)
    .catch(function () {
      // Keep the static fallbacks already in the HTML, but never advertise a download that may not exist.
      applyAvailability(false);
    });
})();
