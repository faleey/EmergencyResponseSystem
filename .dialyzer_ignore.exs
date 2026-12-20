# Findings of `mix dialyzer` that are not mistakes, each with its reason.
[
  # Code that Gettext generates for plural forms (`use Gettext.Backend`); Elixir 1.20's
  # stricter check of opaque types trips over it. Nothing of ours to change.
  {"lib/emergency_response_web/gettext.ex", :call_without_opaque},
  # `to_text/1` has a last clause for a reason that is neither an atom nor a text. By
  # the types of SQLite's and the file functions it cannot happen; it stays, so that an
  # unexpected error while making a backup is reported and does not crash the report.
  {"lib/emergency_response/backup.ex", :pattern_match_cov}
]
