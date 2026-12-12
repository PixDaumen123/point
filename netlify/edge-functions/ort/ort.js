// Point – Ortsseiten (/ort/<name>): was in einem Ort gerade los ist, als normale Webseite.
// Suchmaschinen und Menschen ohne App sehen Polizei-/Feuerwehrmeldungen, Warnungen und Beiträge von Leuten vor Ort.
// Die Seite wird beim Abruf gebaut und 10 Minuten zwischengespeichert (spart Datenbank-Abfragen und Netlify-Guthaben).
import {LAENDER, ORTE} from "./daten.js";

const SUPABASE_URL = "https://ikjcmqlafpynogzirndz.supabase.co";
const SUPABASE_KEY = "sb_publishable_nVLP1o5FMsxNcbouualJHg_wWLNJWiy";   // öffentlicher Schlüssel
const SITE = "https://point-livekarte.netlify.app";
const TZ = "Europe/Berlin";

const esc = s => String(s ?? "").replace(/[&<>"']/g, c => ({"&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;"}[c]));
const cut = (s, n) => (s = String(s || "").replace(/\s+/g, " ").trim()).length > n ? s.slice(0, s.lastIndexOf(" ", n - 1) > n * .6 ? s.lastIndexOf(" ", n - 1) : n - 1) + " …" : s;
const slugLand = l => l.toLowerCase().replace(/ä/g, "ae").replace(/ö/g, "oe").replace(/ü/g, "ue").replace(/ß/g, "ss").replace(/[^a-z0-9]+/g, "-");
const BY_SLUG = new Map(ORTE.map(o => [o[0], o]));
const km = (a, b) => { const r = Math.PI / 180, x = (b.lng - a.lng) * r * Math.cos((a.lat + b.lat) / 2 * r), y = (b.lat - a.lat) * r; return Math.sqrt(x * x + y * y) * 6371; };
const radiusOf = pop => pop >= 1000 ? 22 : pop >= 300 ? 15 : pop >= 100 ? 12 : 8;
const fmt = (d, o) => new Intl.DateTimeFormat("de-DE", {timeZone: TZ, ...o}).format(d);
const dayKey = d => fmt(d, {year: "numeric", month: "2-digit", day: "2-digit"});

async function rest(path) {
  const r = await fetch(`${SUPABASE_URL}/rest/v1/${path}`, {headers: {apikey: SUPABASE_KEY, "Accept-Profile": "point"}});
  if (!r.ok) throw new Error("db " + r.status);
  return r.json();
}
function box(c, R) {
  const dLat = R / 111.2, dLng = R / (111.2 * Math.cos(c.lat * Math.PI / 180));
  return `lat=gte.${(c.lat - dLat).toFixed(4)}&lat=lte.${(c.lat + dLat).toFixed(4)}&lng=gte.${(c.lng - dLng).toFixed(4)}&lng=lte.${(c.lng + dLng).toFixed(4)}`;
}

async function loadItems(c, R) {
  const now = Date.now(), iso = ms => new Date(ms).toISOString();
  const [pol, warn, posts] = await Promise.all([
    rest(`alerts?select=id,kind,title,text,severity,lat,lng,starts_at,url,origin&source=eq.police&starts_at=gte.${iso(now - 48 * 36e5)}&${box(c, R * 2)}&order=starts_at.desc&limit=120`).catch(() => []),
    rest(`alerts?select=id,source,kind,title,text,lat,lng,starts_at,url&source=eq.nina&seen_at=gte.${iso(now - 90 * 6e4)}&${box(c, R * 3)}&limit=30`).catch(() => []),
    rest(`feed?select=id,kind,text,lat,lng,created_at,recorded_at,author,anon,sensitive,question,confirms&kind=eq.news&created_at=gte.${iso(now - 24 * 36e5)}&${box(c, R)}&order=created_at.desc&limit=40`).catch(() => [])]);
  const items = [];
  for (const a of pol) items.push({id: "pol-" + a.id, alertId: a.id, kind: a.kind === "fire" ? "fire" : "police", t: new Date(a.starts_at), lat: a.lat, lng: a.lng,
    title: a.title, text: a.text, where: a.severity, who: a.origin || (a.kind === "fire" ? "Feuerwehr" : "Polizei"), url: a.url});
  for (const a of warn) items.push({id: "warn-" + a.id, alertId: a.id, kind: "warn", t: new Date(a.starts_at || now), lat: a.lat, lng: a.lng,
    title: a.title, text: a.text, who: "Amtliche Warnung (NINA)", url: a.url});
  for (const p of posts) if (!p.sensitive && p.lat != null) items.push({id: "p-" + p.id, postId: p.id, kind: "people", t: new Date(p.recorded_at || p.created_at), lat: p.lat, lng: p.lng,
    title: cut(p.text, 110), text: "", who: p.question ? "Frage von Leuten vor Ort" : p.anon ? "Beitrag vor Ort (versteckt)" : "Beitrag von " + (p.author || "Leuten vor Ort"),
    confirms: p.confirms || 0});
  for (const it of items) it.d = km(c, it);
  items.sort((a, b) => b.t - a.t);
  return items;
}

const shape = (kind, x, y, s = 6) => (x = +x, y = +y, kind === "warn")
  ? `<path class="mk" d="M${x} ${(y - s * 1.2).toFixed(1)}L${(x + s * 1.15).toFixed(1)} ${(y + s * .85).toFixed(1)}H${(x - s * 1.15).toFixed(1)}Z" fill="var(--warn)" stroke="#fff" stroke-width="1.5"/>`
  : kind === "people" ? `<circle class="mk" cx="${x}" cy="${y}" r="${s}" fill="var(--people)" stroke="#fff" stroke-width="2"/>`
  : `<rect class="mk" x="${(x - s * .8).toFixed(1)}" y="${(y - s * .8).toFixed(1)}" width="${(s * 1.6).toFixed(1)}" height="${(s * 1.6).toFixed(1)}" transform="rotate(45 ${x} ${y})" fill="var(--${kind})" stroke="#fff" stroke-width="1.5"/>`;

function radar(c, R, items, name) {
  const S = 330, M = S / 2, rr = M - 14, sc = rr / R;
  const rings = [R / 3, R * 2 / 3, R].map((r, i) => `<circle cx="${M}" cy="${M}" r="${(r * sc).toFixed(1)}" fill="none" stroke="var(--rule)" stroke-width="1" ${i < 2 ? 'stroke-dasharray="3 4"' : ""}/>
    <text x="${M + 4}" y="${(M - r * sc + 13).toFixed(1)}" font-size="11" fill="#7b8592" font-family="system-ui,sans-serif">${Math.round(r)} km</text>`).join("");
  const dots = items.filter(it => it.d <= R).slice().reverse().map(it => {
    const x = M + (it.lng - c.lng) * 111.2 * Math.cos(c.lat * Math.PI / 180) * sc, y = M - (it.lat - c.lat) * 111.2 * sc;
    return `<a href="#${esc(it.id)}"><title>${esc(fmt(it.t, {hour: "2-digit", minute: "2-digit"}))} Uhr: ${esc(cut(it.title, 80))}</title>${shape(it.kind, x.toFixed(1), y.toFixed(1))}</a>`;
  }).join("");
  return `<svg class="radar" viewBox="0 0 ${S} ${S}" role="img" aria-label="Lagebild: Meldungen im Umkreis von ${R} km um ${esc(name)}">
    ${rings}<path d="M${M - 7} ${M}H${M + 7}M${M} ${M - 7}V${M + 7}" stroke="var(--ink)" stroke-width="1.5"/>${dots}</svg>`;
}

const LEGEND = `<ul class="legend">
  <li><svg width="14" height="14" viewBox="0 0 14 14">${shape("police", 7, 7, 4.5)}</svg>Polizei</li>
  <li><svg width="14" height="14" viewBox="0 0 14 14">${shape("fire", 7, 7, 4.5)}</svg>Feuerwehr</li>
  <li><svg width="14" height="14" viewBox="0 0 14 14">${shape("warn", 7, 8, 5)}</svg>Warnung</li>
  <li><svg width="14" height="14" viewBox="0 0 14 14">${shape("people", 7, 7, 5)}</svg>Leute vor Ort</li></ul>`;

function entry(it, now) {
  const today = dayKey(new Date(now)), yest = dayKey(new Date(now - 864e5)), dk = dayKey(it.t);
  const day = dk === today ? "heute" : dk === yest ? "gestern" : fmt(it.t, {day: "numeric", month: "numeric"}) + ".";
  const link = it.kind === "people" ? `/#p-${it.postId}` : it.url;
  const where = it.where ? `, ${esc(it.where)}` : "";
  const dist = it.d < 1 ? "" : `, ${Math.round(it.d)} km entfernt`;
  return `<li id="${esc(it.id)}" class="kind-${it.kind}"><time datetime="${it.t.toISOString()}">${fmt(it.t, {hour: "2-digit", minute: "2-digit"})}<small>${day}</small></time>
    <div><p class="src"><b>${esc(it.who)}</b>${where}${dist}</p>
    <h3><a href="${esc(link)}"${it.kind === "people" ? "" : ' rel="nofollow noopener" target="_blank"'}>${esc(cut(it.title, 140))}</a></h3>
    ${it.text ? `<p>${esc(cut(it.text, 190))}</p>` : ""}
    ${it.kind === "people" ? `<a class="more" href="/#p-${esc(it.postId)}">Auf der Karte ansehen${it.confirms ? ` (${it.confirms}× bestätigt)` : ""}</a>`
      : `<a class="more" href="/#a-${encodeURIComponent(it.alertId)}">Auf der Karte zeigen</a>`}</div></li>`;
}

function page({title, desc, canonical, body, jsonld}) {
  return `<!DOCTYPE html><html lang="de"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>${esc(title)}</title><meta name="description" content="${esc(desc)}"><link rel="canonical" href="${esc(canonical)}">
<meta property="og:type" content="website"><meta property="og:site_name" content="Point"><meta property="og:locale" content="de_DE">
<meta property="og:title" content="${esc(title)}"><meta property="og:description" content="${esc(desc)}"><meta property="og:url" content="${esc(canonical)}">
<meta property="og:image" content="${SITE}/og.jpg"><meta name="twitter:card" content="summary_large_image">
<meta name="theme-color" content="#eef1f4"><link rel="icon" href="/icon.svg" type="image/svg+xml"><link rel="apple-touch-icon" href="/icon-192.png">
<link rel="preload" href="/fonts/barlow-sc-700.woff2" as="font" type="font/woff2" crossorigin><link rel="stylesheet" href="/site.css">
${jsonld ? `<script type="application/ld+json">${JSON.stringify(jsonld).replace(/</g, "\\u003c")}</script>` : ""}</head>
<body><div class="wrap"><header class="top"><a class="brand" href="/">Point<i>.</i></a><nav><a href="/">Karte</a><a href="/orte/">Orte</a><a href="/ueber/">Über Point</a></nav></header>
${body}
<footer class="foot"><nav><a href="/">Live-Karte</a><a href="/orte/">Alle Orte</a><a href="/ueber/">Über Point</a><a href="/datenschutz.html">Datenschutz</a><a href="/#impressum">Impressum</a></nav>
<p>Meldungen: Pressestellen von Polizei und Feuerwehr über presseportal.de, amtliche Warnungen über NINA (BBK). Maßgeblich ist immer die Originalmeldung. Ortsdaten: GeoNames (CC BY 4.0).</p></footer></div></body></html>`;
}

function cityPage(o, items, now) {
  const [slug, name, li, lat, lng, pop] = o, land = LAENDER[li], c = {lat, lng}, R = radiusOf(pop);
  const inR = items.filter(it => it.d <= R), outR = items.filter(it => it.d > R && it.d <= R * 2 && it.kind !== "people").slice(0, 8);
  const nPol = inR.filter(it => it.kind === "police" || it.kind === "fire").length, nWarn = inR.filter(it => it.kind === "warn").length, nPeople = inR.filter(it => it.kind === "people").length;
  const stand = fmt(new Date(now), {hour: "2-digit", minute: "2-digit"});
  const parts = [nPol && `${nPol} ${nPol === 1 ? "Meldung" : "Meldungen"} von Polizei und Feuerwehr`, nWarn && `${nWarn} amtliche ${nWarn === 1 ? "Warnung" : "Warnungen"}`,
    nPeople && `${nPeople} ${nPeople === 1 ? "Beitrag" : "Beiträge"} von Leuten vor Ort`].filter(Boolean);
  const summary = parts.length ? parts.join(", ").replace(/, ([^,]*)$/, " und $1") : "Keine Meldungen";
  const near = ORTE.filter(x => x[0] !== slug).map(x => [x, km(c, {lat: x[3], lng: x[4]})]).sort((a, b) => a[1] - b[1]).slice(0, 10);
  const mapUrl = `/#@${lat},${lng},${R >= 15 ? 11 : 12}`;
  const title = `${name}: Polizei, Feuerwehr und Warnungen heute | Point`;
  const desc = `Was ist in ${name} los? ${summary} im Umkreis von ${R} km in den letzten 48 Stunden – mit Uhrzeit, Ort und Quelle. Live-Karte, kostenlos und ohne Anmeldung.`;
  const log = inR.length ? `<ol class="log">${inR.slice(0, 60).map(it => entry(it, now)).join("")}</ol>`
    : `<div class="quiet"><p><strong>Gerade ruhig.</strong> In den letzten 48 Stunden gab es im Umkreis von ${R} km keine Pressemeldung von Polizei oder Feuerwehr und keine amtliche Warnung.</p>
       <p>Hörst du trotzdem Sirenen oder siehst einen Einsatz? Auf der Karte kannst du die Leute vor Ort fragen, was los ist.</p></div>`;
  const body = `<main>
<div class="sign" aria-hidden="true"><span><b>${esc(name)}</b><small>${esc(land)}</small></span></div>
<h1>Was ist heute in ${esc(name)} los?</h1>
<p class="lead"><strong>${esc(summary)}</strong> im Umkreis von ${R} km, letzte 48 Stunden.</p>
<section class="situation" aria-label="Lagebild">
  <div>${radar(c, R, items, name)}${LEGEND}</div>
  <div><p>Jeder Punkt ist eine Meldung, die Mitte ist das Zentrum von ${esc(name)}. Auf der Live-Karte siehst du alles genauer, kannst Meldungen bestätigen und Leute vor Ort fragen.</p>
    <div class="actions"><a class="btn go" href="${mapUrl}">Live-Karte für ${esc(name)} öffnen</a></div>
    <p class="stamp">Stand: heute, ${stand} Uhr. Die Seite wird alle 10 Minuten neu zusammengestellt.</p></div>
</section>
<h2>Meldungen der letzten 48 Stunden</h2>
${log}
${outR.length ? `<h2>Etwas weiter weg</h2><ol class="log">${outR.map(it => entry(it, now)).join("")}</ol>` : ""}
<h2>Orte in der Nähe</h2>
<ul class="near">${near.map(([x, d]) => `<li><a href="/ort/${x[0]}">${esc(x[1])} <small>${Math.round(d)} km</small></a></li>`).join("")}</ul>
<p class="hint" style="margin-top:14px">Alle Orte in <a href="/orte/#${slugLand(land)}">${esc(land)}</a></p>
</main>`;
  const jsonld = {"@context": "https://schema.org", "@graph": [
    {"@type": "BreadcrumbList", itemListElement: [{"@type": "ListItem", position: 1, name: "Point", item: SITE + "/"}, {"@type": "ListItem", position: 2, name: "Orte", item: SITE + "/orte/"},
      {"@type": "ListItem", position: 3, name: land, item: `${SITE}/orte/#${slugLand(land)}`}, {"@type": "ListItem", position: 4, name, item: `${SITE}/ort/${slug}`}]},
    {"@type": "WebPage", name: title, url: `${SITE}/ort/${slug}`, inLanguage: "de", dateModified: new Date(now).toISOString(),
      about: {"@type": "City", name, address: {"@type": "PostalAddress", addressRegion: land, addressCountry: "DE"}, geo: {"@type": "GeoCoordinates", latitude: lat, longitude: lng}}}]};
  return page({title, desc, canonical: `${SITE}/ort/${slug}`, body, jsonld});
}

function notFound(q) {
  const body = `<main><div class="sign out" aria-hidden="true"><span><b>${esc(q || "Unbekannt")}</b><small>Ort nicht gefunden</small></span></div>
<h1>Diesen Ort haben wir nicht</h1><p class="lead">Ortsseiten gibt es für alle Städte ab 20.000 Einwohnern. Auf der Live-Karte findest du jeden Ort.</p>
<div class="actions"><a class="btn go" href="/">Live-Karte öffnen</a><a class="btn" href="/orte/">Alle Orte</a></div></main>`;
  return page({title: "Ort nicht gefunden | Point", desc: "Ortsseiten von Point", canonical: SITE + "/orte/", body});
}

export default async (request) => {
  const url = new URL(request.url);
  const raw = decodeURIComponent(url.pathname.replace(/^\/ort\/?/, "").replace(/\/+$/, "")).toLowerCase();
  if (!raw) return Response.redirect(url.origin + "/orte/", 301);
  const o = BY_SLUG.get(raw);
  if (!o) {
    const close = ORTE.find(x => x[0] === raw.replace(/ä/g, "ae").replace(/ö/g, "oe").replace(/ü/g, "ue").replace(/ß/g, "ss").replace(/[^a-z0-9]+/g, "-"));
    if (close) return Response.redirect(`${url.origin}/ort/${close[0]}`, 301);
    return new Response(notFound(raw), {status: 404, headers: {"content-type": "text/html; charset=utf-8", "cache-control": "public, max-age=300"}});
  }
  const now = Date.now();
  let items = [];
  try { items = await loadItems({lat: o[3], lng: o[4]}, radiusOf(o[5])); } catch (_) { /* Seite trotzdem zeigen */ }
  return new Response(cityPage(o, items, now), {headers: {"content-type": "text/html; charset=utf-8",
    "cache-control": "public, max-age=120", "netlify-cdn-cache-control": "public, max-age=600, stale-while-revalidate=300"}});
};

export const config = {path: "/ort/*", cache: "manual"};
