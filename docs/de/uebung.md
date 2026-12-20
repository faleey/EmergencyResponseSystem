# Übung und Vorbereitung

Was einmal vorbereitet sein muss, damit die Einsatzlage in der Nacht des Ereignisses
funktioniert. Am besten an einer Übung durchgehen.

## Einmal einrichten

- [ ] **Wo läuft sie?** Auf einem Server im Internet (alle KP und Magazine erreichen ihn)
      oder auf einem Laptop im eigenen Netzwerk des KP. Siehe README.
- [ ] **Board eröffnen** (Server) oder auf dem Laptop mit Docker Desktop starten. Server:
      Zugangsdaten (Board-Code und Adresse, Einstellungen → «Zugangsdaten») ausdrucken
      und beim KP-Material versorgen.
- [ ] Server: **Logins** für alle im KP erstellen (eigener Name oben auf dem
      Board → «Logins und Gerätelinks»), mindestens zwei Board-Admins. Für Grossbildschirm und
      Drucker je einen **Gerätelink**.
- [ ] **Magazine** mit Standort auf der Karte erfassen.
- [ ] **Einheiten**: Fahrzeuge und Gruppen mit Funkrufname, je Magazin.
- [ ] **AdF-Liste** unter `/people`: eine Person pro Zeile einfügen, z. B. `Kpl Muster Hans`,
      oder Spalten aus Excel.
- [ ] **Einsatztypen** und **Karte** in den Einstellungen anpassen (Startansicht auf das
      eigene Gebiet setzen).
- [ ] Laptop: **Karte ohne Internet** herunterladen (Einstellungen → «Karte ohne
      Internet»), solange der Laptop Internet hat: Gebiet und Detail wählen, z. B. 5 km
      und Zoom 17. Nach einer Änderung der Karte oder der Kartenmitte wiederholen.
- [ ] **Sicherungen**: Laptop: auf einen USB-Stick (siehe `docker-compose.local.yml`).
      Server: beim Anbieter oder regelmässig kopieren.

## Geräte

- [ ] **KP-Laptop**, Ladegerät, Maus.
- [ ] **Fernseher** mit Gerät für den Grossbildschirm (`/screen`).
- [ ] **Tablet pro Magazin** für das Einrücken, mit Ladegerät und Halterung.
- [ ] **Drucker** im KP, Papier.
- [ ] Laptop: **WLAN** im KP mit Passwort (kein Gästenetz), **feste IP-Adresse**
      für den Laptop im Router.
- [ ] Server: **Handy als Hotspot** für den Fall, dass das Internet im KP ausfällt, und ein
      Laptop mit Docker Desktop, auf dem die Einsatzlage schon einmal lief, als
      Rückfallebene.

## QR-Codes

- [ ] QR-Code jedes Magazins drucken (Einrücken → Magazin → «QR-Code») und beim Eingang
      aufhängen, zusammen mit [Einrücken mit dem Handy](handy.md).
- [ ] Den Code nicht öffentlich zeigen (Fotos, soziale Medien). Ist er herumgegangen:
      «Neuen QR-Code erstellen» und neu aufhängen.

## An der Übung

- [ ] Alle AdF scannen den QR-Code und lassen ihr **Handy freigeben**. Das dauert pro
      Person einen Moment und soll nicht in der Ernstfallnacht passieren.
- [ ] Server im Internet: Wer will, schaltet nach der Freigabe die **Mitteilungen** ein.
      iPhones legen die Seite dafür zuerst auf den Home-Bildschirm, **vor** dem Wählen des
      Namens (siehe [Einrücken mit dem Handy](handy.md)). Eine Durchsage schicken und
      schauen, bei wem sie auf dem gesperrten Handy ankommt.
- [ ] Ein paar Einsätze erfassen, Einheiten zuweisen, Status und Rückmeldungen vom Handy
      durchspielen, eine Durchsage an alle senden.
- [ ] Einmal **Lage drucken** und mit Papier weiterarbeiten.
- [ ] Laptop: Zeigt die Karte das eigene Gebiet auch ohne Internet, auf dem Laptop und
      auf einem Handy im WLAN?
- [ ] Einmal den Ausfall üben: Laptop vom Netz, Internet weg. Funktioniert der Funk als
      Hauptmittel?
- [ ] Danach **«Lage zurücksetzen»**. Die Freigaben der Handys bleiben.

## Wechsel auf den Laptop üben

Nur wenn die Einsatzlage auf einem Server im Internet läuft. Der Ablauf steht in
[Einsatzlage im Kommandoposten](kommandoposten.md#wechsel-auf-den-laptop).

- [ ] **Laptop** mit Docker Desktop einrichten und die Einsatzlage einmal starten, wie im
      README unter «Run at the command post». Feste IP-Adresse im WLAN des KP.
- [ ] **Adresse des Laptops** (z. B. `http://192.168.1.10:4000`) und seine PIN aufschreiben
      und zu den Zugangsdaten legen.
- [ ] **Laptop in Bereitschaft**: auf dem Server einen Bereitschaftsschlüssel erstellen und
      auf dem Laptop eintragen. In seinen Einstellungen prüfen, dass er Kopien holt.
- [ ] **Festlegen, wer wechselt**: mindestens zwei Personen, die es einmal gemacht haben.
- [ ] An der Übung einmal **ganz durchspielen**: auf dem Laptop «Stand des Servers
      übernehmen» (oder «Kopie herunterladen» und auf dem Laptop starten), einen Einsatz nachtragen, Tablet und Fernseher auf die neue Adresse, ein
      Handy über den QR-Code des Laptops einrücken und freigeben.
- [ ] Wie lange hat es gedauert? Den Ablauf mit dieser Anleitung beim Laptop versorgen.
- [ ] Danach die heruntergeladene Kopie löschen und auf dem Laptop **«Lage zurücksetzen»**.

## Vor jedem Ereignis kurz prüfen

- [ ] Läuft die Einsatzlage, und zeigen die Einstellungen eine aktuelle Sicherung?
- [ ] Sind die Tablets geladen?
- [ ] Ist die letzte Übung zurückgesetzt?
- [ ] Server: Ist der Laptop für den Wechsel geladen und im KP?
