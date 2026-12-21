# Beauty Routine Tracker — Specification

**Status:** v1 locked (Phase 0, 2026-09-21; frontend and notification decisions
revised 2026-09-21) · **Plan:** see [PLAN.md](PLAN.md)

## 1. Overview

A self-hosted tracker for daily beauty and skincare routines, shared by a
household: each person signs in and sees only their own products, routines and
history (D4a). A user registers the products they use, schedules each one to specific days of the week and a
time of day, gets a notification when a routine is due, and checks it off. Over
time the app shows how consistent they have been.

Everything runs on the user's own hardware (a home NAS). The only third party
involved is the Cloudflare Tunnel that exposes it, and the browser vendor's push
service that delivers notifications.

## 2. Scope

### In scope for v1

* Managing products and the routines that use them (full create/read/update/delete).
* Scheduling a routine to any subset of weekdays, in a morning or night slot,
  with a notification time.
* Web Push notifications when a routine is due.
* A daily checklist with completed / skipped / pending states that survives a
  reload.
* A calendar and streak view over the completion history.
* **Several people in one household, each with their own account and their own
  data** (D4a). Sign-up, sign-in, sign-out.
* Self-hosted deployment behind Cloudflare Tunnel.

### Explicitly out of scope for v1

* Roles, permissions, or an admin interface. Every account is equal, and
  nobody can see anybody else's data.
* Password reset by email. There is no mail server; a forgotten password is
  reset with `scripts/create_user.py --reset`.
* Native Android applications. (A native iOS app exists alongside the PWA: D15.)
* Product inventory, expiry tracking, shopping lists, photos, ingredient data.
* **Offline use.** The service worker precaches the app shell, so BeautyAlarm
  opens without a connection, but every screen needs the API — there is no
  cached checklist and no write queue. D6's upsert semantics were chosen to make
  a future write queue safe to replay; the queue itself is not built (PLAN.md G29).

## 3. Locked decisions

These resolve ambiguities in the original brief. Changing one is a spec change,
not an implementation detail.

| ID | Decision | Rationale |
|----|----------|-----------|
| **D1a** | **The client is a Vue 3 PWA**, installable to the home screen, not a Flutter app. | The client is a list, some checkboxes and a calendar. A PWA delivers that without an Android/iOS toolchain, app stores, or signing keys, and it updates by deploying static files. |
| **D1b** | **Notifications are Web Push (VAPID), driven by a scheduler inside the API.** A service worker receives them; the backend decides when to send. | A PWA cannot schedule its own alarms — the Notification Triggers API never shipped beyond a Chromium origin trial. Web Push is the only mechanism that reaches a closed app, and it is inherently server-driven. **Consequence: reminders require the NAS to be awake and able to reach the browser vendor's push service.** On iOS, push works only once the PWA is added to the home screen (Safari 16.4+). |
| **D2** | **Weekdays are ISO: 1 = Monday … 7 = Sunday.** Validated at the API; never stored outside 1–7. | Matches JavaScript's `getDay()` only after adjustment (it is 0=Sunday), and Python's `datetime.isoweekday()` exactly. The adjustment happens once, in the client's date helper. Python's `weekday()` is 0-based and must not be used. |
| **D3** | **`days_of_week` is a JSON array of ints**, not a bitmask. Sorted, unique, non-empty. | Readable in a `mysql` shell and in API responses. A bitmask saves bytes nobody is short of. |
| **D4a** | *Supersedes D4.* **Several people in one household, each with their own account.** A `users` table; every product, routine, log and push subscription belongs to exactly one user. **Products are per-user**, so each person keeps their own catalogue rather than sharing one. | D4 assumed a single user and reserved a nullable `user_id` on every table precisely so this would be additive. It is: the columns already exist. Per-user products means two people each add their own entry for the same bottle, which is the cost of keeping isolation simple and total. Sharing a catalogue later is a loosening; un-sharing one is not. |
| **D5a** | *Supersedes D5.* **Auth is a per-user session.** Passwords are hashed with argon2id. Sign-in issues an opaque random token, stored as a hash in a `sessions` table and returned in an `httpOnly`, `SameSite=Lax` cookie. The shared `API_TOKEN` is gone. Cloudflare Access remains the outer perimeter. | A shared token cannot tell two people apart, which is the whole requirement. Sessions are server-side rather than JWT so that signing out actually revokes: with a JWT, "sign out" is a promise the server cannot keep until the token expires. `SameSite=Lax` plus the same-origin deployment (D9) is what stands in for CSRF tokens. |
| **D6** | **One log row per `(routine_id, log_date)`**, enforced by a unique constraint. `completed` and `skipped` are both explicit user actions; the absence of a row means *pending*. No nightly job backfills skips. | Makes logging idempotent, makes "did I do it today" a lookup rather than a scan, and lets an offline client replay writes safely. |
| **D7** | **A streak is consecutive local days on which every routine due that day has a `completed` log.** Days with nothing due are neutral: they neither break a streak nor extend it. A `skipped` log breaks it. Today cannot extend a streak while still in progress, but does not break one unless it holds a skip. | "Or streak view" in the brief was unmeasurable. This is computable from the logs alone and matches what a user means by "I didn't miss a day". |
| **D8a** | *Supersedes D8.* **A routine groups 0..N products in an explicit order**, through a `routine_products` join table carrying `position`. Zero products means the routine is an action or service rather than a product application. **Every routine carries its own required `name`.** | D8 assumed nothing needed a multi-product procedure and predicted this exact change. A layered routine (hyaluronic acid → peptides → moisturiser) is one decision at one time of day, so it is one routine with an ordered product list, not three routines. Order is stored because application order is part of the instruction. The name is required because a routine can no longer borrow a label from a single product: it may have three products or none. |
| **D9** | **nginx serves the built PWA and reverse-proxies `/api/` to the API**, so the client and API share one origin behind one tunnel. | Same-origin removes CORS from production entirely, gives the service worker a clean scope, and means the tunnel exposes exactly one hostname. |
| **D10** | **The scheduler is an asyncio loop inside the API process**, waking every 60 seconds. No extra container, no extra dependency. | Minute granularity is all a skincare reminder needs. It does mean the API must run a **single** worker — two workers would send every notification twice. |
| **D11** | **A routine has one of two kinds.** `scheduled` recurs on ISO weekdays and is the behaviour of every routine up to now. `tracked` has no weekday schedule: it is measured by the days elapsed since its last `completed` log, against a required `target_interval_days`. It passes through three states: **waiting** while `days_since < target`, **due** on the day `days_since == target`, and **overdue** once `days_since > target`. A tracked routine carries no `days_of_week` and no `time_period`. | Some things are appointments, not habits. A haircut is not done on Tuesdays — it is done every five weeks or so, and what the user wants to see is "23 days since your last haircut". The three states matter because "every 2 days" means the second day is when you do it, not when you are already late: collapsing due into overdue tells somebody they have missed something on the very day they were supposed to do it, which is both wrong and dispiriting. |
| **D12** | **Tracked routines are excluded from streaks (D7) and from adherence.** Both are scoped to `kind='scheduled'`. An overdue tracked routine notifies at its `notification_time` and then **re-notifies every second day** while it stays overdue. | D7 asks whether every routine *due* that day is completed. A tracked routine is not due on any particular day, so including it would score every single day as broken and pin the streak at zero permanently. The two-day cadence is the compromise between a reminder that is easy to miss once and one that nags daily until dismissed. |
| **D14** | **Registration is open, but gated by `ALLOW_REGISTRATION` and rate limited.** Anyone who can reach the login page may create an account while the flag is on. | The household should be able to sign itself up without the owner running a command for each person. The flag exists because the app is designed to sit behind a public tunnel: once everyone is in, closing registration turns an open door back into a wall. Cloudflare Access is what makes open registration defensible in the meantime. |
| **D15** | **The iOS app is standalone.** `ios/` is a native SwiftUI app with its own on-device SwiftData store. It has no accounts, never contacts the API, and shares no data with the PWA beyond a one-way import of an exported file. Sections 5, 6, 8 and 9 do not apply to it; D2, D6, D7, D8a, D11 and D12 do. | With an Apple Developer account the reason for D1a (no toolchain, no signing keys) is gone. One phone belongs to one person, so the phone itself is the account boundary that D4a needed a login for. It also works offline and needs no NAS, tunnel or push service. |
| **D16** | **iOS reminders are local notifications, planned ahead and replaced on every change.** `ReminderPlanner` lists every reminder from current state; ticking a routine off replans without it. | No app code runs while it is closed, so nothing can check at 22:00 whether a routine was already done. iOS keeps only 64 pending notifications per app, so the last slot says that reminders are about to stop unless the app is opened. |
| **D17** | **The Apple Watch app is a companion; the iPhone owns the data.** The phone sends a snapshot, the watch sends back actions with an id, and the phone reports which ids it has applied. | Two writable stores would need merging. This way the watch works out of reach of the phone, a repeated delivery cannot override a later change, and there is one history. Reminders are not scheduled on the watch: iOS already forwards the phone's. |
| **D18** | **iOS data syncs through the user's private iCloud database**, using SwiftData's CloudKit support, not through the NAS. The app works fully without it. | It covers a lost phone and a reinstall with no server to run, and the user chose it over syncing with the web app. CloudKit cannot enforce uniqueness, so `RoutineStore.mergeDuplicates` restores D6 after each sync, and every device must pick the same survivor. |

## 4. Conventions

* **Timezone.** The deployment has exactly one timezone, set by the `APP_TIMEZONE`
  environment variable (IANA name, e.g. `Europe/Madrid`). All "today", "due",
  scheduling and streak logic resolves against it.
* **Timestamps** are stored UTC. `DailyLog.timestamp` is the exact moment the
  user acted.
* **Local dates.** `DailyLog.log_date` is the *local* calendar date the log
  belongs to, stored as `DATE`. This is the column uniqueness, "today", and
  streaks are computed on — never the UTC timestamp, which would put a 00:30
  check-off on the wrong day.
* **Times of day** (`notification_time`) are local wall-clock `TIME` values with
  no date and no offset, e.g. `08:00:00`.
* **`time_period` is a display bucket, not a trigger.** `notification_time` is
  the single source of truth for when a notification fires. If
  `notification_time` is null, nothing is scheduled and the routine simply
  appears in its morning or night section of the checklist.

## 5. Data model

Every domain table carries `user_id INT` referencing `users.id` (D4a). It is the
column that keeps two people in the same house apart, and **every query filters
on it**.

### `users`
| Column | Type | Notes |
|---|---|---|
| `id` | INT PK | |
| `email` | VARCHAR(255) NOT NULL UNIQUE | stored lower-cased; the sign-in identifier |
| `display_name` | VARCHAR(100) NOT NULL | shown in Settings, never to anyone else |
| `password_hash` | VARCHAR(255) NOT NULL | argon2id (D5a) |
| `is_active` | BOOL NOT NULL DEFAULT TRUE | a disabled account cannot sign in; its data stays |
| `created_at` | DATETIME NOT NULL | UTC |
| `last_login_at` | DATETIME NULL | UTC |

### `sessions`
| Column | Type | Notes |
|---|---|---|
| `id` | INT PK | |
| `user_id` | INT NOT NULL FK → `users.id` | `ON DELETE CASCADE` |
| `token_hash` | CHAR(64) NOT NULL UNIQUE | SHA-256 of the cookie value; the raw token is never stored |
| `created_at` | DATETIME NOT NULL | UTC |
| `expires_at` | DATETIME NOT NULL | UTC; expired rows are refused and swept |
| `last_seen_at` | DATETIME NOT NULL | UTC; lets Settings list devices |

The raw token exists only in the cookie. A database leak therefore yields no
usable sessions, the same reason passwords are hashed.

### `products`
| Column | Type | Notes |
|---|---|---|
| `id` | INT PK | |
| `name` | VARCHAR(255) NOT NULL | indexed |
| `brand` | VARCHAR(255) NULL | |
| `notes` | VARCHAR(1000) NULL | |
| `archived_at` | DATETIME NULL | soft delete; archived products keep their history and stop appearing in pickers |

### `routines`
| Column | Type | Notes |
|---|---|---|
| `id` | INT PK | |
| `name` | VARCHAR(255) NOT NULL | required for every routine (D8a) |
| `kind` | ENUM('scheduled','tracked') NOT NULL DEFAULT 'scheduled' | D11 |
| `days_of_week` | JSON NULL | sorted unique ints in 1–7, non-empty (D2, D3). Required when `scheduled`, must be null when `tracked` |
| `time_period` | ENUM('morning','night') NULL | display bucket only. Required when `scheduled`, must be null when `tracked` |
| `target_interval_days` | INT NULL | required when `tracked`, must be null when `scheduled`; positive |
| `start_date` | DATE NULL | routine is not due before this local date; also the "days since" baseline for a `tracked` routine with no log yet |
| `notification_time` | TIME NULL | null means no notification |
| `is_active` | BOOL NOT NULL DEFAULT TRUE | pause without deleting |
| `end_date` | DATE NULL | routine stops being due after this local date |

`product_id` was removed in favour of `routine_products` (D8a).

### `routine_products`
Ordered membership of products in a routine (D8a). A routine with no rows here
is an action or service, such as a haircut.

| Column | Type | Notes |
|---|---|---|
| `id` | INT PK | |
| `routine_id` | INT NOT NULL FK → `routines.id` | `ON DELETE CASCADE` |
| `product_id` | INT NOT NULL FK → `products.id` | `ON DELETE RESTRICT` |
| `position` | INT NOT NULL | application order, ascending; read as `ORDER BY position, id` |
| | UNIQUE (`routine_id`, `product_id`) | a product appears at most once per routine |

`position` is deliberately **not** unique: enforcing it would make reordering
require temporary values to dodge the constraint, for no benefit.

### `daily_logs`
| Column | Type | Notes |
|---|---|---|
| `id` | INT PK | |
| `routine_id` | INT NOT NULL FK → `routines.id` | `ON DELETE CASCADE` |
| `log_date` | DATE NOT NULL | local date (§4) |
| `timestamp` | DATETIME NOT NULL | UTC instant of the action |
| `status` | ENUM('completed','skipped') NOT NULL | absence of a row = pending (D6) |
| | UNIQUE (`routine_id`, `log_date`) | |

### `push_subscriptions`
| Column | Type | Notes |
|---|---|---|
| `id` | INT PK | |
| `endpoint` | VARCHAR(500) NOT NULL UNIQUE | the browser vendor's push endpoint |
| `p256dh` | VARCHAR(255) NOT NULL | client public key |
| `auth` | VARCHAR(255) NOT NULL | client auth secret |
| `created_at` | DATETIME NOT NULL | |
| `last_failure_at` | DATETIME NULL | set when a send fails; a 404/410 deletes the row instead |

## 6. API

All routes require a valid session cookie except `/healthz`, `/auth/login` and
`/auth/register` (D5a). A request without one gets **401**; the client redirects
to the sign-in screen. Every authenticated route is scoped to the signed-in
user: another user's id is **404**, never 403, so the API does not confirm that
someone else's routine exists.

| Method | Path | Purpose |
|---|---|---|
| GET | `/healthz` | liveness + DB reachability; unauthenticated |
| POST | `/auth/register` | create an account and sign in; 403 when `ALLOW_REGISTRATION` is off (D14) |
| POST | `/auth/login` | sign in; sets the session cookie |
| POST | `/auth/logout` | revoke this session server-side and clear the cookie |
| GET | `/auth/me` | the signed-in user, or 401 |
| GET/POST | `/products/` | list (excludes archived by default) / create |
| GET/PATCH/DELETE | `/products/{id}` | fetch / partial update / archive |
| GET/POST | `/routines/` | list / create |
| GET/PATCH/DELETE | `/routines/{id}` | fetch / partial update / delete |
| GET | `/routines/today` | routines due today with each one's log status |
| GET/POST | `/logs/` | recent logs / upsert a log for `(routine_id, log_date)` |
| DELETE | `/logs/{id}` | undo a check-off |
| GET | `/logs/calendar?from=&to=` | per-day due/completed/skipped counts |
| GET | `/stats/streak` | current and longest streak per D7 |
| GET | `/stats/adherence?days=` | per-routine due/completed counts over a window (default 30 days) |
| GET | `/push/public-key` | the VAPID public key the client subscribes with |
| POST | `/push/subscribe` | register or refresh a browser subscription |
| POST | `/push/unsubscribe` | drop a subscription by endpoint |
| POST | `/push/test` | send a test notification to every subscription |

A **scheduled** routine is **due on a local date** when it is `is_active`, the
date's ISO weekday is in `days_of_week`, and the date falls on or after
`start_date` (if set) and on or before `end_date` (if set).

A **tracked** routine is never "due on a date" in that sense (D11). It is
**due** when `days_since_last == target_interval_days` and **overdue** when
`days_since_last > target_interval_days`, where `days_since_last` counts from
its most recent `completed` log, or from `start_date` when it has none. Per D12 it is excluded from `/stats/streak` and
`/stats/adherence` entirely.

`GET /routines/today` returns three sections: the morning and night entries for
scheduled routines due today, and a `tracking` list carrying every active
tracked routine with its `last_completed`, `days_since` and `overdue` flag.

Referencing a missing `product_id` or `routine_id` returns **404**, never a 500
from a foreign-key violation. Referencing one that belongs to somebody else
returns **404** for the same reason. Creating or updating a routine with fields that
contradict its `kind` — weekdays on a tracked routine, a target interval on a
scheduled one — returns **422**.

## 7. Features

### Routine configuration
Add, edit, pause, and delete routines. Every routine has a name. A routine is
either **scheduled** or **tracked** (D11).

A scheduled routine takes an **ordered list of products** — pick each from the
existing list or create one inline, and arrange them in application order, so a
single routine can be hyaluronic acid, then peptides, then moisturiser (D8a).
The same product is never duplicated by adding a second routine for it. Choose
any subset of weekdays, a morning or night slot, and optionally a notification
time.

A tracked routine takes a target interval in days instead of a schedule, and
usually no products at all — a haircut, a facial, a dermatologist visit.

### Notifications
Per D1b, the API runs a scheduler that wakes every minute, resolves the current
local time, and pushes to every registered subscription for each scheduled
routine that is due now, has a matching `notification_time`, and has no log for
today — a routine already checked off does not nag. Each minute fires at most
once.

Tracked routines are selected differently (D11): at their `notification_time`, a
tracked routine notifies when it is overdue, and then again **every second day**
while it stays overdue, so a missed reminder comes back without nagging daily.

The client registers a service worker, asks for notification permission from a
user gesture, subscribes with the VAPID public key, and posts the subscription
to the API. The service worker displays incoming pushes and focuses the
checklist when one is clicked. A push that returns 404 or 410 means the
subscription is dead and the row is deleted.

### Checklist
The today view lists scheduled routines due today, split into Morning and Night,
each showing completed / skipped / pending from the server and listing its
products in application order. Checking off writes a log for the whole routine —
one tick, one log row, regardless of how many products it contains (D6 is
unchanged) — and unchecking deletes it. State survives reloads because it is
read from the API, not held in component state.

Below those sits a **Tracking** section listing every active tracked routine
with the days elapsed since it was last done ("23 days since your last
haircut"), its target interval, and a *mark done* action. Overdue entries are
called out. The section is always visible, not only when something is overdue.

### Progress
A calendar heatmap of completion per day plus current and longest streak (D7),
and a 30-day adherence percentage per routine. All three cover scheduled
routines only (D12); tracked routines have their own counters on the today view.
Adherence counts a routine as due only from its `start_date`, so a routine
created last week is not reported as having missed the three weeks before it
existed.

## 8. Infrastructure

Target host: AMD Ryzen, 16 GB RAM, home NAS. One `docker-compose.yml`:

* **`db`** — MySQL 8, data bind-mounted to a NAS path, not published to the host
  network. Healthchecked.
* **`api`** — FastAPI on uvicorn, single worker (D10). Runs `alembic upgrade
  head` on start, so a clean volume boots to a working API with no manual steps.
  Waits for `db` to be healthy.
* **`web`** — nginx serving the built PWA and proxying `/api/` to `api` (D9).
* **`cloudflared`** — Cloudflare Tunnel exposing `web` only.

Development overrides (`--reload`, source bind mount, published ports) live in
`docker-compose.override.yml` and never ship in the image.

Secrets come from a git-ignored `.env`. Nightly `mysqldump` to the NAS with a
documented restore path.

## 9. Security

* **Per-user sessions** (D5a) on every route but `/healthz` and the two auth
  endpoints, plus Cloudflare Access in front of the tunnel.
* **Passwords** are hashed with argon2id. They are never logged, never returned,
  and never stored in reversible form.
* **Session tokens** are 256 bits from `secrets.token_urlsafe`, stored only as a
  SHA-256 hash. The cookie is `httpOnly` (so no script can read it), `SameSite=Lax`
  (which is what stands in for CSRF tokens, given the same-origin deployment in
  D9) and `Secure` whenever the app is served over HTTPS.
* **Sign-in failures are uniform.** A wrong password and an unknown address
  produce the same message and the same timing, so the endpoint cannot be used
  to discover who has an account.
* **Isolation is enforced per query, not per route.** Every read and write
  filters on `user_id`. This is the failure mode with no symptom: a missing
  filter shows one person another's data and raises nothing, so it is covered by
  a dedicated cross-user test suite rather than by review.
* **Registration** is open while `ALLOW_REGISTRATION` is on and rate limited by
  client address (D14). Turn it off once the household has signed up.


## 10. Open questions

Deferred, not forgotten:

* Whether paused routines should still appear greyed out on the checklist.
* Whether a skipped day should be distinguishable from a missed day in the
  calendar view.
* Retention: the logs table grows ~5 rows/day forever. No pruning planned.
* Routines have no `start_date`, so nothing distinguishes "this routine did not
  exist yet" from "it was missed". The calendar works around it by treating days
  before the first recorded log as unknown, which is right for a fresh install
  and wrong for a routine added later (PLAN.md G28).
* Whether the scheduler should retry a push that failed transiently, or leave
  the reminder missed.
