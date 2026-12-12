// Point – Service Worker: installierbar, Push-Benachrichtigungen. Daten kommen immer frisch vom Server.
const CACHE = "point-shell-v7";
self.addEventListener("install", e => { self.skipWaiting(); e.waitUntil(caches.open(CACHE).then(c => c.addAll(["/", "/icon.svg", "/manifest.webmanifest"]))); });
self.addEventListener("activate", e => e.waitUntil((async () => {
  for (const k of await caches.keys()) if (k !== CACHE) await caches.delete(k);
  await clients.claim();
})()));
self.addEventListener("fetch", e => {
  const u = new URL(e.request.url);
  if (e.request.method !== "GET" || u.origin !== location.origin || /^\/(p|a|ort|orte)(\/|$)/.test(u.pathname)) return;   // Supabase, Karten, Vorschau- und Ortsseiten nie zwischenspeichern
  e.respondWith(fetch(e.request).then(r => { const copy = r.clone(); caches.open(CACHE).then(c => c.put(e.request, copy)); return r; })
    .catch(() => caches.match(e.request)));
});
self.addEventListener("push", e => {
  let d = {}; try { d = e.data.json(); } catch { d = {title: "Point", body: e.data ? e.data.text() : ""}; }
  e.waitUntil(self.registration.showNotification(d.title || "Point", {
    body: d.body || "", icon: "/icon-192.png", badge: "/icon-192.png", data: {url: d.url || "/"}, tag: d.url || "point", renotify: false}));
});
self.addEventListener("notificationclick", e => {
  e.notification.close();
  const url = e.notification.data?.url || "/";
  e.waitUntil((async () => {
    const all = await clients.matchAll({type: "window", includeUncontrolled: true});
    for (const c of all) if (new URL(c.url).origin === location.origin) { await c.focus(); return c.navigate(url); }
    return clients.openWindow(url);
  })());
});
