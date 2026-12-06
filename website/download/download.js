// Turns the per-system sections of the latest release into tabs and recommends one file. On Linux the visitor first
// picks a distribution (or "Other", which recommends the archive). The page is complete without this script.
(function () {
  "use strict";
  var DISTROS = [
    { label: "Debian, Ubuntu", kind: "deb" }, { label: "Fedora, RHEL and derivatives", kind: "rpm" },
    { label: "Arch Linux", kind: "arch" }, { label: "Alpine Linux", kind: "apk" },
    { label: "Other (archive)", kind: "archive" },
  ];
  var NAMES = { linux: "Linux", macos: "macOS", windows: "Windows" };
  var container = document.getElementById("latest-assets");
  var box = document.getElementById("recommended");
  if (!container || !box) return;
  var panels = container.querySelectorAll("section.panel");
  if (!panels.length) return;

  function detect() {
    var data = navigator.userAgentData, ua = navigator.userAgent || "";
    var text = (((data && data.platform) || navigator.platform || "") + " " + ua).toLowerCase();
    var os = /win/.test(text) ? "windows" : /mac|iphone|ipad/.test(text) ? "macos" : /linux|x11|android/.test(text) ? "linux" : "linux";
    var arch = /arm|aarch64/.test(text) ? "aarch64" : /x86|amd64|x64|win64|intel/.test(text) ? "x86_64" : null;
    if (os === "macos" && !arch) arch = "aarch64"; // only Apple silicon is published
    return { os: os, arch: arch };
  }
  var found = detect();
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
    title.textContent = "Recommended for " + NAMES[state.os] + (found.arch ? " (" + found.arch + ")" : "") + ":";
    box.appendChild(title);
    var pick = document.createElement("div");
    pick.className = "pick";
    box.appendChild(pick);
    var kind = state.kind;
    if (state.os === "linux") {
      var select = document.createElement("select"), prompt = document.createElement("option");
      select.setAttribute("aria-label", "Linux distribution");
      prompt.value = ""; prompt.textContent = "Choose your distribution…"; select.appendChild(prompt);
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
    if (!row && kind !== "archive") { row = find(state.os, "archive"); note = "No package of this kind for your architecture; the archive works on any distribution."; }
    if (!row) { var none = document.createElement("p"); none.textContent = "No file for your system in this release."; box.appendChild(none); return; }
    var link = row.querySelector("a"), button = document.createElement("a"), digest = document.createElement("p");
    button.className = "button button-primary"; button.href = link.href; button.textContent = "Download " + link.textContent;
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
})();
