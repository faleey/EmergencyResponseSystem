# Security

This board is used during real emergencies, so security problems matter to us.

## Reporting a vulnerability

Please do **not** open a public issue. Report it privately instead:
[Report a vulnerability](https://github.com/faleey/EmergencyResponseSystem/security/advisories/new)
(GitHub's private vulnerability reporting).

Please include what is affected (board on the internet, command post network, crew
phones), how to reproduce it and what an attacker could do with it. You will get an
answer within a week. Once a fix is released, the advisory is published, with credit
to you if you want.

## Supported versions

Only the latest release and `main` get fixes. Operators should update with
`docker compose pull && docker compose up -d` (see the README).

## Checks

Every pull request, and every Monday for the dependencies, CI runs
[Sobelow](https://github.com/sobelow/sobelow) on the code (`.sobelow-conf`; `mix precommit`
runs it as well), `mix deps.audit` against the known vulnerabilities of the dependencies
and `mix hex.audit` against retired packages. Pages send a Content Security Policy:
scripts only from the board itself, connections only to the board, and no embedding in
other sites.

## Scope

In scope, for example: getting at a board without a login, reading or changing another
board on the same server, getting at the operator's overview (`/operator`) without its
password, a withdrawn login, device link or standby key that keeps working, a standby key that
fetches another board's copy, getting past phone
approval, getting past the limit for wrong passwords, and cross-site scripting.

Known and documented, so not a vulnerability: in the command post's own network the
board is served over plain HTTP, and the operator of a server can read all its boards.
