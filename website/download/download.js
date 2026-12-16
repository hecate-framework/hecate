// The download page. The HTML holds the releases known when the site was built, which is always before the release
// that the page announces is published: so this script asks the GitHub API for the releases when the page loads and
// renders the list again from the answer, with the rules `gen-download-page` sends in `window.DOWNLOAD_LIVE` (the same
// as the build uses). If the request fails (offline, rate limit of the API), the list of the build stays, with a note.
// It then turns the per-system sections of the latest release into tabs and recommends one file: on Linux the visitor
// first picks a distribution (or "Other", which recommends the archive). The page is complete without this script.
(function () {
  "use strict";
  var T = window.DOWNLOAD_STRINGS; // the texts of the page, written in its language by `gen-download-page`
  var LIVE = window.DOWNLOAD_LIVE; // the endpoint, the rules and the words of the table, same source
  if (!T) return;
  var DISTROS = ["deb", "rpm", "arch", "apk", "archive"].map(function (kind) { return { label: T.distros[kind], kind: kind }; });
  var NAMES = T.os;
  var box = document.getElementById("recommended");
  if (!box) return;
  var found = detect();

  function detect() {
    var data = navigator.userAgentData, ua = navigator.userAgent || "";
    var text = (((data && data.platform) || navigator.platform || "") + " " + ua).toLowerCase();
    var os = /win/.test(text) ? "windows" : /mac|iphone|ipad/.test(text) ? "macos" : /linux|x11|android/.test(text) ? "linux" : "linux";
    var arch = /arm|aarch64/.test(text) ? "aarch64" : /x86|amd64|x64|win64|intel/.test(text) ? "x86_64" : null;
    if (os === "macos" && !arch) arch = "aarch64"; // only Apple silicon is published
    return { os: os, arch: arch };
  }

  // Tabs and recommendation, over the sections that are in the page now (called again after a live render).
  function enhance() {
    var container = document.getElementById("latest-assets");
    box.textContent = ""; box.hidden = true;
    if (!container) return;
    var panels = container.querySelectorAll("section.panel");
    if (!panels.length) return;
    var state = { os: found.os, kind: null };

    document.documentElement.classList.add("js");
    var tabs = document.createElement("div");
    tabs.className = "tabs"; tabs.setAttribute("role", "tablist");
    var buttons = {};
    Array.prototype.forEach.call(panels, function (panel) {
      var os = panel.dataset.os, button = document.createElement("button");
      button.type = "button"; button.setAttribute("role", "tab"); button.textContent = NAMES[os] || os;
      button.addEventListener("click", function () { select(os); });
      buttons[os] = button; tabs.appendChild(button);
    });
    container.insertBefore(tabs, container.firstChild);

    function find(os, kind) {
      var rows = container.querySelectorAll('section.panel[data-os="' + os + '"] tr[data-os]');
      for (var i = 0; i < rows.length; i++) {
        var row = rows[i];
        if (kind && row.dataset.kind !== kind) continue;
        if (found.arch && row.dataset.arch !== found.arch) continue;
        return row;
      }
      return null;
    }

    function recommend() {
      box.textContent = ""; box.hidden = false;
      var title = document.createElement("p");
      title.textContent = T.recommended.replace("%s", NAMES[state.os]).replace("%s", found.arch ? " (" + found.arch + ")" : "");
      box.appendChild(title);
      var pick = document.createElement("div");
      pick.className = "pick";
      box.appendChild(pick);
      var kind = state.kind;
      if (state.os === "linux") {
        var select = document.createElement("select"), prompt = document.createElement("option");
        select.setAttribute("aria-label", T.distribution);
        prompt.value = ""; prompt.textContent = T.choose; select.appendChild(prompt);
        DISTROS.forEach(function (d) {
          var option = document.createElement("option");
          option.value = d.kind; option.textContent = d.label; option.selected = state.kind === d.kind;
          select.appendChild(option);
        });
        select.addEventListener("change", function () { state.kind = select.value || null; recommend(); });
        pick.appendChild(select);
        if (!kind) return;
      } else {
        kind = "archive";
      }
      var row = find(state.os, kind), note = null;
      if (!row && kind !== "archive") { row = find(state.os, "archive"); note = T.no_package; }
      if (!row) { var none = document.createElement("p"); none.textContent = T.no_file; box.appendChild(none); return; }
      var link = row.querySelector("a"), button = document.createElement("a"), digest = document.createElement("p");
      button.className = "button button-primary"; button.href = link.href; button.textContent = T.download.replace("%s", link.textContent);
      digest.appendChild(document.createTextNode("SHA-256: "));
      var code = document.createElement("code"); code.className = "sha"; code.textContent = row.querySelector(".sha").textContent;
      digest.appendChild(code);
    
      pick.appendChild(button);
      if (note) { var n = document.createElement("p"); n.textContent = note; box.appendChild(n); }
      box.appendChild(digest);
    }

    function select(os) {
      state.os = os;
      Array.prototype.forEach.call(panels, function (panel) { panel.hidden = panel.dataset.os !== os; });
      Object.keys(buttons).forEach(function (key) {
        buttons[key].setAttribute("aria-selected", key === os ? "true" : "false");
      });
      recommend();
    }
    select(buttons[state.os] ? state.os : panels[0].dataset.os);
  }

  // The live list ---------------------------------------------------------------------------------------------------

  function el(tag, attributes, text) {
    var node = document.createElement(tag);
    Object.keys(attributes || {}).forEach(function (key) { node.setAttribute(key, attributes[key]); });
    if (text !== undefined) node.textContent = text;
    return node;
  }

  var OS_ORDER = ["linux", "macos", "windows"], KIND_ORDER = ["archive", "deb", "rpm", "arch", "apk"];
  var rules = LIVE ? LIVE.rules.map(function (r) { return { re: new RegExp(r.re), os: r.os, kind: r.kind }; }) : [];

  function classify(name) {
    for (var i = 0; i < rules.length; i++) {
      var m = rules[i].re.exec(name);
      if (m) return { os: rules[i].os, kind: rules[i].kind, arch: m[1] === "amd64" ? "x86_64" : m[1] === "arm64" ? "aarch64" : m[1] };
    }
    return null;
  }

  function rowsOf(release) {
    var rows = [];
    release.assets.forEach(function (asset) {
      var p = classify(asset.name);
      if (p) rows.push({ asset: asset, platform: p });
    });
    rows.sort(function (a, b) {
      var pa = a.platform, pb = b.platform;
      if (pa.os !== pb.os) return OS_ORDER.indexOf(pa.os) - OS_ORDER.indexOf(pb.os);
      if (pa.arch !== pb.arch) return pa.arch < pb.arch ? -1 : 1;
      return KIND_ORDER.indexOf(pa.kind) - KIND_ORDER.indexOf(pb.kind);
    });
    return rows;
  }

  function renderRelease(release, parent) {
    var W = LIVE.words, rows = rowsOf(release);
    var base = LIVE.repository + "/releases/download/" + encodeURIComponent(release.name) + "/";
    OS_ORDER.forEach(function (osName) {
      var panel = null, body = null;
      rows.forEach(function (row) {
        var a = row.asset, p = row.platform;
        if (p.os !== osName) return;
        if (!panel) {
          panel = el("section", { "class": "panel", "data-os": osName });
          panel.appendChild(el("h3", {}, NAMES[osName]));
          var table = el("table", { "class": "assets" }), head = el("tr");
          [W["package"], W.architecture, W.file, W.size, "SHA-256"].forEach(function (title) { head.appendChild(el("th", {}, title)); });
          table.appendChild(el("thead")).appendChild(head);
          body = table.appendChild(el("tbody"));
          panel.appendChild(table);
        }
        var tr = el("tr", { "data-os": p.os, "data-arch": p.arch, "data-kind": p.kind });
        tr.appendChild(el("td", {}, LIVE.labels[p.os + "/" + p.kind] || p.os));
        tr.appendChild(el("td", {}, p.arch));
        var file = el("td");
        file.appendChild(el("a", { href: base + encodeURIComponent(a.name) }, a.name));
        tr.appendChild(file);
        tr.appendChild(el("td", {}, a.size ? (a.size / (1024 * 1024)).toFixed(1) + " MB" : ""));
        var sha = el("td");
        sha.appendChild(el("code", { "class": "sha" }, a.sha256 || ""));
        tr.appendChild(sha);
        body.appendChild(tr);
      });
      if (panel) parent.appendChild(panel);
    });
  }

  function renderReleases(releases) {
    var W = LIVE.words, region = document.getElementById("releases");
    var stable = null;
    releases.forEach(function (r) { if (!stable && !r.prerelease) stable = r; });
    var fresh = document.createDocumentFragment();
    if (stable) {
      var heading = el("h2", { id: "latest" }, W.latest + " ");
      heading.appendChild(el("span", { "class": "version" }, stable.name));
      fresh.appendChild(heading);
      if (stable.date) fresh.appendChild(el("p", { "class": "date" }, W.published.replace("%s", stable.date)));
      var assets = el("div", { id: "latest-assets" });
      renderRelease(stable, assets);
      fresh.appendChild(assets);
    } else {
      fresh.appendChild(el("p", {}, W.none));
    }
    fresh.appendChild(el("h2", { id: "other" }, W.other));
    releases.forEach(function (r) {
      if (r === stable) return;
      var details = el("details", { "class": "release" + (r.prerelease ? " prerelease" : "") });
      var summary = el("summary", {}, r.name);
      if (r.prerelease) summary.appendChild(el("span", { "class": "badge" }, " " + W.pre_release));
      details.appendChild(summary);
      renderRelease(r, details);
      fresh.appendChild(details);
    });
    region.textContent = "";
    region.appendChild(fresh);
  }

  // The answer of the GitHub API as the releases of the page (newest first, drafts left out).
  function releasesOf(data) {
    return data.filter(function (r) { return r && !r.draft && r.tag_name; }).map(function (r) {
      return {
        name: r.tag_name, prerelease: !!r.prerelease, date: (r.published_at || "").slice(0, 10),
        assets: (r.assets || []).map(function (a) {
          return { name: a.name, size: a.size, sha256: String(a.digest || "").replace(/^sha256:/, "") };
        }),
      };
    });
  }

  function live() {
    if (!LIVE || !window.fetch || !document.getElementById("releases")) return;
    var control = window.AbortController ? new AbortController() : null;
    var timer = control ? setTimeout(function () { control.abort(); }, 10000) : null;
    fetch(LIVE.api, { headers: { Accept: "application/vnd.github+json" }, signal: control ? control.signal : undefined })
      .then(function (response) {
        if (!response.ok) throw new Error("HTTP " + response.status);
        return response.json();
      })
      .then(function (data) {
        if (!Array.isArray(data)) throw new Error("unexpected answer");
        renderReleases(releasesOf(data));
        enhance();
      })
      .catch(function () {
        var note = document.getElementById("live-note");
        if (note) note.hidden = false;
      })
      .then(function () { if (timer) clearTimeout(timer); });
  }

  enhance();
  live();
})();
