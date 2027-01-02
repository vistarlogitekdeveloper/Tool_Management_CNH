# CNH TMS — Tool Management System (Flutter client)

The client application for the CNH Pune Plant Tool Management System. One Flutter
codebase covering the full tool lifecycle — master data, stock, issue and return,
tracking, calibration, repair and scrap, purchase and reporting — targeting **web,
Android, iOS and Windows**.

> **This repository is the frontend only.**
> It is a client for the TMS REST API, which lives separately. The app builds and
> runs without it, but stops at the sign-in screen until an API is reachable.

---

## Requirements

| | |
|---|---|
| Flutter | 3.9 or newer (Dart SDK `^3.9.0`) |
| Backend | A reachable TMS API — see [Configuration](#configuration) |

```bash
flutter --version
flutter pub get
```

## Configuration

The API base URL is a **build-time** constant, not a runtime setting, so each build
is pinned to its environment. Pass it with `--dart-define`:

```bash
flutter run -d chrome --dart-define=API_BASE_URL=http://localhost:4000/api/v1
```

It defaults to `http://localhost:4000/api/v1` when omitted. Everything else —
plant name, currency, approval thresholds, calibration windows, which alerts fire —
is served by the API from its settings table, so the client needs no rebuild when
the plant changes a rule.

## Running

```bash
flutter run -d chrome     --dart-define=API_BASE_URL=http://localhost:4000/api/v1
flutter run -d windows    --dart-define=API_BASE_URL=http://localhost:4000/api/v1
flutter run -d android    --dart-define=API_BASE_URL=http://10.0.2.2:4000/api/v1   # emulator host
```

## Accounts and roles

Seeding the backend creates one account per role profile. The password is chosen
at seed time and is **not published here** — ask the tool room administrator, or
whoever provisioned the environment, for the credentials.

| Username | Role | Sees |
|---|---|---|
| `rahul.k` | Administrator | All nine modules, plus Administration |
| `sunil.k` | Store Keeper | Tool Master, Inventory, Issue & Return, Tracking, Purchase |
| `sneha.p` | Quality Engineer | Calibration, Repair & Scrap, Reports |
| `prakash.r` | Operator | Issue & Return, Tracking |

Password:-1234567890q

The role decides which modules appear and which actions are permitted; signing in
as each is the quickest way to see the permission model working.

> **This README is public, so no password belongs in it.** `rahul.k` holds every
> permission in the system, and any deployment reachable from the internet is
> reachable by credential-stuffing bots within hours of going up. Seed with a
> password nobody has published, and treat these four as demo accounts to be
> disabled once real users exist.
>
> Administration → Users can reset a password or deactivate a user. An
> administrator reset forces a change at next sign-in; a freshly seeded account
> does not.

## Building

```bash
flutter build web     --release --dart-define=API_BASE_URL=https://your-api/api/v1
flutter build apk     --release --dart-define=API_BASE_URL=https://your-api/api/v1
flutter build windows --release --dart-define=API_BASE_URL=https://your-api/api/v1
```

The web build is a static bundle in `build/web` — serve it with any web server.

## Deploying to Cloudflare

The site is a **Cloudflare Worker serving static assets**. Everything the deploy
needs lives in `wrangler.toml`, so `wrangler deploy` is self-contained — it works
the same from Cloudflare's Git integration, from GitHub Actions, or from a
laptop, with no build step configured anywhere else:

```toml
[assets]
directory = "build/web"              # the build OUTPUT, never the web/ source
not_found_handling = "single-page-application"

[build]
command = "bash scripts/cloudflare-build.sh"
```

Wrangler runs `[build].command` *before* it reads the assets directory, which is
what makes this work. Cloudflare's build image has no Flutter SDK, so the script
installs one when it has to, then builds.

> **Why this is wired so defensively.** Cloudflare's Git integration clones the
> repository and runs `npx wrangler deploy` with no build step of its own. Before
> `[build]` existed here, that published the unbuilt `web/` source directory: an
> `index.html` still holding the literal `$FLUTTER_BASE_HREF` placeholder, no
> `main.dart.js`, no assets. The site rendered as a blank white page and nothing
> in the deploy log said anything was wrong.
>
> `scripts/cloudflare-build.sh` therefore refuses to finish unless
> `main.dart.js` exists and the base-href placeholder has been substituted, so
> that failure cannot recur silently.

The script also chooses the server. Every branch talks to UAT today; once TMS
moves to production, `LIVE_SERVER` in the script changes. The build variable
`API_BASE_URL` overrides it. On your own computer it has to be set, or the build
stops.

Nothing needs configuring in the Cloudflare dashboard. If a build command is set
there, it runs in addition to this one; leaving it empty is fine and preferred.

### Deploying from GitHub Actions instead

`.github/workflows/deploy-cloudflare-workers.yml` does the same thing on every
push to `main`, with the SDK cached — about three minutes, against five to eight
for a Cloudflare build that re-downloads it each time. It needs a Cloudflare API
token with Workers edit permission as the `CLOUDFLARE_API_TOKEN` secret and the
account ID as `CLOUDFLARE_ACCOUNT_ID`; set an `API_BASE_URL` repository variable
to override the backend URL compiled into the bundle.

The script detects a bundle already built by the workflow and reuses it rather
than compiling twice.

Run one route or the other. If both the dashboard integration and the workflow
are active they will race to publish the same Worker — disconnect the dashboard's
Git integration before relying on Actions.

Cache rules are in `web/_headers`, copied into the bundle by the build:
`index.html`, the service worker and `version.json` are never stored, because
each one names the rest of the app and a cached copy survives a deploy.

There are deliberately **no `immutable` rules**. Flutter web does not
content-hash its output — `main.dart.js`, `assets/FontManifest.json` and
`canvaskit/canvaskit.wasm` keep the same names across builds — so a long
`max-age` would pin returning visitors to the previous build's assets until it
expired. Cloudflare's `max-age=0, must-revalidate` default is correct for those:
the browser revalidates and takes a 304 when nothing changed.

The backend must allow the Worker's origin through CORS. Because `API_BASE_URL`
is compiled into the web bundle, changing it requires another deployment.

## Usage analytics (event tracker)

`lib/core/telemetry/telemetry.dart`, using the in-house `vistar_event_tracker`
SDK (vendored in `packages/`, see its `VENDORED.md`). Read in the Platform
Console under Analytics > Event tracker.

**Off unless the build gets both `ET_APP_ID` and `ET_WRITE_KEY`**; without them
nothing is initialised and the app behaves exactly as before. To switch it on:

1. Register `tms_app` in the Platform Console, Settings > Event tracker, and
   copy its write key.
2. Web (the live site is built by Cloudflare Workers Builds, project
   `tool-management-cnh`, through `wrangler deploy` -> `[build]` ->
   `scripts/cloudflare-build.sh`): add `ET_APP_ID=tms_app` and `ET_WRITE_KEY`
   (as a secret) under Workers > tool-management-cnh > Settings > Build >
   Variables and secrets, pasted with no leading space or newline, then
   redeploy. The script passes the two defines only when both are set.
3. GitHub Actions route (not publishing today): set the repository variable
   `ET_APP_ID` and the secret `ET_WRITE_KEY`; the workflow passes them only
   when both are set.
4. APK: `flutter build apk --release --dart-define=API_BASE_URL=https://uat-api.vistarlogitek.com/api/v1/tool-management --dart-define=ET_APP_ID=tms_app --dart-define=ET_WRITE_KEY=wk_...`

Events go to the host of `API_BASE_URL` (a UAT build reports to UAT);
`ET_BASE_URL` overrides it.

Sent: screen views by route pattern (`/tools`, `/reports/calibration`; filters
and ids dropped) and the detail panels over them (`/tools/:id`,
`/purchase/:id`, `/tracking/locate/:id`); sign-in / sign-out (the user as
`tms:<id>` with their role code); named actions from successful writes
(`tool_issued`, `tool_returned`, `calibration_recorded`,
`purchase_order_received`, ... see `_actions`); failed API calls (5xx / no
connection) and client errors by type. Never sent: request or response
bodies, tool codes or serial numbers, employee names or codes, usernames,
emails, phone numbers, vendor names, quantities, amounts or remarks. Nothing
is awaited by a screen, an issue or return, a sign-in or a sign-out; start-up
waits at most 2 s; the event queue is capped at 200.

## Tests

```bash
flutter analyze   # static analysis
flutter test      # unit tests
```

Covers session and token storage (including the guarantee that an unreachable
platform keystore degrades to a session-only login rather than falling back to
plaintext) and the attachment upload/download contract.

## Layout

```
lib/
  core/
    config/      build-time config (--dart-define)
    network/     ApiClient — bearer injection, silent refresh, envelope unwrap
    storage/     session persistence; tokens in the platform secure store
    router/      routes + role-aware redirects
    theme/       colours, spacing, typography
    widgets/     design system — cards, data grid, dialogs, form fields, charts
    utils/       formatters (en_IN), responsive helpers, downloads
  models/        typed API models with defensive parsing
  features/
    <module>/
      data/          repository + Riverpod providers
      presentation/  screens and dialogs
```

## Modules

Dashboard · Tool Master · Inventory · Issue & Return · Tool Tracking ·
Calibration · Repair & Scrap · Purchase · Reports, plus Administration.

The signed-in user's role decides which appear — the sidebar, the routes and every
action button read the same permission list returned by the API. **UI gating is
convenience only; the server enforces the same rules on every request.**

## Notes on the build

- **State** — Riverpod; **routing** — `go_router` with role-aware redirects.
- **Networking** — Dio behind a thin `ApiClient` that injects the bearer token,
  refreshes silently on a 401, and unwraps the API's `{ success, data, meta }`
  envelope so screens never see it.
- **Session** — the token pair is held in the platform secure store (Keychain,
  the Keystore-backed Android store, DPAPI, libsecret), read once before the first
  frame and cached in memory because the request interceptor reads it synchronously.
- **Parsing** — every model goes through defensive readers, so a nullable column or
  an added field cannot crash a shop-floor tablet mid-shift.
- **Responsive** — every data grid falls back to a stacked card list below 720px and
  dialogs become bottom sheets, so the same build works on a phone at the machine.

---

Built by **Vistarlogitek**.
