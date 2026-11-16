// Kopiert die Webseite (eine Ebene höher) in den Ordner www, aus dem die iPhone-App gebaut wird.
const fs = require("fs"), path = require("path");
const src = path.join(__dirname, ".."), out = path.join(__dirname, "www");
fs.rmSync(out, {recursive: true, force: true}); fs.mkdirSync(out, {recursive: true});
for (const f of ["index.html", "datenschutz.html", "owner.js", "icon.svg", "icon-192.png", "icon-512.png", "og.jpg", "manifest.webmanifest"]) {
  if (fs.existsSync(path.join(src, f))) fs.copyFileSync(path.join(src, f), path.join(out, f));
}
console.log("www aktualisiert:", fs.readdirSync(out).join(", "));
