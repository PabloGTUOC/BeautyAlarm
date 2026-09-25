# Deploying to a NAS

Written for **OpenMediaVault with SSH and Docker Compose v2**, behind an
existing **Nginx Proxy Manager** container, reached through a **Cloudflare
Tunnel** that already terminates at that proxy. Everything runs on your
hardware; the only third parties are Cloudflare and the browser vendor's push
service.

```
Internet → Cloudflare → cloudflared → Nginx Proxy Manager → web (nginx) → api → db
              (yours, already running)        │                    │
                                              └── shared docker network
```

Three containers of our own: MySQL, the FastAPI API, and an nginx that serves
the PWA and proxies `/api/` to the API. The API publishes no port at all; only
nginx is reachable, and only from your proxy.

**The `cloudflared` service in `docker-compose.yml` stays unused.** It sits
behind a profile and only starts with `--profile tunnel`, which you will not
use, because your own tunnel already fronts NPM.

---

## 1. Before you start

* **x86_64** (specs.md §8 assumes an AMD Ryzen box). On ARM the images build,
  but `mysql:8.0` has no official 32-bit ARM build.
* **Docker Compose v2** — `docker compose version` should print v2.x, not v1.
  On OMV this comes from omv-extras' Docker plugin.
* **~2 GB free** for images, plus the database, which will stay tiny.
* Your NPM container's **docker network name**, from step 2.

## 2a. Deploying from your laptop instead of from GitHub

If the code you want on the NAS is on your machine and not pushed yet, skip the
clone entirely:

```bash
./scripts/push-to-nas.sh --dry-run      # see exactly what would be copied
./scripts/push-to-nas.sh                # copy source, build on the NAS
./scripts/push-to-nas.sh --build-here   # cross-build here, ship the images
```

Both work; pick by where you want the CPU time spent.

| | default | `--build-here` |
|---|---|---|
| Builds on | the NAS, natively | this machine, via buildx |
| Transfers | under 1 MB of source | ~174 MB of images |
| Needs on the NAS | a working Docker build | nothing but Docker |
| Speed | native, no emulation | backend compiles `mysqlclient` under emulation, a minute or two |

The target architecture is read from the NAS with `uname -m` rather than
assumed, and `--build-here` passes it to buildx explicitly.

> **Why `--build-here` uses `--output type=docker` and a dedicated tag.**
> Building with `--load` and then `docker save` is not reliable: on Docker's
> containerd image store a tag can hold an index of several platforms, and
> `docker load` resolves it against the *local* host. An amd64 build round-tripped
> back as arm64 in testing. Writing the platform straight to the output stream
> avoids that, the deploy tag cannot collide with an image this machine built for
> itself, and the script verifies the architecture **on the NAS** before
> deploying, because this machine cannot see what actually landed.

Four things are never copied, because each would do damage:

| Never copied | Why |
|---|---|
| `.env` | the NAS has its own, with its own passwords and `COOKIE_SECURE=true` |
| `data/` | your laptop's MySQL files; copying them would overwrite the NAS database |
| `backups/` | the NAS keeps its own |
| `node_modules/`, `dist/`, caches | rebuilt inside the image anyway |

`--delete` removes files you deleted locally, and rsync protects excluded paths
from deletion, so the NAS keeps all four. A full sync moves under a megabyte.

`.env.example` **is** copied, despite the `.env.*` exclusion: the deploy script
needs the template to build the NAS's `.env`, so an explicit include rescues it.

Everything below still applies; you can skip step 2's clone.

## 2. Clone and configure

Put the stack on a real data filesystem, not on the OMV system disk. Whatever
shared folder you made for Docker, e.g. `/srv/dev-disk-by-uuid-…/appdata` or a
path you bind through OMV's shared folders:

```bash
ssh you@nas
cd /srv/<your-docker-share>          # wherever you created the space
git clone https://github.com/PabloGTUOC/BeautyAlarm.git beautyalarm
cd beautyalarm
cp .env.example .env
```

### Find your Nginx Proxy Manager network

```bash
docker ps --format '{{.Names}}' | grep -i nginx      # find the NPM container
docker inspect <npm-container> \
  -f '{{range $k,$v := .NetworkSettings.Networks}}{{$k}}{{"\n"}}{{end}}'
```

That prints one or more network names, commonly something like `npm_default`,
`nginx-proxy-manager_default` or a hand-made `proxy`. You want the one your
other proxied services are also on. Keep it for the next step.

### The two lines that matter most

Put these at the top of `.env`:

```bash
COMPOSE_FILE=docker-compose.yml:docker-compose.proxy.yml
PROXY_NETWORK=npm_default          # whatever you found above
```

`docker-compose.proxy.yml` joins the web container to that existing network and
gives it the stable alias **`beautyalarm-web`**, which is what you will point
NPM at. Without the overlay, NPM cannot reach it at all except through a
published port.

**Without it, `docker compose up` on the NAS silently loads
`docker-compose.override.yml`**, which exists for development: it publishes
MySQL on port 3306 to your whole LAN, publishes the API unproxied on 8000,
mounts the source over the image, and builds the variant with test tooling in
it. Compose reads `COMPOSE_FILE` from `.env`, so setting it once means every
later `docker compose` command in this directory does the right thing and
nobody has to remember a flag.

Check it took effect before going further:

```bash
docker compose config | grep -c 3306    # expect 0
```

### Fill in the rest of `.env`

```bash
# Generate each of these on the NAS; do not reuse anything from a laptop.
python3 -c "import secrets; print(secrets.token_urlsafe(24))"   # MYSQL_PASSWORD
python3 -c "import secrets; print(secrets.token_urlsafe(24))"   # MYSQL_ROOT_PASSWORD
```

| Variable | Set it to | Why |
|---|---|---|
| `MYSQL_PASSWORD`, `MYSQL_ROOT_PASSWORD` | freshly generated | never the `change-me` defaults |
| `DB_DATA_PATH` | `/volume1/docker/beautyalarm/mysql` | the database lives on NAS storage, not in a container layer |
| `APP_TIMEZONE` | `Europe/Madrid` | every "today", due date and reminder resolves against this one zone (§4) |
| `COOKIE_SECURE` | `true` | **required for the tunnel.** See the warning below |
| `ALLOW_REGISTRATION` | `true` for now | you will turn it off in step 6 |
| `WEB_PORT` | `8080` | only for reaching it directly on the LAN; NPM uses the container network, not this port |

> ⚠️ **`COOKIE_SECURE` and how you connect must agree.** `true` tells the
> browser to send the session cookie over HTTPS only. Through the tunnel that is
> correct. But if you then open the app over plain `http://nas:8080` on the LAN,
> the cookie is never stored and **sign-in silently fails** — you log in, get
> bounced straight back to the sign-in screen, and nothing explains why.
>
> You are going through Cloudflare, so set it to **`true`** and use the
> hostname, not the LAN port, on phones. Keep `http://nas:8080` for
> troubleshooting the API with `curl`, not for signing in.

## 3. Web Push keys

```bash
docker compose build api
docker compose run --rm --no-deps --entrypoint python api scripts/generate_vapid_keys.py
```

`--entrypoint python` matters: the image's entrypoint runs `alembic upgrade
head` before anything else, and the database does not exist yet at this point.
Without it the command sits retrying for a minute and then exits.

Paste the two values into `.env` as `VAPID_PUBLIC_KEY` and `VAPID_PRIVATE_KEY`,
and set `VAPID_SUBJECT` to `mailto:your@email`.

**Keep these.** They identify your server to the push services. Regenerating
them invalidates every existing subscription, and each phone has to turn
notifications off and on again. Back them up with the database.

Without them the app works fine; the scheduler simply stays idle and says so at
startup.

## 4. First boot

```bash
docker compose up -d --build        # first build takes a few minutes
docker compose logs -f api
```

Expect, in order: `entrypoint: migrations applied`, then
`Application startup complete`, then `scheduler: started`. Then:

```bash
docker compose exec web wget -qO- http://127.0.0.1/api/healthz
# {"status":"ok","database":"ok"}
#
# 127.0.0.1 rather than localhost: inside the container localhost also resolves
# to ::1, busybox wget tries that first, and nginx listens on IPv4 only. Nothing
# real is affected — the proxy reaches the container over IPv4 — but a probe
# written the obvious way reports "connection refused" on a healthy stack.
```

A clean volume boots straight to migrated tables — the container runs
`alembic upgrade head` before starting the server, so there is no manual schema
step.

## 5. Nginx Proxy Manager and the tunnel

Your tunnel already points at NPM, so this is two entries, not a new tunnel.

### In Cloudflare Zero Trust

On your **existing** tunnel, add a public hostname:

| Field | Value |
|---|---|
| Subdomain | `beauty` |
| Domain | your domain |
| Service | `HTTP` → your NPM container, exactly as your other hostnames do it |

### In Nginx Proxy Manager

**Hosts → Proxy Hosts → Add Proxy Host:**

| Field | Value |
|---|---|
| Domain Names | `beauty.yourdomain.com` |
| Scheme | `http` |
| Forward Hostname / IP | `beautyalarm-web` |
| Forward Port | `80` |
| Cache Assets | **off** |
| Block Common Exploits | on |
| Websockets Support | off (nothing here uses them) |

`beautyalarm-web` is the alias from `docker-compose.proxy.yml`. Using the alias
rather than the generated container name means renaming the project directory
cannot silently break routing.

**Leave Cache Assets off.** The app already sets its own caching: fingerprinted
assets for a year, and `no-cache` on `sw.js` and the manifest. A proxy cache in
front of a service worker pins clients to an old build in a way that is very
hard to diagnose.

**SSL tab:** if Cloudflare terminates TLS and reaches NPM over http, you need
nothing here. If your other hosts use a certificate at NPM, match them.

Check it resolves from the NAS before touching a phone:

```bash
docker compose exec web wget -qO- http://127.0.0.1/api/healthz     # inside the stack
curl -s https://beauty.yourdomain.com/api/healthz                  # through everything
```

Both should print `{"status":"ok","database":"ok"}`.

### Put Cloudflare Access in front of it

Zero Trust → **Access → Applications → Add a self-hosted application**, pointing
at the hostname, with a policy allowing your household's email addresses.

This is not optional decoration. It is the assumption D5a is built on: the
session cookie is a reasonable second layer, but Access is what keeps strangers
away from the login form in the first place.

## 6. Create the accounts, then close the door

Open `https://beauty.yourdomain` and register one account per person.

Then, in `.env`:

```bash
ALLOW_REGISTRATION=false
```

```bash
docker compose up -d api
```

The repository is public, so the hostname is not a secret. With registration
open, anyone who gets past Access — or anyone at all, if you skipped Access —
can create an account on your NAS.

To add somebody later, either flip the flag back briefly, or:

```bash
docker compose exec api python scripts/create_user.py
```

Forgotten password, same script:

```bash
docker compose exec api python scripts/create_user.py --reset them@example.com
```

## 7. Notifications on a phone

1. Open the tunnel URL in the phone's browser and sign in.
2. **Add to Home Screen.** On iOS this is mandatory: Safari only allows Web Push
   for an installed PWA (16.4+). On Android it is merely better.
3. Open it from the home screen icon, go to **Settings → Notifications → Turn
   on**, and allow the permission prompt.
4. **Send test.** A banner should arrive within a second or two.

Each person subscribes their own devices, and each person's reminders go only to
their own phones.

> **The NAS has to be awake.** A PWA cannot schedule its own alarms, so the
> reminder comes from the scheduler inside the API and travels out through the
> browser vendor's push service (D1b). If the NAS sleeps or loses its
> connection, the reminder does not happen. If you use disk hibernation, exclude
> this volume or expect missed mornings.

## 8. Backups

```bash
crontab -e
```

```
15 3 * * * cd /volume1/docker/beautyalarm && ./scripts/backup.sh >> backup.log 2>&1
```

Dumps to `./backups`, keeping 30 days. Restore:

```bash
gunzip -c backups/beauty_alarm-2026-09-25.sql.gz | \
  docker compose exec -T db mysql -u root -p"$MYSQL_ROOT_PASSWORD" beauty_alarm
```

> The script names dumps by date, so **a second run on the same day overwrites
> the first**. Fine for a nightly cron; worth knowing before you run it by hand
> next to a risky migration.

Back up `.env` too, separately and privately. It holds the database passwords
and the VAPID private key, and it is deliberately not in git.

## 9. Updating

```bash
cd /volume1/docker/beautyalarm
./scripts/backup.sh          # migrations run automatically on start
git pull
docker compose up -d --build
docker compose logs -f api   # watch for "migrations applied"
```

Schema changes are Alembic revisions applied at boot, so an update is a pull and
a rebuild. Take the backup first anyway: a migration that fails halfway is much
less alarming when last night's dump is on disk.

## Troubleshooting

**Sign-in bounces straight back to the sign-in screen.** `COOKIE_SECURE=true`
while you are on plain http. Either use the HTTPS tunnel or set it to `false`.

**Everything is 401 after an update.** Sessions survive restarts, but not a
database wipe. Sign in again.

**A screen is blank with no error.** Usually the API is still migrating. Check
`docker compose logs api`.

**`docker compose config` shows port 3306.** The `COMPOSE_FILE` line is missing
from `.env`, so you are running the development configuration. Go back to step 2.

**Notifications never arrive.** Check in order: VAPID keys set,
`scheduler: started` in the logs, the device subscribed in Settings, the PWA
installed to the home screen on iOS, and the NAS awake at the notification time.

**MySQL will not start after moving `DB_DATA_PATH`.** The directory must be on a
real filesystem the container can own. A network share mounted into the NAS
(SMB/NFS) will not do; MySQL needs proper file locking. On OMV, point it at a
path on a data disk, not at the system disk and not at a remote mount.

**MySQL exits immediately with a permissions error.** OMV shared folders often
carry ACLs that the container's `mysql` user (uid 999) cannot write through.
Give the data directory to it explicitly:

```bash
mkdir -p "$DB_DATA_PATH" && chown -R 999:999 "$DB_DATA_PATH"
```

**NPM shows "502 Bad Gateway".** Either the web container is not on NPM's
network, or the alias is wrong. Check from inside NPM itself, which is the only
place that proves reachability:

```bash
docker exec <npm-container> ping -c1 beautyalarm-web
docker network inspect $PROXY_NETWORK -f '{{range .Containers}}{{.Name}} {{end}}'
```

The second should list both NPM and `beautyalarm-web-1`.

**Everyone gets "Too many attempts" at once.** The rate limiter has fallen back
to keying on a proxy address instead of the caller. It reads `CF-Connecting-IP`,
then the leftmost `X-Forwarded-For`, then `X-Real-IP`; if NPM is stripping all
three, the whole household shares one bucket. Confirm what arrives:

```bash
docker compose logs api | grep "auth/login"
```
