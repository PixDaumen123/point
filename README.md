# Point – ortsbasiertes Live-Nachrichtenportal

## Dateien
- `index.html` – die Karten-App, verbunden mit Supabase (echte Konten, echte Daten).
- `ueber/` – Seite „Über Point“ (für Besucher, Presse, Weitersagen).
- `orte/` – Liste aller Ortsseiten; `netlify/edge-functions/ort/` baut die Ortsseiten `/ort/<name>` (Polizei, Feuerwehr, Warnungen, Leute vor Ort, letzte 48 Std.).
- `netlify/edge-functions/share.js` – Vorschau für geteilte Links `/p/<id>` (Beiträge) und `/a/<id>` (Meldungen).
- `site.css`, `fonts/` – Gestaltung der Textseiten (Schrift: Barlow, SIL Open Font License).
- `sitemap.xml`, `robots.txt`, `<schlüssel>.txt` – für Suchmaschinen; `.github/workflows/indexnow.yml` meldet neue Seiten an Bing & Co.
- `supabase.sql` – Datenbank-Bauplan.
- `datenschutz.html` – Datenschutzerklärung (eigene Seite, wird auch in Point angezeigt).
- `owner.js` – Angaben zum Betreiber für Impressum, AGB und Datenschutzerklärung.
- `404.html` – Seite für falsche Adressen.

## Was drin ist
| Bereich | Funktionen |
|---|---|
| **Neu (v12)** | eigene Symbole statt Emojis · Wohnort per Ortssuche, Start immer dort · Reiter „Abos“ (Gefolgte + verifizierte Medien) · Meldungen ausblendbar · Archiv am PC wieder auf der Karte · iPhone-App-Projekt im Ordner `app/` (siehe `app/ANLEITUNG.md`) |
| **Neu (v11)** | 📱 eigene Handy-Ansicht (Karte im Vollbild, Navigation unten) · „In der Nähe“ zuerst · Region im Konto gespeichert · 🎬 Clips mit wachsendem Radius je ❤ · 🏆 Ranglisten je Bundesland · 🙂 Avatar-Baukasten · Posten mit nur zwei Knöpfen (🔴 Live, ⬆ Upload) · Karten-Einstellungen hinter „☰ Karte“ |
| **Neu (v10)** | 🏘🗺🇩🇪🌍 vier Ebenen mit Sammelblasen · 🔥 Heatmap · 🕓 Zeitregler · 🚓 Pressemitteilungen von Polizei/Feuerwehr (24 h) · ❓ Fragen an Leute vor Ort · 💬 Ecken und 🔴 Live-Ticker · 💛 Danke-Stimmen · 📍 Orten folgen · 📰 „Heute in …“ · 👁 Augenzeugen-Kennzeichen · 📰 Point-Journalisten · 🛠 Verwaltung · Suche nach Stichwort (nur letzte 24 h) |
| Karte | Blasen wachsen mit Kommentaren/Bestätigungen; grün = bestätigt, grau = umstritten, lila = Veranstaltung, gestrichelt = versteckt; Dunkel/Straße/Satellit; Ortssuche |
| Zwei Karten | ✔ Verifiziert (verifiziertes Konto + echtes GPS) und 🤠 Wilder Westen (alles) |
| Zeitleiste | Live 24 h, Archiv per Datum, 📅 Demnächst (Veranstaltungen) |
| Wahrheit | „Bin vor Ort – stimmt / Stimmt nicht“: nur verifiziert, ≤ 2 km, 24 h ab Ereignis, einmal |
| **Profil (neu)** | Profilbild, Titelbild, Links (Website, X, Instagram, YouTube, TikTok), eigener Profil-Link zum Teilen |
| **Aufrufe (neu)** | 👁 an jedem Post: jede Person/jedes Gerät zählt einmal (Post ≥ 1 Sek. sichtbar oder geöffnet) |
| **Abos (neu)** | Folgen läuft nach 90 Tagen ab; Follower-Zahl zählt nur aktive Abos; „Folge ich → Meine Abos“ zeigt abgelaufene/bald ablaufende Abos mit „Verlängern“ (kostenlos) |
| **Werbung & Einnahmen (neu)** | Sponsor-Fläche im eigenen Profil (gekennzeichnet als „Anzeige“, mit Einblendungen/Klicks); lokale Anzeigen im Feed nach Umkreis; „Lokal werben“-Anfrageformular für Geschäfte; Häkchen „Enthält Werbung“ an Posts; Creator-Bereich mit Aufrufen, aktiven/abgelaufenen Followern, Sponsor-Klicks |
| **Medien (neu)** | 📹 Video/Foto direkt in Point aufnehmen – Ort und Uhrzeit werden beim Start festgehalten; 📁 Entwürfe zum späteren Teilen (Ort bleibt fest, Post landet zur Aufnahmezeit in der Zeitleiste); Upload von Fotos/Videos; Links von YouTube und X werden eingebettet (erst nach Klick – Datenschutz) |
| Konten | Registrieren (ab 16), E-Mail bestätigen, Anmelden, Passwort vergessen, Handy-Verifizierung, Datenexport, Konto löschen |
| Sozial | Follower (Abos), Freunde, Blockieren (Privatnachrichten vorerst abgeschaltet) |
| Punkte | Posten, Bestätigungen, Kommentare, tägliche Besuche; Abzug bei Widerspruch; 5 Level; Rangliste |
| Privatsphäre & Jugendschutz | versteckt posten (Ort ~600 m verschoben), Warnung bei wiederholtem Ort, Fotos ohne GPS-Metadaten; unter 16 kein Konto, 16–17 immer geschützt |
| Sicherheit | Melden, Ausblenden ab 3 Meldungen, Spam-Schutz, verstörende Bilder verschwommen |

Getestet: 70 automatische Browsertests (inkl. Kamera-Aufnahme) und 59 Datenbank-Tests – alle bestanden.

## Was du jetzt selbst machen musst
1. **Supabase** (kostenlos): supabase.com → Konto → *New project* (Region Frankfurt) → *SQL Editor* → `supabase.sql` einfügen → *Run* → *Authentication → Sign In / Providers → Email*: „Confirm email“ AN → *Project Settings → API*: **Project URL** und **anon public** Key an Claude schicken.
2. **GitHub** (kostenlos): Konto auf github.com anlegen und in claude.ai unter Einstellungen → Connectors mit GitHub verbinden. Dann legt Claude den Code dort ab – mit Versionsgeschichte. Das ist auch die Grundlage für „dezentral“ (Open Source).
3. **Netlify** (kostenlos): mit dem GitHub-Konto anmelden → Projekt aus GitHub verbinden → jede Änderung geht automatisch online.
4. **Steuer und Gewerbe klären**, sobald Geld fließt (Werbung).

## Später (kostet Geld oder braucht Nutzer)
- 🔴 Live-Streaming vom Ort des Geschehens: braucht einen Streaming-Dienst (Kosten pro Minute) – sinnvoll, sobald es Nutzer gibt.
- App fürs Handy: zuerst als installierbare Web-App (kostenlos), später echte App (sicherer gegen gefälschtes GPS).
- SMS-Codes für die Verifizierung, Auszahlungen an Creator (Zahlungsdienst mit Identitätsprüfung).
- Dezentral: Code offen auf GitHub, Entscheidungen über einen Verein/eine Genossenschaft, später Anbindung an offene Netzwerke (z. B. ActivityPub).
- Rechtstexte (Impressum, Datenschutz, AGB) ausfüllen und prüfen lassen.
