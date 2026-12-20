# Einsatzlage – Emergency Response Board

When a storm, flood or hailstorm hits (Elementarschadenereignis), a volunteer fire
brigade gets dozens of small jobs at once: flooded cellars, fallen trees, loose roof
tiles. The command post has to know which jobs are still open, which unit is where and
what the crews report, usually with a whiteboard, paper and the radio.

Einsatzlage puts that picture on every screen at once: the command post laptop, a TV on
the wall, a tablet at each firehouse and the crews' phones. A change made on one device
appears on all of them immediately and is written to the journal.

- **Nothing to install.** A browser is enough. Members check in with their own phone by
  scanning the firehouse's QR code, and then see their job with map and navigation.
- **Runs where you need it.** On a server on the internet, where several fire brigades can
  each have a board of their own, or on a laptop in the command post's network, which
  keeps working without internet (the map of your area can be downloaded beforehand; only
  the address search needs internet).
- **Made for the bad night.** One SQLite file per board, backups every few minutes, and a
  printout to carry on with paper if the computer fails.
- **Swiss maps, or any other.** swisstopo maps and address search by default,
  OpenStreetMap or any tile server otherwise; German and English.

Built with Phoenix LiveView, free under the AGPL.

![The board at the command post: units, incidents, map and journal](docs/screenshots/board.jpg)

<table>
  <tr>
    <td width="50%"><img src="docs/screenshots/screen.jpg" alt="Big screen for a TV at the command post"></td>
    <td width="25%"><img src="docs/screenshots/crew-phone.jpg" alt="A crew member's phone after the QR check-in, with the job and navigation"></td>
    <td width="25%"><img src="docs/screenshots/board-phone.png" alt="The board on a phone"></td>
  </tr>
  <tr>
    <td>Big screen (<code>/screen</code>)</td>
    <td>Crew phone after the QR check-in</td>
    <td>The board on a phone</td>
  </tr>
</table>

From check-in to "job finished", on a crew member's phone and the command post's board:

![A crew member checks in by QR code, gets the phone approved, receives the job, reports "en route" and "job finished"; the board shows each step at once](docs/crew-flow.gif)

<sub>Invented example data. Map: © swisstopo.</sub>

## Guides in German

For the people at the command post and in the crews, to print:

- [Einsatzlage im Kommandoposten](docs/de/kommandoposten.md): working with the board during
  an event
- [Einrücken mit dem Handy](docs/de/handy.md): one page for the crews, to hang up in the
  firehouse
- [Übung und Vorbereitung](docs/de/uebung.md): checklist for setting it up and practising
- [Datenschutz](docs/de/datenschutz.md): what is stored, where and for how long, for the
  fire brigade and its commune

## Features

- **One or more firehouses**, with units grouped by firehouse. `mix setup` creates
  example firehouses and vehicles; change them on the board, or put your own into
  `priv/repo/seeds.local.exs` beforehand (see `priv/repo/seeds.exs`).
- **Check-in (Einrücken)** at `/presence`: a tablet per firehouse, AdF tap their
  name when they arrive and are placed in a vehicle or group crew. Check-in,
  check-out and crew changes are journaled. The AdF list is kept at `/people`
  (paste one person per line, e.g. `Kpl Muster Hans`, or Excel columns).
- **Self check-in by QR code**: each firehouse has its own code (check-in page →
  "QR-Code"). AdF scan it, pick their name (or add themselves) and then see their
  crew and incident live. The link works without `ACCESS_PIN` but gives no access to
  the board. Phones must be able to reach the server; printed codes stop working
  if the server's address changes, so give it a fixed IP address.
- **Phone approval**: a phone can only look until somebody approves it on the check-in
  page, comparing the code on both screens. Until then it cannot report, confirm or
  check out; the check-in itself counts immediately. One phone per person: another one can take over a name only by being approved. Approvals
  are kept for later events, so do this at an exercise. Disconnect a lost phone under
  `/people` → edit. The check-in tablet can approve too, so do not leave it unattended.
- **Several command posts on one board**: all command posts open the same address, so the
  board has to run where all of them reach it, usually on the internet.
- **Crew phones**: after the QR check-in the phone shows the assigned incident with
  map and navigation. Crews set "en route"/"on site" and send messages, "job
  finished" or "support needed"; these stay on the unit's card until somebody taps
  "Gesehen". "Job finished" makes the unit available again and closes the incident
  once no other unit is assigned to it; a setting leaves closing to the command post
  instead. Without a connection to the board the page asks them to report by radio.
- **Messages**: the command post writes to a unit (speech bubble on its card), to
  single AdF or sends an announcement to everybody checked in. Phones show it until somebody taps
  "Verstanden"; unconfirmed messages stay on the unit's card. Without notifications
  (next point) this only works with the page open and a connection to the board (in the
  command post's own network: only in the firehouse Wi-Fi).
- **Notifications** (only on a server on the internet): an approved phone can turn them
  on, and is then told about a new job, a message or an announcement also while the page
  is closed or the phone is locked. They are sent to people who are checked in. An iPhone
  only allows them for a page on its Home Screen (see `docs/de/handy.md`). Whether and
  when a notification arrives is up to the phone and its maker's push service: the radio
  remains the main means.
- **Big screen** (`/screen`, TV icon on the board): read-only display for a TV with
  all units and their state, open incidents, unseen crew feedback and a map. There is
  no GPS: units are shown at their incident, or at their firehouse while available.
- **Printed situation** (`/print`, printer icon on the board): open incidents, units with
  their crews and empty rows to continue by hand on A4. Print it regularly, so that
  you can go on with paper if the computer fails.
- **Units**: vehicles and ad-hoc groups (e.g. sandbag crews) with crew, leader (one of the crew), phone/radio and
  status: available, alerted, en route, on site, break, out of service.
- **Incidents** (Schadenplätze) with type (list defined in the settings), priority
  (high, medium, low, unknown), status, address, contact,
  details and assigned teams. Numbered sequentially (#1, #2, …); a deleted incident's
  number is not used again until the board is reset. The button next to the filter
  switches this device to a compact list for many incidents.
- **Several people on one incident or unit**: an open dialog follows changes by others. If two
  have changed the same field, it shows the other entry before replacing it.
- **Coordination rules** (in `EmergencyResponse.Operations`):
  assigning a team alerts it and marks the incident as assigned; a team "on site"
  puts the incident in progress; closing an incident releases its teams as available;
  setting a team available/out of service releases it; a closed incident has to be
  reopened before teams can be assigned.
- **Journal** (Einsatzjournal): every change is logged automatically with time and
  author (for incident details also the old and new text), plus manual entries. The board
  shows the newest 200 entries, and loads older ones with the button below them. CSV export
  of journal and incidents.
- **Report after the event**: Settings → "Report" gives one page to print or save as PDF:
  period, number of incidents by type, AdF checked in, and for every incident its times,
  the units that worked on it (from when to when) and the notes and crew feedback about it.
  It is put together from the journal, so make it before "Reset board".
- **Map** (Leaflet) with swisstopo national map (colour/grey), SWISSIMAGE,
  OpenStreetMap or any XYZ tile URL, plus an optional overlay (e.g. a hazard map
  layer from map.geo.admin.ch). Address search via geo.admin.ch or Nominatim.
  Pins show the type of incident in a ring coloured by priority, with its number. Close
  ones are grouped in the colour of the most urgent; tap a group to take it apart. The map
  follows new incidents until somebody moves it, the button below the zoom resumes that.
- **German / English** UI and light/dark theme (settings → "This device").
- **Accessibility**: the board works with the keyboard alone, including dialogs and map,
  has names and announcements for screen readers, and shows status and priority in the
  lists with text or a sign as well as a colour (the pins on the map only by colour).
- Optional **access PIN** for all devices.
- Mobile layout with bottom tabs.

## Run (development)

Requires Elixir and Erlang in the versions of [`.tool-versions`](.tool-versions), which CI
and the Docker image use (`asdf install` or `mise install`). No database server needed
(SQLite).

```sh
mix setup            # deps, database, example teams, assets
mix phx.server       # http://localhost:4000
```

The dev server listens on all interfaces, so phones/tablets on the same network
can open `http://<laptop-ip>:4000`.

> macOS: if `mix assets.build` fails with exit code 137, the downloaded Tailwind
> binary was killed by code signing. Fix with
> `codesign --force --sign - _build/tailwind-macos-arm64-*`.

## Run at the command post (own network, without internet)

On a laptop with [Docker Desktop](https://www.docker.com/products/docker-desktop/)
(Windows, macOS or Linux): put [`docker-compose.local.yml`](docker-compose.local.yml) in a
folder of its own, open a terminal there and start the board:

```sh
docker compose -f docker-compose.local.yml up -d
```

Docker Desktop has to run, and starts the board again after a restart. Open the board at
the laptop's address in the Wi-Fi, e.g. `http://192.168.1.10:4000`, not at `localhost`:
inside Docker the board cannot see that address, and the check-in QR codes use the one it
was opened with. Give the laptop a fixed IP address in the router. Allow Docker through
the firewall when Windows asks, for private networks.

Everything is in the folder `data` beside the file: the board, `backups/` and the key that
keeps devices logged in. The settings (`ACCESS_PIN`, backups on a USB stick) are explained
in the file. To update: `docker compose -f docker-compose.local.yml pull`, then `up -d`
again. On Linux, create `data` beforehand and give it to the board's user:
`mkdir data && sudo chown 1000 data`.

### Standby for a board on the server

The laptop can stand by for a board on a server on the internet. A board admin creates
a standby key ("Logins and device links" → "Laptop standby") and gets two lines,
`STANDBY_URL` and `STANDBY_KEY`. Put them into a file `.env` next to
`docker-compose.local.yml` and start the laptop again. From then on it fetches a copy of
the board every 5 minutes (`STANDBY_INTERVAL_MINUTES`) while it is on, without logins,
through `GET /sync/latest.db` with the key in a header. Its settings show when the
copy was last fetched.

If the server cannot be reached any more, "Take over the server's state" in the
laptop's settings archives the laptop's own state and replaces it with the copy, in one
transaction. The open pages show the new state. Server and laptop must run the same
version; otherwise the laptop refuses, and a downloaded copy has to do (see
`docs/de/kommandoposten.md`). Withdraw the key if the laptop is lost.

Without Docker, from the source code with Elixir installed:

```sh
export DATABASE_PATH=$HOME/einsatzlage.db
export PHX_HOST=192.168.1.10 PUBLIC_SCHEME=http PUBLIC_PORT=4000 PORT=4000
export ACCESS_PIN=4711           # optional
export BACKUP_DIR=/Volumes/USB   # recommended: a USB stick
MIX_ENV=prod mix setup
MIX_ENV=prod mix assets.deploy
PHX_SERVER=true MIX_ENV=prod mix phx.server
```

| Variable | Purpose |
| --- | --- |
| `ACCESS_PIN` | Shared PIN every device must enter once (all envs). Empty = open. Changing it logs all devices out. Not used on the internet. |
| `DATABASE_PATH` | SQLite file, the whole record. Do not copy it while the board is running, use the backups. |
| `BACKUP_DIR` | Existing folder for backups, ideally on a USB stick. Default: `backups` next to the database. |
| `BACKUP_INTERVAL_MINUTES` | Time between backups, default 5. The newest 288 are kept. |
| `STANDBY_URL`, `STANDBY_KEY` | Standby for a board on a server, see above. `STANDBY_INTERVAL_MINUTES`: time between fetches, default 5. |
| `ARCHIVE_KEEP_DAYS` | Days archives and copies from before an update are kept. Empty (default): for good. |
| `SECRET_KEY_BASE` | Optional. By default a key is generated once and kept in `.emergency_response_secret` next to the database, so devices stay logged in after a restart. |
| `PHX_HOST`, `PUBLIC_SCHEME`, `PUBLIC_PORT` | Address devices use to reach the board. |
| `SOURCE_URL` | Link to the source code shown on the login page and in the settings. Set it to your own repository if you run a changed version (see License). |
| `CHECK_ORIGIN=false` | Only if pages stay on "Offline" behind an HTTPS proxy with several host names. |

The board is served over plain HTTP, so the PIN and all data are readable for others in
the same network. Use a Wi-Fi network of your own with a password, not a guest network.

Map tiles and address search need internet. Without it the board, journal and
coordination keep working; the search is missing, and the map background unless it was
downloaded:

### Map without internet

Settings → "Map without internet", while the laptop has internet: choose the area around
the map's centre (2 to 20 km) and the detail (zoom 17 shows single houses), and download.
The board can be used meanwhile. From then on every device asks the laptop for a map tile
first, and the map service only for those the laptop does not have: outside the area, or
closer than downloaded. So without internet the map shows the downloaded area, down to the
downloaded detail, and stays empty beyond.

- The tiles are in the folder `tiles` next to the database (in `data` with Docker), about
  25 KB each: 5 km around up to zoom 17 are roughly 3500 tiles and 90 MB. At most 40 000
  tiles are downloaded. They are not part of the backups; download them again on another
  laptop.
- The download takes the base map and the overlay as they are saved in the settings. After
  changing them, or the map's centre, download again; tiles that are already there are not
  fetched twice.
- swisstopo's free geodata may be used and kept with its source named, within fair use,
  which is why the area is limited and tiles are fetched two at a time. OpenStreetMap's
  tile usage policy forbids downloading its tiles ahead, so the board refuses that; a
  tile server of your own (custom tile URL) is fine. For any other map service, check its
  terms first.
- Only on a laptop in the command post's own network. On a server on the internet the
  devices reach the map service themselves.

## Run on the internet

One server for all command posts; phones reach it over the mobile network. Several fire
brigades can use the same server: each opens its own **board**, with a database of its own,
and sees nothing of the others.

Needed are a Linux server (x86 or ARM) with Docker, ports 80 and 443 open, and a domain
name whose DNS entry points to it.

```sh
git clone <this repository> board && cd board
cp .env.example .env            # fill in PHX_HOST and OPERATOR_PASSWORD
docker compose up -d
docker compose logs app
```

The image comes ready-made from the GitHub Container Registry
(`ghcr.io/faleey/emergencyresponsesystem`). Its tag `2` always has the newest 2.x release.
To update:

```sh
git pull                        # changes to docker-compose.yml, if any
docker compose pull
# which boards were changed in the last 24 hours, i.e. may be in use right now
docker compose exec app bin/emergency_response eval 'EmergencyResponse.Boards.print_recent(24)'
docker compose up -d
```

Caddy gets the HTTPS certificate by itself. An update restarts all boards, which takes a
few seconds; pages reconnect by themselves. Prefer a quiet hour. If the new version
changes the database, each board's state before the change is kept in its folder
`backups` as `update-<time>.db`. To stay on one release, set e.g.
`IMAGE=ghcr.io/faleey/emergencyresponsesystem:2.0.1` in `.env`. A new major version
(e.g. from 1.x to 2.0) has steps of its own in [CHANGELOG.md](CHANGELOG.md): read them
before the update.

### Run a changed version

Replace the line `image: …` in `docker-compose.yml` by `build: .` and use
`docker compose up -d --build`, also to update. The build needs 2 GB of memory. Set
`SOURCE_URL` to your repository (see License). The workflow `.github/workflows/image.yml`
publishes the image of a fork to its own registry as well, when you push a tag `vX.Y.Z`
that matches the version in `mix.exs`; then set `IMAGE` to it instead.

### Boards

- **Open**: once per fire brigade. The operator opens it at `/operator` with its first
  admin, whose password is shown once. With an `OPENING_CODE`, fire brigades can also open
  it themselves at `/open`, choosing their own login as admin. The board gets a six-digit
  code.
- **Logins** (your name at the top of the board → "Logins and device links"): the board admin creates a
  personal login for everybody of the command post, with the role *command post* or
  *board admin*. The password is generated and shown once; everybody can change their own.
  The journal names the person logged in. A new password, deactivating or deleting a login
  closes its open pages at once.
- **Log in** (`/login`): board code, username and password.
- **Device links** for a big screen or a printer: open once on the device, they show the
  big screen and the printout without a login, until the admin withdraws them.
- **Check-in** by QR code needs none of this.

A board opened before personal logins keeps working with its board password until its
admin logs in once with it (username empty), and creates their own login; from then on
the board password no longer works.

The board stays for all events: firehouses, vehicles, people, settings and approved phones
are entered once. "Reset board" clears incidents and journal after an event.

For the operator of the server, who can also read the data of all boards: the overview
at `/operator` (with `OPERATOR_PASSWORD`) lists all boards with their last change, size
and backups, and the boards whose backups fail. There you open boards, give a board's
admin a new password (their open pages close), and deactivate a board: its pages close,
nobody can log in or check in, and its state is archived; the data stay until you activate
it again. The same from the command line:

```sh
docker compose exec app bin/emergency_response eval 'EmergencyResponse.Boards.print_list()'
# if a fire brigade has lost its admin's access: new password for the login "anna",
# made an active admin (a new admin login if there is none of that name)
docker compose exec app bin/emergency_response rpc 'EmergencyResponse.Boards.print_admin_password("482913", "anna")'
```

A fire brigade that leaves: deactivate its board at `/operator`, then delete it there by
typing its code. That deletes its data, all backups and archives, and its copies away
from the server; if the copies cannot be deleted, nothing is.

Everything is in the volume `boards` (`docker compose down -v` would delete it), including
`.emergency_response_secret`. Without this key all devices have to log in again, so back
it up as well. Copies of a board for download and away from the server contain no logins
(no password hashes).

### What is different from the command post's own network

- Approved phones can turn on notifications (see Features). The server sends them to the
  push services of the browsers' makers (Apple, Google, Mozilla, Microsoft) and has to
  reach these over HTTPS (port 443, outgoing). The text is encrypted for the phone; the
  push service cannot read it. There is nothing to set up: the server's key for them is
  derived from its `.emergency_response_secret`.
- A phone that is not approved yet shows neither the job nor messages, as a photo of the
  QR code is enough to get that far. The code also allows searching names: do not post it
  publicly, and renew it (check-in page → "QR-Code") if it got around.
- The visitor's address is taken from `X-Forwarded-For`. With another proxy than the
  supplied Caddy, have it overwrite this header instead of appending to it, and keep
  port 4000 closed to the outside. Otherwise the limit for wrong passwords can be evaded.

In every mode, ten wrong attempts block an address for ten minutes. Devices that are
already logged in carry on, but a new one at the same command post has to wait as well.

### Backups on the server

Every board writes to its own folder `/data/boards/<code>/backups` on the same server.
That does not help if the server is lost, so also keep copies elsewhere (next section).

### Copies away from the server

With `OFFSITE_BUCKET` and the other `OFFSITE_` settings in `.env` (see `.env.example`), every
board is copied to S3-compatible object storage, e.g. a Swiss provider or a bucket in
another data centre:

- after each backup the newest copy, once a day a copy of the day (kept
  `OFFSITE_KEEP_DAYS`, default 30), every archive before "Reset board" (see `ARCHIVE_KEEP_DAYS`), the board's name
  and password, and the server's key;
- encrypted on the server with `OFFSITE_PASSPHRASE` (AES-256-GCM). The storage provider
  cannot read them. Without the passphrase, nobody can: keep it apart from the server.

Settings show when the last copy went out, or why it failed. Check the settings, list the
copies, and bring everything back on a new server:

```sh
alias ers='docker compose run --rm --no-deps app bin/emergency_response eval'
ers 'EmergencyResponse.Offsite.check()'        # writes, reads and deletes a test object
ers 'EmergencyResponse.Offsite.print_list()'   # boards with their newest copies

# new server: same .env, start once so the volume exists, stop, then
docker compose stop app
ers 'EmergencyResponse.Offsite.restore_all()'  # every board, its name, password and key
docker compose up -d
```

`restore_all` leaves boards that already exist on the server alone. One board, from the
copy of a certain day, replacing its current data:

```sh
docker compose stop app
ers 'EmergencyResponse.Offsite.restore("482913", "2026-12-18", overwrite: true)'
docker compose up -d
```

Restore a backup, or bring a board from a laptop along. This replaces the board's data:

```sh
docker compose stop app
docker compose run --rm --no-deps -T app \
  sh -c 'cd /data/boards/482913 && rm -f board.db-* && cat > board.db' < backup.db
docker compose up -d
```

### Monitoring

- `https://<PHX_HOST>/health` answers `ok` (200) while the data answers and the disk has
  more than `MIN_FREE_DISK_MB` (default 500) free, otherwise 503 with the problem. Point an
  uptime monitor at it; Docker uses it as well (`docker ps` shows "unhealthy").
- With `ALERT_WEBHOOK_URL` in `.env`, the server posts to that webhook (Slack, Teams
  workflow, Mattermost, a monitoring service) when a backup or a copy away from the
  server fails, the disk runs full or the data does not answer, and once more when it
  is over. The JSON has `text`, `status` (`failed`/`resolved`), `host` and `about`.
  Without it, the alerts are only in the log (`docker compose logs app | grep Alert`).
- Docker keeps at most 5 × 10 MB of log per container.

### If the internet fails at a command post

Its board stops, while the others continue. Prepare for it: a mobile phone as hotspot, a
current printout (`/print`), and a laptop on which the board has run once with Docker as
described under "Run at the command post". Settings → "Download copy" saves the whole
board as a file. To continue from it, stop the board on the laptop
(`docker compose -f docker-compose.local.yml down`), delete `einsatzlage.db` and the
files starting with `einsatzlage.db-` in its folder `data`, put the downloaded file there
as `einsatzlage.db` and start it again. Devices log in on the laptop anew. The two boards
cannot be merged again: afterwards use only one.

## Backups

While the board is running, it writes `backup-<time>.db` to the backup folder every
few minutes if something has changed. If that fails (e.g. the stick was pulled out), the board shows "Backup failed".
Before "Reset board" the state is written to `archive-<time>.db`, and without a
successful archive nothing is reset. Before a new version changes the database, its state
is kept as `update-<time>.db`. Both are kept for good, unless `ARCHIVE_KEEP_DAYS` is set
(e.g. `3650` for ten years): then they are deleted after that many days, also away from
the server, checked once a day.

To restore a backup or look at an archive, stop the board, copy the file to the
computer under a **new** name and start with `DATABASE_PATH` pointing to it.

## Map layers

Settings → Map. swisstopo layers use the free WMTS of geo.admin.ch in Web Mercator:

```
https://wmts.geo.admin.ch/1.0.0/<layer-id>/default/current/3857/{z}/{x}/{y}.<jpeg|png>
```

Layer ids are shown on map.geo.admin.ch (Share → layer info). Use any of them as
custom base map or as overlay.

## Code map

- `lib/emergency_response/operations.ex` – incidents, teams, their rules, journal, settings
- `lib/emergency_response/personnel.ex` – AdF, presence, crews and personal phones
- `lib/emergency_response/messaging.ex` – messages to crews and their feedback
- `lib/emergency_response/push.ex`, `push/*` – notifications for phones whose page is closed
  (Web Push), with `priv/static/sw.js`, the service worker that shows them
- `lib/emergency_response/operations/report.ex` – the report after the event, from incidents and journal
- `lib/emergency_response/operations/changes.ex` – journal entry and PubSub notice of every write
- `lib/emergency_response/operations/snapshot.ex` – the board's state, loaded once per change for
  all open boards, big screens and printouts
- `lib/emergency_response/operations/*` – schemas (incident, team, journal entry, settings)
- `lib/emergency_response/backup.ex` – regular backups and archives of the database
- `lib/emergency_response/offsite.ex` – encrypted copies in object storage, and their restore
- `lib/emergency_response/health.ex`, `alerts.ex` – `/health` and the operator's alerts
- `lib/emergency_response/boards.ex` – several separate boards in one installation, and
  `Boards.async/1` and friends for work in other processes
- `lib/emergency_response_web/plugs/`, `login_limiter.ex` – login and operation behind a proxy
- `lib/emergency_response/geocoder.ex` – geo.admin.ch / Nominatim search
- `lib/emergency_response/offline_map.ex` – the map tiles a laptop keeps for the time without
  internet, served by `tile_controller.ex`
- `lib/emergency_response_web/live/board_live.*` – the board LiveView and template
- `lib/emergency_response_web/live/join_live.*` – the crew's phone after the QR check-in
- `lib/emergency_response_web/live/presence_live.*` – check-in tablet, AdF list, phone approval
- `lib/emergency_response_web/live/screen_live.*`, `print_live.*` – big screen and printout
- `lib/emergency_response_web/live/board_live/*_dialog.ex` – the dialogs on the board with their
  events; the longer ones keep their markup in `board_live/*_dialog/*.html.heex`
- `lib/emergency_response_web/live/board_components.ex` – cards, modal, journal items
- `lib/emergency_response_web/labels.ex` – translated labels, colours, journal texts
- `assets/js/hooks.js` – Leaflet map, location picker, dialogs, clock, turning on notifications
- `assets/test/` – tests of the hooks (`mix test.js`, needs Node)
- `priv/gettext/de/` – German translations (`mix gettext.extract --merge` after changes)

Run `mix precommit` before committing, and `mix test.js` after a change in `assets/js`.

## Contributing

Questions in [Discussions](https://github.com/faleey/EmergencyResponseSystem/discussions),
bugs and ideas in the issues, in German or English. See [CONTRIBUTING.md](CONTRIBUTING.md),
also for adding a language, and [CHANGELOG.md](CHANGELOG.md) for what changed.

## Security

Please report security problems privately, see [SECURITY.md](SECURITY.md).

## License

[GNU Affero General Public License v3.0](LICENSE). You may use, change and pass on this
software. If you run a changed version on a server for others, you have to offer them its
source code as well: put it in a public repository and set `SOURCE_URL` to it.
