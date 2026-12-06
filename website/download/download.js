// Puts the asset of the visitor's platform first. The page is complete without this script.
(function () {
  "use strict";
  function detect() {
    var data = navigator.userAgentData, ua = navigator.userAgent || "";
    var platform = (data && data.platform) || navigator.platform || "";
    var text = (platform + " " + ua).toLowerCase();
    var os = /win/.test(text) ? "windows" : /mac|iphone|ipad/.test(text) ? "macos" : /linux|x11|android/.test(text) ? "linux" : null;
    var arch = /arm|aarch64/.test(text) ? "aarch64" : /x86|amd64|x64|win64|intel/.test(text) ? "x86_64" : null;
    if (os === "macos" && !arch) arch = "aarch64"; // only Apple silicon is published
    return { os: os, arch: arch };
  }
  var found = detect();
  if (!found.os) return;
  var rows = document.querySelectorAll("#latest ~ table.assets:first-of-type tr[data-os]");
  var best = null, best_rank = 99, preference = { archive: 1, deb: 2, rpm: 2, arch: 3, apk: 3 };
  for (var i = 0; i < rows.length; i++) {
    var row = rows[i];
    if (row.dataset.os !== found.os) continue;
    if (found.arch && row.dataset.arch !== found.arch) continue;
    row.classList.add("match");
    var rank = preference[row.dataset.kind] || 9;
    if (rank < best_rank) { best = row; best_rank = rank; }
  }
  if (!best) return;
  var link = best.querySelector("a"), sha = best.querySelector(".sha").textContent;
  var box = document.getElementById("recommended");
  var title = document.createElement("p"), button = document.createElement("a"), digest = document.createElement("p");
  title.textContent = "Recommended for your system (" + found.os + (found.arch ? ", " + found.arch : "") + "):";
  button.className = "button"; button.href = link.href; button.textContent = "Download " + link.textContent;
  digest.innerHTML = "SHA-256: <code class=\"sha\"></code>"; digest.querySelector("code").textContent = sha;
  box.append(title, button, digest);
  box.hidden = false;
})();
