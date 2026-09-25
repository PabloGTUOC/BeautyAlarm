#!/usr/bin/env bash
# Deploy BeautyAlarm on an OpenMediaVault NAS, behind an existing reverse proxy.
#
#   curl -fsSL https://raw.githubusercontent.com/PabloGTUOC/BeautyAlarm/main/scripts/deploy-nas.sh | bash
# or, from a clone:
#   ./scripts/deploy-nas.sh
#
# Safe to re-run: it never overwrites an existing .env, never regenerates VAPID
# keys, and never touches the database. Re-running after `git pull` is the
# supported way to update.
#
# SKIP_FETCH=1 skips the clone/pull and uses whatever source is already in
# INSTALL_DIR. That is how scripts/push-to-nas.sh drives it after rsyncing the
# working tree from a laptop, for deploying code that is not in the remote yet.
#
# SKIP_BUILD=1 expects the images to be present already, loaded by
# push-to-nas.sh --build-here after cross-building them on the laptop.
#
# What it does NOT do: create accounts (you do that in the app), configure Nginx
# Proxy Manager (it prints the exact fields), or open any port.
set -euo pipefail

INSTALL_DIR="${INSTALL_DIR:-/srv/dev-disk-by-uuid-cccff270-64d8-4abd-bd78-a4bfdea7493b/docker-data/BeautyAlarm}"
PROXY_NETWORK="${PROXY_NETWORK:-proxy-network}"
REPO="${REPO:-https://github.com/PabloGTUOC/BeautyAlarm.git}"
# The alias Nginx Proxy Manager forwards to; must match docker-compose.proxy.yml.
WEB_ALIAS="beautyalarm-web"
# MySQL runs as this uid inside the official image. OMV shared folders often
# carry ACLs it cannot write through, so the data directory is handed to it.
MYSQL_UID=999

bold() { printf '\033[1m%s\033[0m\n' "$1"; }
ok()   { printf '  \033[32m✓\033[0m %s\n' "$1"; }
warn() { printf '  \033[33m!\033[0m %s\n' "$1"; }
die()  { printf '\033[31m✗ %s\033[0m\n' "$1" >&2; exit 1; }

# --- 1. Preconditions -------------------------------------------------------
bold "Checking the host"

command -v docker >/dev/null || die "docker is not installed"
docker compose version >/dev/null 2>&1 || die "docker compose v2 is required (got v1 or nothing)"
ok "docker $(docker --version | awk '{print $3}' | tr -d ,), compose $(docker compose version --short)"

[ "$(id -u)" -eq 0 ] || warn "not running as root; chown of the database directory may fail"

case "$(uname -m)" in
    x86_64|amd64) ok "architecture $(uname -m)" ;;
    *) warn "architecture $(uname -m): mysql:8.0 publishes no image for some ARM variants" ;;
esac

docker network inspect "$PROXY_NETWORK" >/dev/null 2>&1 \
    || die "docker network '$PROXY_NETWORK' does not exist. Set PROXY_NETWORK to the one your reverse proxy is on (docker network ls)."
ok "proxy network '$PROXY_NETWORK' exists"

# Name the neighbours, so a typo in PROXY_NETWORK is obvious rather than a 502 later.
NEIGHBOURS="$(docker network inspect "$PROXY_NETWORK" -f '{{range .Containers}}{{.Name}} {{end}}' 2>/dev/null || true)"
if [ -n "${NEIGHBOURS// /}" ]; then
    ok "already on it: $NEIGHBOURS"
    echo "$NEIGHBOURS" | grep -qi 'nginx\|proxy\|traefik\|swag' \
        || warn "no container here looks like a reverse proxy; check PROXY_NETWORK"
else
    warn "that network has no containers attached; check PROXY_NETWORK"
fi

# --- 2. Code ----------------------------------------------------------------
bold "Fetching the code"

if [ -n "${SKIP_FETCH:-}" ]; then
    [ -d "$INSTALL_DIR" ] || die "SKIP_FETCH is set but $INSTALL_DIR does not exist"
    [ -f "$INSTALL_DIR/docker-compose.yml" ] || die "no docker-compose.yml in $INSTALL_DIR; was the source copied?"
    ok "using the source already in $INSTALL_DIR (SKIP_FETCH)"
elif [ -d "$INSTALL_DIR/.git" ]; then
    git -C "$INSTALL_DIR" pull --ff-only
    ok "updated $INSTALL_DIR"
else
    mkdir -p "$(dirname "$INSTALL_DIR")"
    git clone "$REPO" "$INSTALL_DIR"
    ok "cloned into $INSTALL_DIR"
fi
cd "$INSTALL_DIR"

# --- 3. Configuration -------------------------------------------------------
bold "Configuration"

gen() { python3 -c "import secrets; print(secrets.token_urlsafe(24))"; }

if [ -f .env ]; then
    ok ".env already exists, left untouched"
else
    umask 077                      # secrets: owner-readable only, from birth
    cp .env.example .env
    python3 - "$PROXY_NETWORK" "$INSTALL_DIR" "$(gen)" "$(gen)" <<'PY'
import re, sys, pathlib
network, install_dir, db_pw, root_pw = sys.argv[1:5]
p = pathlib.Path(".env"); t = p.read_text()

def put(key, value):
    global t
    pattern = rf'(?m)^#?\s*{re.escape(key)}=.*$'
    line = f"{key}={value}"
    t = re.sub(pattern, line, t) if re.search(pattern, t) else t + f"\n{line}\n"

put("COMPOSE_FILE", "docker-compose.yml:docker-compose.proxy.yml")
# Pinned so image tags are predictable (beautyalarm-api, beautyalarm-web)
# whatever the directory is called. push-to-nas.sh --build-here relies on it.
put("COMPOSE_PROJECT_NAME", "beautyalarm")
put("PROXY_NETWORK", network)
put("MYSQL_PASSWORD", db_pw)
put("MYSQL_ROOT_PASSWORD", root_pw)
put("DB_DATA_PATH", f"{install_dir}/data/mysql")
# Reached over HTTPS through the proxy, so the session cookie must be Secure.
put("COOKIE_SECURE", "true")
# Open until the household has signed up; step 6 of DEPLOY.md closes it.
put("ALLOW_REGISTRATION", "true")
p.write_text(t)
PY
    chmod 600 .env
    ok "wrote .env with generated database passwords"
    ok "COMPOSE_FILE pins the production + proxy files, so no command needs a flag"
fi

# VAPID keys identify this server to the push services. Regenerating them
# invalidates every existing subscription, so only ever fill them in once.
if grep -q '^VAPID_PRIVATE_KEY=.\+' .env; then
    ok "VAPID keys already set, left untouched"
else
    bold "Generating Web Push keys"
    [ -n "${SKIP_BUILD:-}" ] || docker compose build api >/dev/null
    # --entrypoint python: the image's entrypoint migrates first, and there is
    # no database yet at this point.
    KEYS="$(docker compose run --rm --no-deps --entrypoint python api scripts/generate_vapid_keys.py)"
    python3 - "$KEYS" <<'PY'
import re, sys, pathlib
p = pathlib.Path(".env"); t = p.read_text()
for line in sys.argv[1].splitlines():
    if "=" in line and line.startswith("VAPID"):
        k, v = line.split("=", 1)
        t = re.sub(rf'(?m)^{k}=.*$', f'{k}={v}', t)
p.write_text(t)
PY
    ok "VAPID keypair written to .env"
fi

# --- 4. Storage -------------------------------------------------------------
bold "Storage"

DB_PATH="$(grep -E '^DB_DATA_PATH=' .env | cut -d= -f2-)"
mkdir -p "$DB_PATH"
if chown -R "$MYSQL_UID:$MYSQL_UID" "$DB_PATH" 2>/dev/null; then
    ok "$DB_PATH owned by uid $MYSQL_UID"
else
    warn "could not chown $DB_PATH; if MySQL exits on startup, run: chown -R $MYSQL_UID:$MYSQL_UID '$DB_PATH'"
fi
case "$(df -PT "$DB_PATH" 2>/dev/null | awk 'NR==2{print $2}')" in
    nfs*|cifs|smb*|fuse*) die "$DB_PATH is on a network filesystem. MySQL needs real file locking; use a local data disk." ;;
esac
mkdir -p backups && ok "backups/ ready"

# --- 5. Start ---------------------------------------------------------------
bold "Starting the stack"

docker compose config >/dev/null || die "compose configuration is invalid"
if [ -n "${SKIP_BUILD:-}" ]; then
    # Images were cross-built on the laptop and loaded; --no-build makes a
    # missing one an immediate, obvious failure rather than a silent rebuild
    # that would produce the wrong architecture or stale code.
    docker compose up -d --no-build
    ok "containers up from the pre-loaded images"
else
    docker compose up -d --build
    ok "containers up"
fi

printf '  waiting for the API'
for i in $(seq 1 60); do
    # 127.0.0.1, not localhost: the container resolves localhost to ::1 as well,
    # busybox wget tries that first, and nginx listens on IPv4 only.
    if docker compose exec -T web wget -qO- http://127.0.0.1/api/healthz 2>/dev/null | grep -q '"database":"ok"'; then
        printf '\n'; ok "healthz reports the database is reachable"; break
    fi
    [ "$i" -eq 60 ] && { printf '\n'; docker compose logs --tail 40 api; die "API did not become healthy in 120s"; }
    printf '.'; sleep 2
done

docker compose exec -T api sh -c 'true' 2>/dev/null && \
    docker compose logs api 2>/dev/null | grep -q 'scheduler: started' && ok "notification scheduler running" \
    || warn "scheduler not started (VAPID keys missing?)"

# --- 6. What is left for a human --------------------------------------------
cat <<EOF

$(bold "Nginx Proxy Manager — add a Proxy Host")

  Domain Names           beauty.<your-domain>
  Scheme                 http
  Forward Hostname / IP  $WEB_ALIAS
  Forward Port           80
  Cache Assets           OFF   <- a cache in front of a service worker pins
                                  clients to an old build
  Block Common Exploits  on
  Websockets Support     off

$(bold "Cloudflare")

  Add a public hostname on your existing tunnel for beauty.<your-domain>,
  pointing at nginx-proxy-manager exactly as your other hosts do.
  Then put Access in front of it: Zero Trust -> Access -> Applications.

$(bold "Then")

  1. Open https://beauty.<your-domain> and register one account per person.
  2. Set ALLOW_REGISTRATION=false in .env and run: docker compose up -d api
  3. On each phone: open the site, Add to Home Screen (required on iOS for
     push), then Settings -> Notifications -> Turn on -> Send test.
  4. Nightly backup:
     15 3 * * * cd $INSTALL_DIR && ./scripts/backup.sh >> backup.log 2>&1

  Full runbook: $INSTALL_DIR/DEPLOY.md
EOF
