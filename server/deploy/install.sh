#!/usr/bin/env bash
# Installs or updates the Arena server on a Debian/Ubuntu VDS (server/deploy/README.md). deploy_server.ps1 uploads this
# folder with the published server (linux-x64, self-contained) to /tmp/arena-upload and runs, as root:
#   bash /tmp/arena-upload/install.sh <public host name>
#
# Idempotent: the first run creates the "arena" system user, /var/lib/arena (database) and /etc/arena/arena.env with
# a freshly generated JWT secret; later runs only replace the program files and keep the database and the secret, so
# players stay signed in across updates. The previous program folder is kept as /opt/arena/server.old, and a copy of
# the database is kept in /var/backups/arena/<UTC time>/ (the newest 10) before the program is replaced: the new
# program migrates the database when it starts, and a failed copy stops the deploy with the old program running.
# Every run also makes sure the client update package folders exist (root-owned, readable by the service, filled by
# publish_client_package.ps1 / install_client_package.sh) and that arena.env points the server at them: packages/ for
# the 64-bit client and, since the 32-bit release (2026-09-26), packages-x86_32/ served for ?arch=x86_32 only
# (ARENA_Client__PackageDirectoryX86_32). packages/ also holds release_notes.json (GET /api/client/notes), placed by
# install_client_package.sh for both architectures.
set -euo pipefail

HOST="${1:?usage: install.sh <public host name>}"
UPLOAD=/tmp/arena-upload
APP=/opt/arena/server
DATA=/var/lib/arena
ETC=/etc/arena
CLIENT=/var/lib/arena-client
PACKAGES=$CLIENT/packages
PACKAGES32=$CLIENT/packages-x86_32
BACKUPS=/var/backups/arena
WORKER=/opt/arena/bot-worker
# How many database copies are kept; the oldest go first. ASSUMPTION: 10.
KEEP_BACKUPS=10

log() { printf '\n== %s\n' "$*"; }

# Sets KEY=VALUE in arena.env - the line replaced when the key is there, appended otherwise - keeping the file
# root-only. Returns 0 when the file changed, 1 when it already said so.
ensure_env() {
  local key="$1" value="$2" file="$ETC/arena.env"
  if grep -qxF "$key=$value" "$file"; then return 1; fi
  if grep -q "^$key=" "$file"; then
    sed -i "s|^$key=.*|$key=$value|" "$file"
  else
    printf '%s=%s\n' "$key" "$value" >> "$file"
  fi
  chmod 600 "$file"
  return 0
}

# Sets KEY=VALUE in arena.env only when the key is not there yet, so an operator's later edit survives the next deploy
# (the bot settings: turning bots off by hand must stay off).
default_env() {
  local key="$1" value="$2" file="$ETC/arena.env"
  if grep -q "^$key=" "$file"; then return 0; fi
  printf '%s=%s\n' "$key" "$value" >> "$file"
  chmod 600 "$file"
}

# Copies the database - arena.db and, when present, its -wal and -shm files - to $BACKUPS/<UTC time>/ and keeps the newest
# $KEEP_BACKUPS of those. Called with the service stopped: the server runs SQLite in WAL mode, where recent commits sit in
# the -wal file, so the files are one consistent copy only while nothing writes to them. No database yet (the first
# install) is nothing to back up. Anything else that goes wrong returns 1 and the caller stops the deploy. Every step is
# checked on its own: this runs inside "||", where "set -e" does not apply.
# To restore: systemctl stop arena; rm -f /var/lib/arena/arena.db*; cp -p $BACKUPS/<time>/arena.db* /var/lib/arena/;
# systemctl start arena
backup_database() {
  local db="$DATA/arena.db" stamp tmp dest f old
  if [ ! -f "$db" ]; then
    echo "no database in $DATA yet; nothing to back up"
    return 0
  fi
  if systemctl is-active --quiet arena; then
    echo "the arena service is still running; a live database is not copied" >&2
    return 1
  fi
  stamp="$(date -u +%Y%m%dT%H%M%SZ)" || return 1
  mkdir -p "$BACKUPS" || return 1
  chmod 700 "$BACKUPS" || return 1
  # A copy is built in a hidden folder and renamed once complete, so an interrupted run never leaves half a backup that
  # looks like one (or that counts towards the newest $KEEP_BACKUPS).
  rm -rf "$BACKUPS"/.partial.*
  tmp="$(mktemp -d "$BACKUPS/.partial.XXXXXX")" || return 1
  for f in "$db" "$db-wal" "$db-shm"; do
    [ -f "$f" ] || continue
    if ! cp -p "$f" "$tmp/" || ! cmp -s "$f" "$tmp/$(basename "$f")"; then
      echo "could not copy $f to $tmp" >&2
      rm -rf "$tmp"
      return 1
    fi
  done
  dest="$BACKUPS/$stamp"
  if [ -e "$dest" ]; then dest="$dest.$$"; fi
  if ! mv -T "$tmp" "$dest"; then
    rm -rf "$tmp"
    return 1
  fi
  echo "database copied to $dest ($(du -sh "$dest" | cut -f1)); the newest $KEEP_BACKUPS are kept"
  # Folders named by their UTC time sort oldest first. Failing to remove an old copy is reported, not fatal.
  find "$BACKUPS" -mindepth 1 -maxdepth 1 -type d -name '[0-9]*Z*' | sort | head -n "-$KEEP_BACKUPS" | while IFS= read -r old; do
    if [ "$old" != "$dest" ]; then rm -rf -- "$old" || echo "could not remove the old backup $old" >&2; fi
  done
  return 0
}
export DEBIAN_FRONTEND=noninteractive

if ! command -v curl >/dev/null 2>&1 || ! command -v gpg >/dev/null 2>&1; then
  log "packages (curl, gnupg)"
  apt-get update -q
  apt-get install -y -q curl gnupg ca-certificates
fi

log "user and folders"
id arena >/dev/null 2>&1 || useradd --system --home-dir "$DATA" --no-create-home --shell /usr/sbin/nologin arena
install -d -o root -g root -m 755 /opt/arena
install -d -o arena -g arena -m 700 "$DATA"
install -d -o root -g root -m 700 "$ETC"

if [ ! -f "$ETC/arena.env" ]; then
  log "settings (new JWT secret)"
  secret="$(head -c 48 /dev/urandom | base64 | tr -d '\n')"
  # The file is created root-only (600) from the start; no umask change, which would leak into every later file
  # (apt's sandboxed verifier and the caddy user must still read the keyring and the Caddyfile).
  install -m 600 -o root -g root /dev/null "$ETC/arena.env"
  cat >> "$ETC/arena.env" <<EOF
# Arena server settings (server/README.md "Configuration"); ARENA_<Section>__<Key> overrides appsettings.json.
ASPNETCORE_ENVIRONMENT=Production
DOTNET_ENVIRONMENT=Production
ARENA_Urls=http://127.0.0.1:5000
ARENA_Database__Path=$DATA/arena.db
ARENA_Jwt__Secret=$secret
# Battles award no XP yet, so without this no fresh account could create a battle (server/README.md).
ARENA_Battles__AllowRecruitCreate=true
DOTNET_CLI_TELEMETRY_OPTOUT=1
EOF
  chmod 600 "$ETC/arena.env"
fi

log "client update packages ($PACKAGES, $PACKAGES32)"
# Root-owned and world-readable: the service reads the packages (ProtectSystem=strict leaves it read-only) but can
# never change what players download. arena.service's ReadOnlyPaths=-/var/lib/arena-client covers both roots.
install -d -o root -g root -m 755 "$CLIENT" "$PACKAGES" "$PACKAGES32"
ensure_env ARENA_Client__PackageDirectory "$PACKAGES" || true
ensure_env ARENA_Client__PackageDirectoryX86_32 "$PACKAGES32" || true

log "program files"
rm -rf "$APP.new"
cp -a "$UPLOAD/server" "$APP.new"
chown -R root:root "$APP.new"
chmod -R u=rwX,go=rX "$APP.new"
chmod 755 "$APP.new/Arena.Server"

# The bot physics worker (bot plan phase 19): a Godot export built by server/deploy/build_bot_worker.ps1 with its map data
# (maps/: the maps' XML files) and tank models. Proved here, as the service user, BEFORE anything is
# replaced: a worker that cannot load the maps or that
# reads other tank models than the development tree's stops the deploy with the old program still running.
WITH_WORKER=0
if [ -f "$UPLOAD/bot-worker-linux-x64.tar.gz" ]; then
  WITH_WORKER=1
  log "bot worker ($WORKER)"
  rm -rf "$WORKER.new"
  install -d -o root -g root -m 755 "$WORKER.new"
  tar -xzf "$UPLOAD/bot-worker-linux-x64.tar.gz" -C "$WORKER.new"
  # The tarball is made on Windows: it carries no execute bit and world-writable modes, normalised here.
  chown -R root:root "$WORKER.new"
  chmod -R u=rwX,go=rX "$WORKER.new"
  chmod 755 "$WORKER.new/ArenaBotWorker.x86_64"
  expected="$(cat "$WORKER.new/selftest.expected")"
  for map in Garadoki/map_garadoki.xml Garadoki/map_garadoki_winter.xml; do
    selflog="/tmp/arena-selftest-$$.log"
    out="$(runuser -u arena -- env -i HOME="$DATA" PATH=/usr/bin:/bin ARENA_BOT_SELFTEST="$map" \
      ARENA_BOT_MAPS="$WORKER.new/maps" ARENA_BOT_TANK_GLTF="$WORKER.new/tanks_gltf" \
      "$WORKER.new/ArenaBotWorker.x86_64" --headless --log-file "$selflog" 2>&1)" || true
    rm -f "$selflog"
    line="$(printf '%s\n' "$out" | grep -a '^BOT_SELFTEST ' | tail -1 || true)"
    fingerprint="$(printf '%s' "$line" | sed -n 's/.*"fingerprint":"\([0-9a-f]*\)".*/\1/p')"
    if ! printf '%s' "$line" | grep -q '"ok":true' || [ "$fingerprint" != "$expected" ]; then
      printf '%s\n' "$out" | tail -20 >&2
      echo "BOT WORKER SELFTEST FAILED on $map (fingerprint '$fingerprint', expected '$expected'): nothing was replaced." >&2
      rm -rf "$WORKER.new"
      exit 1
    fi
    echo "bot worker selftest ok: $map"
  done
fi
systemctl stop arena 2>/dev/null || true
log "database backup ($BACKUPS)"
backup_database || {
  echo "DATABASE BACKUP FAILED: nothing was replaced; the old program is started again and the deploy is stopped." >&2
  systemctl start arena 2>/dev/null || true
  exit 1
}
rm -rf "$APP.old"
if [ -d "$APP" ]; then mv "$APP" "$APP.old"; fi
mv "$APP.new" "$APP"

if [ "$WITH_WORKER" = 1 ]; then
  rm -rf "$WORKER.old"
  if [ -d "$WORKER" ]; then mv "$WORKER" "$WORKER.old"; fi
  mv "$WORKER.new" "$WORKER"
  # Bots fill the one permanent battle (Sandbox Summer DM; owner decision of 2026-10-04, the server's built-in default list in
  # PermanentBattlesOptions.cs); /addbot stays off on the public server (a bot kill pays into the battle fund).
  # Added only when missing: whoever turns bots off later keeps them off across deploys. Bots__MaxSimulations 24 dates from the
  # twenty permanent battles; it is only a ceiling now (one worker runs), and an existing arena.env keeps whatever it holds.
  default_env ARENA_Bots__Enabled true
  default_env ARENA_Bots__AddBotCommand false
  default_env ARENA_Bots__WorkerExecutable "$WORKER/ArenaBotWorker.x86_64"
  default_env ARENA_Bots__MaxSimulations 24
  default_env ARENA_Bots__LogDirectory "$DATA/bot-worker-logs"
  default_env ARENA_PermanentBattles__Enabled true
fi

log "service"
install -m 644 "$UPLOAD/arena.service" /etc/systemd/system/arena.service
systemctl daemon-reload
systemctl enable arena >/dev/null
systemctl restart arena
for _ in $(seq 1 30); do
  if curl -fsS http://127.0.0.1:5000/health >/dev/null 2>&1; then break; fi
  sleep 1
done
curl -fsS http://127.0.0.1:5000/health >/dev/null || { journalctl -u arena -n 60 --no-pager; echo "arena did not answer /health"; exit 1; }
echo "arena is up on 127.0.0.1:5000"

log "caddy (HTTPS)"
if ! command -v caddy >/dev/null 2>&1; then
  # A half-configured repository from an earlier, interrupted run would make every apt-get update fail.
  rm -f /etc/apt/sources.list.d/caddy-stable.list
  apt-get update -q
  apt-get install -y -q debian-keyring debian-archive-keyring apt-transport-https curl gnupg
  curl -1sLf https://dl.cloudsmith.io/public/caddy/stable/gpg.key | gpg --dearmor --yes -o /usr/share/keyrings/caddy-stable-archive-keyring.gpg
  curl -1sLf https://dl.cloudsmith.io/public/caddy/stable/debian.deb.txt > /etc/apt/sources.list.d/caddy-stable.list
  # apt verifies signatures as the unprivileged _apt user: the keyring must be world-readable.
  chmod 644 /usr/share/keyrings/caddy-stable-archive-keyring.gpg /etc/apt/sources.list.d/caddy-stable.list
  apt-get update -q
  apt-get install -y -q caddy
fi
mkdir -p /etc/caddy/sites
sed "s/{{HOST}}/$HOST/g" "$UPLOAD/Caddyfile" > /etc/caddy/Caddyfile
chmod 644 /etc/caddy/Caddyfile
caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile >/dev/null
systemctl enable caddy >/dev/null
systemctl reload caddy 2>/dev/null || systemctl restart caddy

log "firewall"
if command -v ufw >/dev/null 2>&1 && ufw status | grep -q "Status: active"; then
  ufw allow OpenSSH >/dev/null
  ufw allow 80/tcp >/dev/null
  ufw allow 443/tcp >/dev/null
  echo "ufw: 22, 80, 443 open"
else
  echo "ufw not active; the server itself listens on loopback only"
fi

rm -rf "$UPLOAD"
log "done: https://$HOST"
