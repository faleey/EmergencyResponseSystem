# Datenschutz: welche Daten die Einsatzlage speichert

Für Feuerwehren, die die Einsatzlage verwenden wollen, und für ihre Gemeinde. Dies
beschreibt, was die Software tut. Es ist keine Rechtsberatung: Verantwortlich für die
Bearbeitung der Daten (im Sinn des Datenschutzgesetzes) ist die Feuerwehr, die sie
einsetzt.

## Was gespeichert wird

| Daten | Woher | Wozu |
| --- | --- | --- |
| **AdF**: Name, Grad, Funktion, Stamm-Magazin, Telefonnummer (freiwillig) | AdF-Liste, eingefügt vom KP oder von der Person selbst beim Einrücken | Einrücken, Einteilung |
| **Anwesenheit**: eingerückt wann und wo, Einteilung auf eine Einheit | Einrücken-Tablet oder eigenes Handy | Übersicht im KP |
| **Handy**: Verknüpfung Handy–Person, Zeitpunkt der Freigabe | Freigabe beim Einrücken | nur freigegebene Handys dürfen melden |
| **Mitteilungen** (nur Server im Internet, nur wer sie einschaltet): die Adresse des Handys beim Mitteilungsdienst seines Herstellers, zwei Schlüssel, die Sprache | Browser des Handys | Mitteilungen bei geschlossener Seite |
| **Einsätze**: Adresse, Standort, Kontakt vor Ort (z. B. Name und Telefon der Betroffenen), Beschreibung | KP | Auftrag an die Einheiten |
| **Journal**: jede Änderung mit Zeit und dem Namen oder der Funktion der erfassenden Person | automatisch | Nachvollziehbarkeit |
| **Nachrichten und Rückmeldungen**, wer sie verstanden hat | KP und Handys | Kommunikation |

**Logins des Kommandopostens**: Name, Benutzername, Rolle, letzte Anmeldung und das
Passwort als Hash (nicht lesbar). Sie fehlen in Downloads und Kopien des Boards, ebenso
die Adressen für Mitteilungen.

Nicht gespeichert werden: Standorte der Handys (es gibt kein GPS-Tracking),
E-Mail-Adressen. Es gibt kein Tracking und keine Werbung; das
einzige Cookie ist die Anmeldung des Geräts (bis 180 Tage).

## Wo die Daten liegen

- **Laptop im KP**: in einer Datei auf diesem Laptop, Sicherungen im gewählten Ordner
  (z. B. USB-Stick). Die Daten verlassen den Laptop nicht, ausser für Karte und
  Adresssuche (unten).
- **Server im Internet**: eine Datei pro Board auf dem Server, Sicherungen auf demselben
  Server. **Wer den Server betreibt, kann die Daten aller Boards lesen.** Betreibt ihn
  nicht die Feuerwehr selbst, braucht es eine Vereinbarung über die Auftragsbearbeitung
  mit dem Betreiber, und der Serverstandort sollte bekannt sein (z. B. Schweiz).
  Kopien ausserhalb des Servers (falls eingerichtet) liegen in einem Objektspeicher und
  sind auf dem Server verschlüsselt; der Anbieter des Speichers kann sie nicht lesen, wohl
  aber, wer den Server betreibt und die Passphrase kennt.

- **Laptop in Bereitschaft** (falls eingerichtet): hält die neuste Kopie des Boards ohne
  Logins in einer Datei auf dem Laptop, damit er bei einem Ausfall des Servers übernehmen
  kann. Der Laptop gehört darum so geschützt wie die Daten selbst (Benutzerkonto,
  Festplattenverschlüsselung); geht er verloren, den Bereitschaftsschlüssel zurückziehen.

Die Verbindung zum Server ist verschlüsselt (HTTPS). Im eigenen Netzwerk des KP läuft sie
unverschlüsselt (HTTP): darum ein eigenes WLAN mit Passwort, kein Gästenetz.

## Wer was sieht

- **Personen mit Login** (Board-Code, Benutzername und Passwort; im eigenen Netzwerk
  allenfalls die Zugangs-PIN): alles. Board-Admins verwalten zudem die Logins.
- **Geräte mit Gerätelink** (Grossbildschirm, Drucker): Grossbildschirm und Ausdruck.
- **Freigegebene Handys**: den eigenen Auftrag, die eigene Besatzung, Nachrichten an sich.
- **Wer den QR-Code eines Magazins hat**: kann einrücken und Namen in der AdF-Liste suchen,
  sieht aber ohne Freigabe weder Aufträge noch Nachrichten. Den QR-Code darum nicht
  öffentlich zeigen und bei Bedarf erneuern.

## Dienste von Dritten

- **Karte**: Jedes Gerät lädt die Kartenkacheln direkt von swisstopo (geo.admin.ch),
  OpenStreetMap oder dem in den Einstellungen gewählten Dienst. Dieser sieht die
  IP-Adresse des Geräts und den angezeigten Kartenausschnitt. Hat der Laptop im KP die
  Karte des Gebiets heruntergeladen («Karte ohne Internet»), kommen diese Kacheln vom
  Laptop, und der Dienst sieht nur noch Ausschnitte ausserhalb davon.
- **Adresssuche**: Der Server (bzw. der Laptop) schickt den eingegebenen Suchtext an
  geo.admin.ch oder Nominatim (OpenStreetMap).
- **Mitteilungen** (nur Server im Internet, nur für Handys, die sie eingeschaltet haben):
  Der Server schickt sie über den Mitteilungsdienst des Browser-Herstellers (Apple,
  Google, Mozilla oder Microsoft, meist im Ausland). Der Inhalt (Titel und Adresse des
  Auftrags oder der Text der Nachricht, nie der Kontakt vor Ort) ist für das Handy
  verschlüsselt; der Dienst kann ihn nicht lesen. Er sieht, dass und wann der Server
  diesem Handy etwas schickt. Auf dem Handy erscheint der Text auch auf dem gesperrten
  Bildschirm, wenn es so eingestellt ist.

Sonst werden keine Daten an Dritte geschickt.

## Wie lange

- **«Lage zurücksetzen»** nach einem Ereignis löscht Einsätze, Journal, Nachrichten und
  Anwesenheit. Vorher wird der ganze Stand als **Archiv** gespeichert. Archive bleiben,
  bis sie gelöscht werden: mit `ARCHIVE_KEEP_DAYS` (z. B. `3650` für zehn Jahre)
  automatisch nach so vielen Tagen, auch die Kopien ausserhalb des Servers; sonst von
  Hand im Sicherungsordner.
- **Sicherungen** alle paar Minuten: die neusten 288 bleiben, ältere werden gelöscht.
  Kopien ausserhalb des Servers: die neuste, eine pro Tag für 30 Tage (einstellbar) und
  die Archive (wie oben).
- **AdF-Liste, freigegebene Handys**: bleiben bis zur Löschung unter `/people`. Die
  Adresse für Mitteilungen wird gelöscht, wenn das Handy sie ausschaltet, getrennt wird
  oder der Mitteilungsdienst sie nicht mehr kennt.
- **Server**: Ein Board löscht nur der Betreiber, auf Wunsch der Feuerwehr: unter
  `/operator` zuerst deaktivieren, dann löschen. Gelöscht werden die Daten, alle
  Sicherungen und Archive und die Kopien ausserhalb des Servers.
- Fehlgeschlagene Anmeldungen: die IP-Adresse wird kurz im Arbeitsspeicher gehalten,
  um das Erraten von Passwörtern zu bremsen.

## Für die Information der AdF

Ein Vorschlag, anzupassen:

> Bei Ereignissen verwendet die Feuerwehr die Einsatzlage. Darin sind Name, Grad, Funktion
> und Magazin aller AdF erfasst, auf Wunsch die Telefonnummer. Beim Einrücken werden Zeit,
> Ort und Einteilung gespeichert, im Journal jede Änderung. Die Daten liegen auf [Laptop
> der Feuerwehr / Server von …] und sind nur für die Führung im KP sichtbar. Nach dem
> Ereignis wird die Lage zurückgesetzt und als Archiv [… Jahre] aufbewahrt.
