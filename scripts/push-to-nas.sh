#!/usr/bin/env bash
# Deploy the working tree on THIS machine to the NAS over SSH, without going
# through GitHub. Run it from the repository root:
#
#   ./scripts/push-to-nas.sh                 deploy
#   ./scripts/push-to-nas.sh --dry-run       show what would be copied
#   NAS=root@192.168.1.50 ./scripts/push-to-nas.sh
#
# Source is copied and built on the NAS, not built here and shipped: this
# machine is arm64 and the NAS is x86_64, so locally built images would not run
# there, and mysqlclient compiles natively during the build.
#
# Never copied, because each would do damage:
#   .env       the NAS has its own, with its own passwords and COOKIE_SECURE=true
#   data/      this machine's MySQL files; copying them would overwrite the NAS database
#   backups/   the NAS keeps its own
#   node_modules, dist, caches — rebuilt inside the image anyway
set -euo pipefail

NAS="${NAS:-root@nas}"
INSTALL_DIR="${INSTALL_DIR:-/srv/dev-disk-by-uuid-cccff270-64d8-4abd-bd78-a4bfdea7493b/docker-data/BeautyAlarm}"
PROXY_NETWORK="${PROXY_NETWORK:-proxy-network}"
DRY_RUN=""
[ "${1:-}" = "--dry-run" ] && DRY_RUN="--dry-run"

bold() { printf '\033[1m%s\033[0m\n' "$1"; }
ok()   { printf '  \033[32m✓\033[0m %s\n' "$1"; }
die()  { printf '\033[31m✗ %s\033[0m\n' "$1" >&2; exit 1; }

[ -f docker-compose.yml ] && [ -d backend ] || die "run this from the repository root"

# Anything listed here is both skipped on the way over and protected from
# --delete on the far side, so the NAS keeps its own copy.
EXCLUDES=(
    # First match wins in rsync, so the template is rescued before the pattern
    # that would otherwise swallow it. The deploy script needs it to build the
    # NAS's own .env, and .gitignore makes the same exception for the same reason.
    --include '.env.example'
    --exclude '.git/'
    --exclude '.env'
    --exclude '.env.*'
    --exclude 'data/'
    --exclude 'backups/'
    --exclude 'node_modules/'
    --exclude 'dist/'
    --exclude '__pycache__/'
    --exclude '*.pyc'
    --exclude '.pytest_cache/'
    --exclude '.venv/'
    --exclude '.DS_Store'
    --exclude '.idea/'
    --exclude '.vscode/'
)

bold "Checking the connection"
ssh -o BatchMode=yes -o ConnectTimeout=10 "$NAS" true 2>/dev/null \
    || die "cannot ssh to $NAS without a password. Set up a key, or set NAS=user@host."
ok "ssh to $NAS works"

REMOTE_ARCH="$(ssh "$NAS" 'uname -m')"
ok "NAS architecture: $REMOTE_ARCH (building there, so this machine's $(uname -m) does not matter)"

ssh "$NAS" 'command -v rsync >/dev/null' \
    || die "rsync is not installed on the NAS. Install it (apt install rsync) or deploy from git instead."

bold "Copying the working tree"
[ -n "$DRY_RUN" ] && printf '  (dry run: nothing will be written)\n'

ssh "$NAS" "mkdir -p '$INSTALL_DIR'"
# --delete removes files deleted locally, but rsync protects excluded paths from
# deletion, so the NAS keeps its .env, its database and its backups.
rsync -az --delete $DRY_RUN "${EXCLUDES[@]}" \
    -e ssh ./ "$NAS:$INSTALL_DIR/" \
    ${DRY_RUN:+--itemize-changes}

if [ -n "$DRY_RUN" ]; then
    printf '\n'
    bold "Dry run finished. Nothing was copied and nothing was started."
    exit 0
fi
ok "source at $NAS:$INSTALL_DIR"

bold "Deploying on the NAS"
ssh -t "$NAS" "cd '$INSTALL_DIR' && SKIP_FETCH=1 INSTALL_DIR='$INSTALL_DIR' PROXY_NETWORK='$PROXY_NETWORK' bash scripts/deploy-nas.sh"
