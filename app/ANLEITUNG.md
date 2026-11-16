# Point als iPhone-App – Anleitung

Dieser Ordner enthält das fertige Xcode-Projekt (`ios/App`). Die App ist eine native Hülle um die Point-Webseite (Capacitor): gleiche Funktionen, gleiches Konto, gleiche Datenbank.

**Stand:** Das Projekt ist erzeugt und eingerichtet (Name, Symbol, Startbild, Berechtigungstexte für Kamera, Mikrofon, Standort, nur iPhone, nur Hochformat). Es wurde **noch nie auf einem Mac gebaut** – der erste Build ist zugleich der Test.

## Was du brauchst (kann nur der Inhaber erledigen)

1. **Apple Developer Program** – 99 US-Dollar pro Jahr, Anmeldung auf developer.apple.com/programs mit deiner Apple-ID. Als Privatperson erscheint dein Name als Anbieter im App Store.
2. In **App Store Connect** (appstoreconnect.apple.com) eine neue App anlegen:
   - Plattform iOS, Name „Point“ (falls vergeben: „Point – Live-Karte“), Sprache Deutsch
   - Bundle-ID `de.pointlivekarte.app` (vorher unter developer.apple.com → Identifiers registrieren)
3. **Händler-Status (EU):** Apple fragt, ob du „Händler“ bist. Wenn ja, werden Anschrift und Telefonnummer im App Store veröffentlicht.

## Weg A – mit einem Mac (am einfachsten)

```
cd app
npm install
npm run sync      # kopiert die aktuelle Webseite in die App
npm run open      # öffnet Xcode
```
In Xcode: oben „App“ → „Any iOS Device“ wählen → links „App“ → Signing & Capabilities → dein Team auswählen → Menü Product → Archive → „Distribute App“ → App Store Connect → Upload.

## Weg B – ohne Mac (GitHub baut die App)

1. App Store Connect → Benutzer und Zugriff → Integrationen → **App Store Connect API** → Schlüssel mit Rolle **Admin** erzeugen. Datei `AuthKey_XXXX.p8` herunterladen (geht nur einmal), **Key-ID** und **Issuer-ID** notieren.
2. developer.apple.com → Membership → **Team-ID** notieren.
3. GitHub → Repository `point` → Settings → Secrets and variables → Actions → vier Secrets anlegen:
   `APPLE_TEAM_ID`, `APPSTORE_KEY_ID`, `APPSTORE_ISSUER_ID`, `APPSTORE_KEY_P8` (ganzer Inhalt der .p8-Datei).
4. GitHub → Actions → „iPhone-App bauen“ → **Run workflow**. Nach etwa 15 Minuten liegt der Build in App Store Connect unter TestFlight.

Tipp: Mit der Auswahl „nein“ bei „Zu TestFlight hochladen?“ läuft nur ein Probe-Build ohne Apple-Konto. Damit lässt sich prüfen, ob das Projekt überhaupt baut.

## Nach jeder Änderung an der Webseite

Die App enthält eine Kopie der Webseite. Neue Funktionen kommen erst mit einem neuen Build in die App (Weg A oder B wiederholen) und müssen von Apple erneut geprüft werden.

## Angaben für den App Store (Vorschlag)

- **Untertitel:** Was gerade in deiner Nähe passiert
- **Kategorie:** Nachrichten (zweite: Soziale Netze)
- **Beschreibung:**
  Point zeigt dir auf einer Karte, was jetzt gerade in deiner Nähe passiert – gemeldet von Menschen vor Ort, ergänzt um Mitteilungen von Polizei und Feuerwehr und amtliche Warnungen. Kein Algorithmus, keine alten Kamellen: Jede Meldung ist 24 Stunden sichtbar und wandert dann ins Archiv. Stell Fragen an Leute vor Ort, sieh Clips aus deiner Gegend, folge Orten und Menschen, die dir wichtig sind.
- **Stichwörter:** Nachrichten,lokal,Karte,Polizei,Warnungen,Umgebung,live,Stadt,Region,Meldungen
- **Support-URL:** https://point-livekarte.netlify.app
- **Datenschutz-URL:** https://point-livekarte.netlify.app/datenschutz.html
- **Altersfreigabe:** Fragebogen ehrlich ausfüllen – „Von Nutzern erstellte Inhalte: ja“. Ergebnis voraussichtlich 16+ oder 17+.
- **Datenschutz-Angaben („App Privacy“):** E-Mail-Adresse (Kontoverwaltung), Name/Anzeigename, Standort (ungefähr und genau, für App-Funktion), Fotos/Videos und andere Nutzerinhalte, Nutzer-ID. Kein Tracking, keine Werbung von Dritten.
- **Screenshots:** mindestens 3 Stück im Format 6,9 Zoll (1320 × 2868). Am einfachsten aus TestFlight auf einem aktuellen iPhone aufnehmen.
- **Hinweise für die Prüfung:** Apple braucht ein **Test-Konto** (E-Mail + Passwort). Dazu den Satz: „Nutzerinhalte können gemeldet werden (Melden-Knopf an jedem Beitrag), Nutzer können blockiert werden, gemeldete Inhalte werden ab drei Meldungen automatisch ausgeblendet und vom Betreiber geprüft. Das Konto lässt sich in der App löschen (Profil → Einstellungen → Konto löschen).“

## Woran Apple die App ablehnen könnte

- **„Nur eine Webseite“ (Richtlinie 4.2):** Hüllen um Webseiten werden manchmal abgelehnt. Für Point sprechen Kamera, Standort und die App-Bedienung. Eine Garantie gibt es nicht.
- **Nutzerinhalte (Richtlinie 1.2):** Melden, Blockieren, AGB und Kontakt sind vorhanden. Im Impressum müssen echte Kontaktdaten stehen (`owner.js`).
- **Leere App:** Wenn bei der Prüfung kaum Inhalte zu sehen sind, wirkt die App unfertig. Vorher ein paar echte Meldungen posten.
- **Benachrichtigungen:** gibt es in der App noch nicht (dafür ist eine eigene Anbindung an Apples Push-Dienst nötig).
