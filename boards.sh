#!/usr/bin/env bash
# Runs one separate board per fire brigade on this server. See "Run on the internet"
# in README.md.
set -euo pipefail
cd "$(dirname "$0")"

# Only the files in boards/ count, not what happens to be set in this shell.
unset PHX_HOST ACCESS_PIN TZ COMPOSE_PROJECT_NAME COMPOSE_FILE

usage() {
  cat <<'TEXT'
./boards.sh up              build, then start or update all boards and the proxy
./boards.sh up <name>...    the same, but leave the other boards alone
./boards.sh list            show the boards and whether they are running
./boards.sh <name> <...>    docker compose for one board, e.g. ./boards.sh north logs app
TEXT
}

fail() {
  echo "$*" >&2
  exit 1
}

names() {
  local file
  for file in boards/*.env; do
    [ -e "$file" ] && basename "$file" .env
  done
  return 0
}

host() { sed -n "s/^PHX_HOST=[\"']\{0,1\}\([^\"' ]*\).*/\1/p" "boards/$1.env" | tail -n 1; }

board() {
  local name=$1
  shift
  docker compose -p "board-$name" --env-file "boards/$name.env" "$@"
}

proxy() { docker compose -p boards-proxy -f proxy/docker-compose.yml "$@"; }

known() { [ -f "boards/$1.env" ] || fail "There is no boards/$1.env"; }

check() {
  local name address seen=" "
  [ -n "$(names)" ] || fail "No board yet: copy boards/board.env.example to boards/<name>.env"
  for name in $(names); do
    [[ $name =~ ^[a-z0-9][a-z0-9-]*$ ]] || fail "boards/$name.env: use only a-z, 0-9 and - in the name"
    [[ $name != up && $name != list ]] || fail "boards/$name.env: this name is reserved"
    address=$(host "$name")
    [[ $address =~ ^[A-Za-z0-9.-]+$ ]] || fail "boards/$name.env: PHX_HOST is missing or not a host name"
    [[ $seen != *" $address "* ]] || fail "boards/$name.env: $address is already used by another board"
    seen="$seen$address "
  done
}

update_proxy() {
  local name new
  new=$(for name in $(names); do
    printf '%s {\n\treverse_proxy board-%s:4000\n}\n' "$(host "$name")" "$name"
  done)
  mkdir -p proxy/config
  # Reloading interrupts the live connections for a moment, so only when needed.
  if [ "$new" != "$(cat proxy/config/Caddyfile 2>/dev/null)" ]; then
    printf '%s\n' "$new" > proxy/config/Caddyfile
    proxy up -d
    proxy exec -T proxy caddy reload --config /etc/caddy/Caddyfile
  else
    proxy up -d
  fi
}

up() {
  local name first
  check
  for name in "$@"; do known "$name"; done
  [ $# -gt 0 ] || set -- $(names)
  docker network inspect boards-web >/dev/null 2>&1 || docker network create boards-web >/dev/null
  first=$1
  board "$first" build
  for name in "$@"; do board "$name" up -d --no-build; done
  update_proxy
}

case "${1:-}" in
  up)
    shift
    up "$@"
    ;;
  list)
    for name in $(names); do
      state=$(board "$name" ps --format '{{.Status}}' app 2>/dev/null || true)
      printf '%-20s https://%-35s %s\n' "$name" "$(host "$name")" "${state:-not running}"
    done
    ;;
  "" | -h | --help) usage ;;
  *)
    name=$1
    shift
    known "$name"
    [ $# -gt 0 ] || fail "$(usage)"
    board "$name" "$@"
    ;;
esac
