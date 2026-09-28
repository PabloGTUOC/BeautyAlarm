#!/usr/bin/env bash
# Deploy the working tree on THIS machine to the NAS over SSH, without going
# through GitHub. Run it from the repository root:
#
#   ./scripts/push-to-nas.sh                 copy source, build on the NAS
#   ./scripts/push-to-nas.sh --build-here     cross-build here, ship the images
#   ./scripts/push-to-nas.sh --dry-run        show what would be copied
#   NAS=root@192.168.1.50 ./scripts/push-to-nas.sh
#
# Two ways to get the images, both valid:
#
#   default        copy the source and build on the NAS. Native, no emulation,
#                  and the transfer is under a megabyte. The NAS does the work.
#
#   --build-here   cross-build with buildx for the NAS's architecture, then
#                  stream the images over SSH. This machine does the work; the
#                  NAS needs no build toolchain. The backend compiles
#                  mysqlclient under emulation, so expect a minute or two, and
#                  the transfer is a few hundred megabytes rather than one.
#
# Either way the target architecture is detected from the NAS rather than
# assumed, and --build-here passes it to buildx explicitly.
#
# Never copied, because each would do damage:
#   .env       the NAS has its own, with its own passwords and COOKIE_SECURE=true
#   data/      this machine's MySQL files; copying them would overwrite the NAS database
#   backups/   the NAS keeps its own
#   node_modules, dist, caches — rebuilt inside the image anyway
set -euo pipefail

# Local settings, if present, override the defaults below. scripts/nas.env is
# gitignored: put the actual host in there rather than in this file, which is
# published. It is a plain shell fragment, e.g.
#   NAS=root@192.168.1.50
[ -f "$(dirname "$0")/nas.env" ] && . "$(dirname "$0")/nas.env"

NAS="${NAS:-root@nas}"
INSTALL_DIR="${INSTALL_DIR:-/srv/dev-disk-by-uuid-cccff270-64d8-4abd-bd78-a4bfdea7493b/docker-data/BeautyAlarm}"
PROXY_NETWORK="${PROXY_NETWORK:-proxy-network}"

bold() { printf '\033[1m%s\033[0m\n' "$1"; }
ok()   { printf '  \033[32m✓\033[0m %s\n' "$1"; }
die()  { printf '\033[31m✗ %s\033[0m\n' "$1" >&2; exit 1; }

DRY_RUN=""
BUILD_HERE=""
for arg in "$@"; do
    case "$arg" in
        --dry-run)    DRY_RUN="--dry-run" ;;
        --build-here) BUILD_HERE=1 ;;
        *) die "unknown option: $arg" ;;
    esac
done

[ -f docker-compose.yml ] && [ -d backend ] || die "run this from the repository root"

# Anything listed here is both skipped on the way over and protected from
# --delete on the far side, so the NAS keeps its own copy.
EXCLUDES=(
    # First match wins in rsync, so the template is rescued before the pattern
    # that would otherwise swallow it. The deploy script needs it to build the
    # NAS's own .env, and .gitignore makes the same exception for the same reason.
    --include '.env.example'
    # Local to this machine: the NAS has no use for how this machine reaches it.
    --exclude 'scripts/nas.env'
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
case "$REMOTE_ARCH" in
    x86_64|amd64)  PLATFORM=linux/amd64 ;;
    aarch64|arm64) PLATFORM=linux/arm64 ;;
    *) die "unrecognised NAS architecture '$REMOTE_ARCH'" ;;
esac
if [ -n "$BUILD_HERE" ]; then
    ok "NAS is $REMOTE_ARCH; cross-building $PLATFORM here (this machine is $(uname -m))"
else
    ok "NAS is $REMOTE_ARCH; building there natively"
fi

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

REMOTE_ENV="SKIP_FETCH=1 INSTALL_DIR='$INSTALL_DIR' PROXY_NETWORK='$PROXY_NETWORK'"

if [ -n "$BUILD_HERE" ]; then
    bold "Cross-building for $PLATFORM"
    docker buildx version >/dev/null 2>&1 || die "docker buildx is required for --build-here"

    # Two details that matter, both learned the hard way:
    #
    #  * `--output type=docker` writes exactly the requested platform. Building
    #    with --load and then `docker save` does not: on Docker's containerd
    #    image store a tag can hold an index of several platforms, and `load`
    #    resolves it against the *local* host, so an amd64 build round-tripped
    #    back as arm64.
    #  * The deploy tag is its own name, not beautyalarm-api:latest, so it can
    #    never collide with an image this machine built natively for itself.
    #    It is renamed to what compose expects on the far side.
    ARCH_TAG="${PLATFORM#linux/}"
    for svc in api web; do
        src="./backend"; [ "$svc" = web ] && src="./frontend"
        printf '  building %s...\n' "$svc"
        docker buildx build --platform "$PLATFORM" \
            -t "beautyalarm-deploy-$svc:$ARCH_TAG" \
            --output "type=docker,dest=-" "$src" \
            | gzip -1 | ssh "$NAS" 'gunzip | docker load' | sed 's/^/    /'
    done

    # Verify on the NAS, not here: this machine cannot see what actually landed.
    bold "Checking what landed"
    ssh "$NAS" "set -e
        for svc in api web; do
            got=\$(docker image inspect beautyalarm-deploy-\$svc:$ARCH_TAG --format '{{.Os}}/{{.Architecture}}')
            [ \"\$got\" = '$PLATFORM' ] || { echo \"\$svc loaded as \$got, expected $PLATFORM\" >&2; exit 1; }
            echo \"  beautyalarm-\$svc is \$got\"
            docker tag beautyalarm-deploy-\$svc:$ARCH_TAG beautyalarm-\$svc:latest
        done" || die "the images that arrived are the wrong architecture"
    ok "images loaded and tagged for compose"
    REMOTE_ENV="$REMOTE_ENV SKIP_BUILD=1"
fi

bold "Deploying on the NAS"
ssh -t "$NAS" "cd '$INSTALL_DIR' && $REMOTE_ENV bash scripts/deploy-nas.sh"
