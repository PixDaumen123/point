// Point: Vorschau-Seite für geteilte Posts (/p/<id>) und geteilte Meldungen von Polizei, Feuerwehr und Warnungen (/a/<id>).
// WhatsApp, X & Co. lesen die Vorschau (Titel, Text, Bild) – Menschen werden sofort zum Post auf der Karte weitergeleitet.
const SUPABASE_URL = "https://ikjcmqlafpynogzirndz.supabase.co";
const SUPABASE_KEY = "sb_publishable_nVLP1o5FMsxNcbouualJHg_wWLNJWiy";   // öffentlicher Schlüssel
const esc = s => String(s ?? "").replace(/[&<>"']/g, c => ({"&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;"}[c]));
const cut = (s, n) => (s = String(s || "").replace(/\s+/g, " ").trim()).length > n ? s.slice(0, n - 1) + "…" : s;

export default async (request) => {
  const url = new URL(request.url);
  const [, kind, raw = ""] = url.pathname.split("/");
  if (kind === "a") return alertPreview(url, decodeURIComponent(raw));
  const id = raw;
  const target = /^[0-9a-f-]{36}$/i.test(id) ? `/#p-${id}` : "/";
  let title = "Point – Was passiert wo?", desc = "Live-Nachrichten auf der Karte: sehen, was gerade wo passiert.", image = `${url.origin}/og.jpg`;
  if (target !== "/") {
    try {
      const r = await fetch(`${SUPABASE_URL}/rest/v1/feed?id=eq.${id}&select=kind,title,text,author,media_url,media_type,created_at,recorded_at,event_at,author_badge_title,question`,
        {headers: {apikey: SUPABASE_KEY, "Accept-Profile": "point"}});
      const p = (await r.json())[0];
      if (p) {
        const when = new Date(p.kind === "event" ? p.event_at : (p.recorded_at || p.created_at)).toLocaleString("de-DE", {timeZone: "Europe/Berlin", day: "2-digit", month: "2-digit", year: "numeric", hour: "2-digit", minute: "2-digit"});
        title = p.kind === "event" ? `Termin: ${cut(p.title, 70)}` : `${p.question ? "Frage: " : ""}${cut(p.text, 80)}`;
        desc = `${p.kind === "event" ? cut(p.text, 120) + " · " : ""}${when} Uhr${p.author ? " · " + (p.author_badge_title || p.author) : ""} · auf Point ansehen und mitdiskutieren`;
        if (p.media_type === "image" && p.media_url) image = p.media_url;
      }
    } catch (_) { /* Standard-Vorschau */ }
  }
  return previewPage(url, title, desc, image, target);
};

// Geteilte Meldung von Polizei/Feuerwehr/Warnung (/a/<id>)
async function alertPreview(url, id) {
  let title = "Point – Was passiert wo?", desc = "Polizei, Feuerwehr, Warnungen und Leute vor Ort – live auf einer Karte.";
  const ok = /^[\w.:-]{3,80}$/.test(id), target = ok ? `/#a-${encodeURIComponent(id)}` : "/";
  if (ok) {
    try {
      const r = await fetch(`${SUPABASE_URL}/rest/v1/alerts?id=eq.${encodeURIComponent(id)}&select=source,kind,title,text,severity,origin,starts_at`,
        {headers: {apikey: SUPABASE_KEY, "Accept-Profile": "point"}});
      const a = (await r.json())[0];
      if (a) {
        const when = new Date(a.starts_at).toLocaleString("de-DE", {timeZone: "Europe/Berlin", day: "2-digit", month: "2-digit", hour: "2-digit", minute: "2-digit"});
        const who = a.source === "police" ? (a.origin || (a.kind === "fire" ? "Feuerwehr" : "Polizei")) : a.source === "nina" ? "Amtliche Warnung" : "Verkehr";
        title = cut(a.title, 90);
        desc = `${who}${a.source === "police" && a.severity ? ", " + a.severity : ""}, ${when} Uhr. ${cut(a.text, 140)} Auf Point sehen, was in der Nähe los ist.`;
      }
    } catch (_) { /* Standard-Vorschau */ }
  }
  return previewPage(url, title, desc, `${url.origin}/og.jpg`, target);
}

function previewPage(url, title, desc, image, target) {
  const html = `<!DOCTYPE html><html lang="de"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<meta name="robots" content="noindex"><title>${esc(title)}</title><meta name="description" content="${esc(desc)}">
<meta property="og:type" content="article"><meta property="og:site_name" content="Point – Was passiert wo?">
<meta property="og:title" content="${esc(title)}"><meta property="og:description" content="${esc(desc)}">
<meta property="og:image" content="${esc(image)}"><meta property="og:url" content="${esc(url.href)}"><meta property="og:locale" content="de_DE">
<meta name="twitter:card" content="summary_large_image"><meta name="twitter:title" content="${esc(title)}"><meta name="twitter:description" content="${esc(desc)}"><meta name="twitter:image" content="${esc(image)}">
<meta http-equiv="refresh" content="0;url=${target}"></head>
<body style="background:#0f1115;color:#e8eaf0;font-family:system-ui;padding:30px"><p>Weiter zu Point …</p><script>location.replace(${JSON.stringify(target)})</script></body></html>`;
  return new Response(html, {headers: {"content-type": "text/html; charset=utf-8", "cache-control": "public, max-age=300"}});
}

export const config = {path: ["/p/*", "/a/*"]};
