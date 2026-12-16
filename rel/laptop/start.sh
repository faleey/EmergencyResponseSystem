#!/bin/bash
# Starts Einsatzlage on this computer, for the command post's own network, and opens
# it in the browser. Phones and tablets in the same network reach it as well.
# Stop it with Ctrl+C or by closing this window.
#
# The data is kept outside this folder, so a new version can simply replace it.
# Settings: uncomment and change the lines further down, or set them before starting.

cd "$(dirname "$0")" || exit 1

data="${EINSATZLAGE_DATA:-$HOME/Einsatzlage}"
mkdir -p "$data" || exit 1

export DATABASE_PATH="${DATABASE_PATH:-$data/einsatzlage.db}"
export PORT="${PORT:-4000}"
export PUBLIC_PORT="$PORT" PUBLIC_SCHEME=http PHX_HOST=localhost
export PHX_SERVER=true RELEASE_DISTRIBUTION=none

# Shared PIN every device must enter once:
# export ACCESS_PIN=4711
# Backups on a USB stick, an existing folder (default: backups next to the data):
# export BACKUP_DIR=/Volumes/USB/einsatzlage

echo "Einsatzlage: http://localhost:$PORT"
echo "Data: $DATABASE_PATH"
echo "Stop with Ctrl+C or by closing this window."

if [ -z "$EINSATZLAGE_NO_BROWSER" ]; then
  (
    for _ in $(seq 60); do
      if (exec 3<>"/dev/tcp/127.0.0.1/$PORT") 2>/dev/null; then
        if command -v open >/dev/null; then open "http://localhost:$PORT"; else xdg-open "http://localhost:$PORT"; fi
        exit
      fi
      sleep 1
    done
  ) &
fi

exec bin/emergency_response start
