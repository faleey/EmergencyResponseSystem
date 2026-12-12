# Einsatzlage – Emergency Response Board

Live operations board for a volunteer fire brigade during natural hazard events
(Elementarschadenereignisse: storm, flooding, hail, landslides), where many small
incidents are coordinated locally from one command post.

Built with Phoenix LiveView: every device (command post laptop, wall screen,
tablets and phones of the group leaders) sees the same picture and every change
appears on all screens immediately.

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
- **Several command posts on one board**: if the board runs on the internet, all command
  posts open the same address. Leave "Dieser KP steht in" empty in the settings.
- **Two unconnected command posts**: without a common server each firehouse runs its own installation and
  sets "Dieser KP steht in" in the settings. `/report` shows the own situation report
  to read out or mail; `/report/receive` records the other one's (paste the mail or
  type it in on the phone). The board then counts the reported numbers.
- **Crew phones**: after the QR check-in the phone shows the assigned incident with
  map and navigation. Crews set "en route"/"on site" and send messages, "job
  finished" or "support needed"; these stay on the unit's card until somebody taps
  "Gesehen". "Job finished" makes the unit available again and closes the incident
  once no other unit is assigned to it; a setting leaves closing to the command post
  instead. Without a connection to the board the page offers prepared SMS and a call
  to the number set in the settings instead.
- **Messages**: the command post writes to a unit (speech bubble on its card), to
  single AdF or sends an announcement to everybody checked in. Phones show it until somebody taps
  "Verstanden"; unconfirmed messages stay on the unit's card. This only works with the
  page open and a connection to the board (in the command post's own network: only in
  the firehouse Wi-Fi). There are no push notifications.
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
  details and assigned teams. Numbered sequentially (#1, #2, …).
- **Coordination rules** (in `EmergencyResponse.Operations`):
  assigning a team alerts it and marks the incident as assigned; a team "on site"
  puts the incident in progress; closing an incident releases its teams as available;
  setting a team available/out of service releases it.
- **Journal** (Einsatzjournal): every change is logged automatically with time and
  author, plus manual entries. CSV export of journal and incidents.
- **Map** (Leaflet) with swisstopo national map (colour/grey), SWISSIMAGE,
  OpenStreetMap or any XYZ tile URL, plus an optional overlay (e.g. a hazard map
  layer from map.geo.admin.ch). Address search via geo.admin.ch or Nominatim.
- **German / English** UI (switch with DE/EN in the top bar), light/dark theme.
- Optional **access PIN** for all devices.
- Mobile layout with bottom tabs.

## Run (development)

Requires Elixir ≥ 1.17. No database server needed (SQLite).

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
| `ACCESS_PIN` | Shared PIN every device must enter once (all envs). Empty = open. At least 10 characters with HTTPS. Changing it logs all devices out. |
| `DATABASE_PATH` | SQLite file, the whole record. Do not copy it while the board is running, use the backups. |
| `BACKUP_DIR` | Existing folder for backups, ideally on a USB stick. Default: `backups` next to the database. |
| `BACKUP_INTERVAL_MINUTES` | Time between backups, default 5. The newest 288 are kept. |
| `SECRET_KEY_BASE` | Optional. By default a key is generated once and kept in `.emergency_response_secret` next to the database, so devices stay logged in after a restart. |
| `PHX_HOST`, `PUBLIC_SCHEME`, `PUBLIC_PORT` | Address devices use to reach the board. |
| `CHECK_ORIGIN=false` | Only if pages stay on "Offline" behind an HTTPS proxy with several host names. |

The board is served over plain HTTP, so the PIN and all data are readable for others in
the same network. Use a Wi-Fi network of your own with a password, not a guest network.

Map tiles and address search need internet. Without it the board, journal and
coordination keep working; only the map background and search are missing.

## Run on the internet

One server for all command posts of a fire brigade; phones reach it over the mobile
network. Several fire brigades can share the server: each has a **board of its own** with
its own address, PIN, database and backups, and sees nothing of the others.

Needed are a Linux server with Docker (2 GB memory for the build), ports 80 and 443 open,
and for every board a host name (e.g. `north.example.com`) whose DNS entry points to it.

```sh
git clone <this repository> boards && cd boards
cp boards/board.env.example boards/north.env   # one file per fire brigade: PHX_HOST, ACCESS_PIN
./boards.sh up                                 # start, or update after git pull
./boards.sh list
./boards.sh north logs app                     # docker compose for a single board
```

Another fire brigade is another file in `boards/` and `./boards.sh up <name>`. Updating
restarts a board, which takes a few seconds; `./boards.sh up north` leaves the others
alone, e.g. while one of them is in use. Caddy gets the HTTPS certificates by itself.

To remove a board for good: `./boards.sh north down -v` **deletes its data including the
backups**; then delete `boards/north.env` and run `./boards.sh up`.

Whoever runs the server can read the data of all boards.

What is different from the command post's own network (`PUBLIC_SCHEME=https`):

- The board does not start without an `ACCESS_PIN` of at least 10 characters.
- A phone that is not approved yet shows neither the job nor messages, as a photo of the
  QR code is enough to get that far. The code also allows searching names: do not post it
  publicly, and renew it (check-in page → "QR-Code") if it got around.
- The visitor's address is taken from `X-Forwarded-For`. With another proxy than the
  supplied Caddy, have it overwrite this header instead of appending to it, and keep
  port 4000 closed to the outside. Otherwise the limit for wrong PINs can be evaded.

In every mode, ten wrong PINs block an address for ten minutes. Devices that are already
logged in carry on, but a new one at the same command post has to wait as well.

**Bring an existing board along**, or restore a backup. This replaces the data of the
board `north`:

```sh
./boards.sh north stop app
./boards.sh north run --rm --no-deps -T app \
  sh -c 'rm -f /data/board.db-*; cat > /data/board.db' < backup.db
./boards.sh north up -d
```

**Backups** are written to `/data/backups` in the board's volume on the same server. Have the hosting provider
back up the server, or regularly copy them elsewhere:
`./boards.sh north cp app:/data/backups ./backups/north`.

**If the internet fails at a command post**, its board stops, while the others continue.
Prepare for it: a mobile phone as hotspot, a current printout (`/print`), and a laptop with
this software installed. Settings → "Download copy" saves the whole board as a file; the
laptop continues from it as described under "Run at the command post", with `DATABASE_PATH`
pointing to the file. The two boards cannot be merged again: afterwards use only one.

### Backups

While the board is running, it writes `backup-<time>.db` to the backup folder every
few minutes. If that fails (e.g. the stick was pulled out), the board shows "Backup failed".
Before "Reset board" the state is written to `archive-<time>.db`; archives are never
deleted, and without a successful archive nothing is reset.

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

- `lib/emergency_response/operations.ex` – context: all writes, rules, journal, PubSub
- `lib/emergency_response/operations/*` – schemas (incident, team, journal entry, settings)
- `lib/emergency_response/backup.ex` – regular backups and archives of the database
- `lib/emergency_response_web/login_limiter.ex`, `plugs/` – access PIN and operation behind a proxy
- `lib/emergency_response/geocoder.ex` – geo.admin.ch / Nominatim search
- `lib/emergency_response_web/live/board_live.*` – the board LiveView and template
- `lib/emergency_response_web/live/board_live/*_dialog.ex` – the dialogs on the board with their events
- `lib/emergency_response_web/live/board_components.ex` – cards, modal, journal items
- `lib/emergency_response_web/labels.ex` – translated labels, colours, journal texts
- `assets/js/hooks.js` – Leaflet map, location picker, clock
- `priv/gettext/de/` – German translations (`mix gettext.extract --merge` after changes)

Run `mix precommit` before committing.
