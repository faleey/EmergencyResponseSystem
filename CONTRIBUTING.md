# Contributing

Thank you for helping. Einsatzlage is used on the worst night of a fire brigade's year, so
a change that keeps it simple and reliable is worth more than a new feature. Issues and
discussions in German or English are both fine.

## Questions, ideas, problems

- **Questions** and "would this work for our brigade?": [Discussions](../../discussions).
- **Bugs** and **feature requests**: [Issues](../../issues/new/choose), with the templates.
  For a feature, describe the situation at the command post first, then the idea.
- **Security problems**: privately, see [SECURITY.md](SECURITY.md), not in an issue.

Everybody here follows the [code of conduct](CODE_OF_CONDUCT.md).

## Code

Requires Elixir and Erlang, nothing else (SQLite, no database server). `.tool-versions`
has the versions CI and the Docker image use; `asdf install` or `mise install` installs
them.

```sh
mix setup
mix phx.server       # http://localhost:4000
```

Or without installing anything: open the repository in GitHub Codespaces, or in VS Code
with Docker ("Reopen in Container"). The Dev Container in `.devcontainer/` runs
`mix setup` by itself; then `mix phx.server` and open the forwarded port 4000.

The [Code map](README.md#code-map) in the README shows where things are. Before a pull
request:

```sh
mix precommit        # compile without warnings, format, translations, Credo, Dialyzer, tests
mix test.js          # after a change in assets/js: the tests of the hooks
```

`mix test.js` needs Node 22.15 or newer and nothing else: the tests in `assets/test/` use
Node's own test runner, and `fake_leaflet.mjs` there stands in for Leaflet and the browser.
A hook that asks Leaflet for something new needs it added to that file. The tests check
what a hook decides (which pins, when the map follows, what is sent to the server), not
how the map looks: try that in a browser.

The first `mix precommit` takes a minute or two longer: Dialyzer collects what it needs to know about
Erlang, Elixir and the dependencies (kept in `_build/plts`).

CI runs the same checks, the dependency audits (`mix deps.audit`, `mix hex.audit`) and
builds the Docker image. Sobelow, part of `mix precommit`, checks the code for security
problems. A finding you have looked at and that is not one gets a
`# sobelow_skip ["Check.Name"]` comment above its function, with the reason nearby.

Credo (`mix credo`, settings in `.credo.exs`) checks style and common mistakes, and Dialyzer
finds calls and return values whose types cannot fit. Both are part of `mix precommit`. Fix what they find; where
a finding is wrong for a reason, say so next to it: a
`# credo:disable-for-next-line Check.Name` comment, or an entry in `.dialyzer_ignore.exs`.

A few rules the code follows:

- **Everything works without internet**, except the address search and the map background
  outside the area a laptop has downloaded.
  No external service may become necessary for the board itself.
- **Every change goes through the journal** (`EmergencyResponse.Operations.Changes`), so
  all devices update and the event can be traced afterwards.
- **Every process works on one board.** On a server with several boards, the board of a
  request or page is kept in its own process, and a new process does not inherit it. Start
  other processes with `Boards.async/1`, `Boards.start_task/1` or `Boards.bind/1`
  (`EmergencyResponse.Boards`), never with `Task` or `spawn` directly. A plain `Task`
  works with a single board, so the mistake only shows on the server.
- **The board is loaded once per change, not per page.** What the board, the big screen
  or the printout show comes from `EmergencyResponse.Operations.Snapshot`, which is loaded
  once after every change and sent to all of them. To show something new there, add it to
  `Snapshot.load/0`, not as a query in the page: with many devices open, a query per page
  runs once for every one of them after every change.
- **Nothing changing in `:persistent_term`.** Changing a persistent term makes every
  process of the server go through a garbage collection. Values that change, even every
  few minutes, go to `EmergencyResponse.Cache` (ETS).
- **No inline scripts.** The Content Security Policy
  (`EmergencyResponseWeb.Plugs.ContentSecurityPolicy`) only lets the board's own
  `app.js` run, and the one script in the root layout by its nonce. Hooks go into
  `assets/js/` or colocated hooks, which end up in `app.js`.
- **No references to a particular fire brigade** in the repository: examples use invented
  names (`Magazin 1`, `Kpl Muster Hans`). Your own firehouses go into
  `priv/repo/seeds.local.exs`, which Git ignores.
- **Usable without a mouse, without colours and with a screen reader.**
  - A button with only an icon and a field without a visible label get an `aria-label`.
  - A colour never says something alone: add a word or a sign.
  - Red and amber text use `text-danger` and `text-warning`, which are readable in the
    light and the dark theme, not `text-red-600` or `text-amber-600`.
  - Dialogs use `<.modal>`, or the `Dialog` hook, which keeps the focus inside.
  - A list that acts as soon as something is chosen gets `data-instant`, so that the arrow
    keys open it instead of choosing the next entry.
  - Add a new page or dialog to `test/emergency_response_web/accessibility_test.exs`. It
    finds missing names and broken references, not bad contrast or a confusing order: go
    through the page once with the Tab key.
- **Texts** are written in English in the code and translated in `priv/gettext/de/`; run
  `mix gettext.extract --merge` and fill in the new German `msgstr`. German uses Swiss
  spelling (ss, not ß) and Swiss fire service terms (AdF, KP, Magazin).
- Test the new behaviour, with the element ids of the templates rather than their text.

### Load test

`test/load/canton_test.exs` simulates a storm over a canton on one server: 80 boards,
20 of them busy at once with three boards, a big screen, a printout and ten crews' phones
open each, all making changes; then every board's backup at the same moment. It is not
part of `mix test`:

```sh
mix test --only load
LOAD_BOARDS=150 LOAD_ACTIVE=40 LOAD_PHONES=30 mix test --only load
```

It prints the time per change, the queries per change of all pages together, memory, and
which part of the server did the work. The pages run in the test without browsers, and
the test's clients, which stand in for the browsers, do most of the work. So the time
per change is far above what the server needs; compare runs with each other, not with
reality. Run it before and after a change to the board's pages or to what happens after
every change.

## A new language

French and Italian would bring the board to the rest of Switzerland. To add one, e.g.
French:

1. `mix gettext.merge priv/gettext --locale fr` creates `priv/gettext/fr/`.
2. Translate the `msgstr` in `priv/gettext/fr/LC_MESSAGES/default.po` and `errors.po`.
   Poedit or any text editor will do.
3. Add `fr` to `@locales` in `lib/emergency_response_web/plugs/locale.ex` (and to the
   browser language detection there), and `{"fr", "Français"}` to the language choice in
   `lib/emergency_response_web/live/board_live/settings_dialog.ex`.
4. `mix precommit`, then try the board, the check-in and a crew phone in the new language.

Only translating, without the code? Send the `.po` file in an issue; we put it in place.

## Releases

Merging is not releasing. Changes collect on `main`, under "Unreleased" in the changelog,
and reach servers and laptops only with the next version. Every release means a short
restart and an update of the standby laptops, so there is no release for every fix:

- **Right away**: a bug that can mislead people or lose data during an event, and security
  problems.
- **Everything else** waits until an update is worth it, for example once a month, or a
  week or two before an exercise, so that there is time to try it.
- **Not just before an exercise or a forecast storm**, except for what has to go out right
  away.

To release:

1. Note the changes in [CHANGELOG.md](CHANGELOG.md) and set the version in `mix.exs`.
2. After merging, tag `vX.Y.Z` and publish a GitHub release for it. The tag publishes the
   Docker image (`.github/workflows/image.yml`); the workflows refuse a tag that does not
   match `mix.exs`.
