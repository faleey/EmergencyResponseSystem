# Changelog

What changed for the people who run the board. Upgrading never needs more than the steps in
the release notes; the database is brought up to date when the board starts.

## 2.1.0 – 2026-12-20

To update: `docker compose pull && docker compose up -d`, at a quiet hour; for a laptop see
"Run at the command post" in the README. Update the server and its standby laptops
together, so that they run the same version. The database gets a new table; each board's
state before the update is kept as `update-<time>.db` in its folder `backups`. There is
nothing new to set in `.env`.

- Notifications for the crews' phones, on a server on the internet: an approved phone can
  turn them on on its check-in page, and is then told about a new job for its unit, a
  message or an announcement also while the page is closed or the phone is locked. Only
  people who are checked in are told. An iPhone needs the page on its Home Screen first
  (`docs/de/handy.md`). The server sends them, encrypted for the phone, to the push
  services of Apple, Google, Mozilla and Microsoft, which it has to reach over HTTPS;
  there is nothing to set up. The database gets a new table. A laptop in the command
  post's own network has no notifications, as browsers want HTTPS for them.
- Report after the event: Settings → "Report" opens a page to print or save as PDF, with
  the period, the numbers (incidents, AdF checked in, units and their time on incidents)
  and every incident with its times, the units that worked on it from when to when, and
  what was noted or reported back about it. It is made from the journal, so print it
  before "Reset board". "Incidents (CSV)" now also names the units of closed incidents
  (it had them only for open ones) and has the duration in minutes.
- The journal on the board has a button "Older entries" below its newest 200 entries,
  which loads 200 more each time, down to the first one. Before, older entries were
  only in the CSV export. Entries of another day than today show their date as well.
- Map without internet, for the laptop in the command post's own network: settings → "Map
  without internet" downloads the map of 2 to 20 km around the map's centre while the
  laptop has internet. All devices then get it from the laptop, also when the internet
  fails. The tiles are in the folder `tiles` next to the database. OpenStreetMap's own
  tiles cannot be downloaded, as its usage policy forbids that; swisstopo's maps and tile
  servers of one's own can. See "Map without internet" in the README.
- The board is easier to use with the keyboard, a screen reader and poor eyesight or
  colour vision. With Tab, Enter and Escape alone, dialogs keep the focus and give it back
  when they close, pins and groups on the map open, and a place is set on the map. Buttons
  and fields have names for screen readers, and what is selected or wrong is announced.
  The big screen marks urgent incidents with "!" and unknown ones with "?", next to the
  colour. The green and blue of the status badges are darker, groups on the map are white
  with a coloured ring, and small text and the borders of fields stand out more.
- The CSV exports of journal and incidents put an apostrophe in front of text that starts
  with `=`, `+`, `-` or `@`, so that Excel shows it as text instead of running it as a
  formula. Such text can come from a crew's phone.
- On a new board whose settings nobody has saved yet, changes made at the same moment
  could leave open pages without the newest state until the next change ("Database busy"
  in the log). Showing a board no longer writes to its database.

## 2.0.1 – 2026-12-19

To update: `docker compose pull && docker compose up -d`. Update the server and its standby
laptops together, so that they run the same version. The database does not change.

- A crew's "job finished", "support needed", "en route" or "on site" only counts for the
  incident its phone showed. If the command post has just sent the unit to another one,
  the report is refused instead of, for example, closing the new incident.
- A standby laptop notices at every fetch if the server runs another version, which it
  could not take over, and the board shows a warning. It keeps its last usable copy.
- After a restart, a standby laptop still offers the copy it has fetched, also if the
  server cannot be reached. Before, the button to take over was missing until the next
  successful fetch.

## 2.0.0 – 2026-12-19

A new major version, because personal logins replace the shared board password. Servers
that pull the image tag `1` stay on 1.0.1 until they update as follows.

**Upgrading from 1.x**

1. On a server on the internet: set `OPERATOR_PASSWORD` (at least 12 characters) in
   `.env`. Without it and without an `OPENING_CODE` the board does not start.
2. `git pull` (the compose files now use the image tag `2`), then `docker compose pull`
   and `docker compose up -d`, at a quiet hour. Each board's state before the update is
   kept as `update-<time>.db` in its folder `backups`.
3. Each fire brigade's admin logs in once with the old board password and an empty
   username, and creates their own login at `/accounts`. From then on the board password
   no longer works: create logins for the command post, and device links for big screens
   and printouts. Crews' phones keep checking in by QR code as before.
4. Optional: `OFFSITE_` settings for copies away from the server, `ALERT_WEBHOOK_URL`,
   `ARCHIVE_KEEP_DAYS`, and a standby laptop per command post (`STANDBY_URL`,
   `STANDBY_KEY`).

A laptop with `ACCESS_PIN` in the command post's own network works as before.

**Changes**

- Encrypted copies of every board can go to S3-compatible object storage away from the
  server (`OFFSITE_` settings), with daily copies, and a command that brings all boards
  back on a new server. Settings show when the last copy went out.
- `/health` also reports a database that does not answer and a disk that runs full
  (`MIN_FREE_DISK_MB`). With `ALERT_WEBHOOK_URL`, the operator is told when a backup or a
  copy fails, the disk runs full or the data does not answer, and when it is over.
- Both compose files keep at most 50 MB of log per container.
- Before a new version changes a board's database, its state is kept as
  `update-<time>.db` in the backup folder. `Boards.print_recent/1` lists the boards
  changed lately, to pick a quiet time for an update.
- Less work for a server with many busy boards: a board page receives only the new
  journal entries instead of the whole journal after every change, a crew's phone loads
  its data once for changes that arrive together and with fewer queries, and the backup
  status no longer makes every process of the server collect garbage. A load test for a
  whole canton is in `test/load/` (see CONTRIBUTING.md).
- Pages send a Content Security Policy: scripts only from the board, connections only to
  the board, and no embedding in other sites. CI checks the code with Sobelow and the
  dependencies against known vulnerabilities, the latter also every Monday.
- Personal logins replace the shared board password: everybody of the command post logs
  in with their own username and password, and the journal names them. Board admins
  create and withdraw logins and device links for big screens and printouts
  (`/accounts`). A board opened before keeps its password until its admin has created
  their own login (log in with an empty username). The laptop's `ACCESS_PIN` and the
  check-in by QR code are unchanged. Opening a board now asks for its first admin.
- The operator has an overview of all boards at `/operator` (`OPERATOR_PASSWORD`): last
  change, size, backups and copies away from the server, failing ones counted. There
  boards are opened with their first admin, an admin gets a new password, and a board is
  deactivated (archived, closed for everybody, data kept) and activated again.
  `OPENING_CODE` is now optional: without it only the operator opens boards. **Update:**
  set `OPERATOR_PASSWORD` in `.env`.
- `ARCHIVE_KEEP_DAYS` deletes archives and copies from before an update after that many
  days, here and away from the server. Without it they are kept for good, as before.
- The operator deletes a deactivated board at `/operator`, with all its backups and its
  copies away from the server.
- A laptop in the command post can stand by for a board on a server: with a standby key
  a board admin creates (`STANDBY_URL`, `STANDBY_KEY`), it fetches a copy every few
  minutes, and takes over the latest state with one click in its settings if the server
  cannot be reached. No copy needs to have been downloaded in time any more.
- With many devices open, a change needs far less work on the server: the board is loaded
  once and sent to all boards, big screens and printouts, instead of each of them loading
  it.
- The German guides describe step by step how a command post switches from the server to a
  laptop when the internet fails, and how to practise it.
- Settings show the running version.
- The README shows the crew's way from check-in to "job finished" as an animation.
- The Docker image checks its own health (`/health`); `docker-compose.yml` starts Caddy
  once the board is up, and `docker ps` shows whether it is healthy.
- Guides in German for the command post, the crews' phones and the preparation, and a page
  on data protection (`docs/de/`).
- `docker-compose.local.yml` runs the board on a laptop in the command post's network with
  Docker Desktop, without installing Elixir.
- Contributing guide, issue templates and Discussions.

## 1.0.1 – 2026-12-16

- Ready-made Docker image `ghcr.io/faleey/emergencyresponsesystem` for x86 and ARM servers,
  used by `docker-compose.yml`. Servers no longer build it themselves. To update:
  `git pull && docker compose pull && docker compose up -d`.
- daisyUI removed; the board looks the same.
- Dependency updates.

## 1.0.0 – 2026-12-16

First release: board with units, incidents, map and journal; check-in on a tablet or by QR
code with phone approval; crew phones with job, navigation and feedback; messages and
announcements; big screen; printout; backups and archives; several boards on one server or
one board on a laptop in the command post's network; German and English.
