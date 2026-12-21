# Sevahey: offline-first seva booking and visit updates

A Flutter mobile app with a Node.js + MongoDB backend. Families who cannot travel
book a seva. A local Sevak accepts it, visits, and sends photo and text updates.

The main engineering problem this project solves:

> A Sevak uploads an update on a crowded street, loses signal and reopens the app.
> They need to know **what was saved**, **whether to retry** and **whether the
> family received it**.

The app never loses an update, never sends it twice, and always shows its state
in plain words.

![Flutter](https://img.shields.io/badge/Flutter-3.x-02569B?logo=flutter)
![Dart](https://img.shields.io/badge/Dart-3.3+-0175C2?logo=dart)
![Node.js](https://img.shields.io/badge/Node.js-18+-339933?logo=node.js)
![Express](https://img.shields.io/badge/Express-4-000000?logo=express)
![MongoDB](https://img.shields.io/badge/MongoDB-6-47A248?logo=mongodb)
![Riverpod](https://img.shields.io/badge/State-Riverpod_3-00B4AB)
![Hive](https://img.shields.io/badge/Storage-Hive-FFB300)

> Independent demo project built for a job application. Not an official
> Sevahey product and not affiliated with Sevahey.

---

## Contents

- [Features](#features)
- [How reliability works](#how-reliability-works)
- [Architecture](#architecture)
- [Upload lifecycle](#upload-lifecycle)
- [Performance and optimisation](#performance-and-optimisation)
- [Project structure](#project-structure)
- [Getting started](#getting-started)
- [API reference](#api-reference)
- [Data model](#data-model)
- [Testing](#testing)
- [Try the failure cases yourself](#try-the-failure-cases-yourself)
- [Release build](#release-build)
- [Roadmap](#roadmap)

---

## Features

### Family
- Book a seva: type, temple or place, date and names for the prayer.
- See every seva with its status: *Looking for a Sevak*, *Sevak assigned*, *Seva completed*.
- See the Sevak's photos and notes. New ones appear automatically while the screen is open.
- Works offline: shows the last saved list, with the time it was saved.
- A booking cannot be made twice, even if the family taps again after a failure or the app closes mid-request.

### Sevak
- **Visits**: open requests to accept, your assigned visits and completed ones.
- **Shifts**: mark morning or evening availability for the next 7 days.
- **Visit screen**: write a note, add a photo from the camera or gallery, then tap **Save & send**.
- **Outbox**: every update with its live status, **Retry** and **Remove** buttons, and a badge on the nav bar.
- Clear messages when the camera or photo permission is off. Text updates still work.

### UI
- Colours and type follow the sevahey.com style:

  | Token | Colour | Used for |
  |---|---|---|
  | Pearl | `#FAF9F7` | page background |
  | Rust | `#92441F` | accents, links, selected states |
  | Sunset | `#D8723C` | flame, warm highlights |
  | Peach | `#F7D6BF` | primary pill buttons, selected chips |
  | Ink / Body / Stone | `#000000` / `#232529` / `#696F7B` | text |
  | Rule | `#ECECEA` | hairlines, card borders |

- Headings use **Source Serif 4** (light) and body text uses **Inter**. The Hindi word uses **Noto Sans Devanagari** (via `google_fonts`).
- Flat cards with hairline borders, pill buttons and no gradients.
- Original app icon: a diya in the brand colours, with an adaptive icon for Android. It is not the Sevahey logo.
- Floating pill-shaped bottom nav bar.
- Responsive: content is centred and width-limited on tablets. On wide screens the visit page splits in two: compose on the left, timeline on the right.

---

## How reliability works

| Situation | What the app does |
|---|---|
| Signal drops while sending | The update is written to **Hive before any network call**. Status: *Saved on this phone*. |
| App killed mid-upload | Every state change is saved first. On restart, items stuck in *Sending…* go back in line. |
| Server stored it but the reply was lost | Each update carries an **`Idempotency-Key`**. A unique MongoDB index returns the same record instead of a duplicate. |
| App in the background for minutes, or Android clears its cache | The photo is **copied into the app's own documents folder** the moment it is picked. Drafts are saved too. |
| Low-memory phone: Android kills the app while the camera is open | On the next launch, `retrieveLostData()` puts the photo back into the right visit draft. |
| Camera or photo permission turned off | A plain message says where to turn it on. |
| Temporary error (timeout, 5xx, 429) | Retries with backoff: 5s, 10s, 20s… up to 5 min, with jitter. It also retries **immediately** when signal returns or the app is reopened. |
| Permanent error (photo deleted, seva removed, 4xx) | Stops and shows *Not sent* with the reason, plus **Retry** and **Remove**. |
| Did the family get it? | *Sent* changes to *Family received it* once the family opens the update. |

### Status words the Sevak sees

| Status | Meaning |
|---|---|
| **Saved on this phone** | Stored safely. Will send automatically. |
| **Sending…** | Upload in progress. Safe to close the app. |
| **Will try again** | Temporary problem. Shows when the next try is due. |
| **Not sent** | Needs the Sevak: Retry, or Remove and attach again. |
| **Sent** | The server has it. The family hasn't opened it yet. |
| **Family received it** | The family has opened it. |

---

## Architecture

```mermaid
flowchart LR
  subgraph Phone["Flutter app"]
    UI["Screens<br/>Family / Sevak"]
    Q["UploadQueue<br/>(outbox)"]
    H[("Hive<br/>outbox, drafts,<br/>cache, profile")]
    V[("Photo vault<br/>app documents")]
    UI --> Q
    UI --> H
    UI --> V
    Q --> H
    Q --> V
  end

  subgraph Server["Node.js + Express"]
    API["REST API<br/>Idempotency-Key"]
  end

  subgraph DB["MongoDB"]
    C1[("requests")]
    C2[("updates")]
    C3[("shifts")]
    G[("GridFS photos")]
  end

  Q -- "multipart upload<br/>+ Idempotency-Key" --> API
  UI -- "JSON" --> API
  API --> C1 & C2 & C3 & G
```

### State management: Riverpod

All app state lives in [`lib/state/providers.dart`](sevahey_app/lib/state/providers.dart).

| Provider | Type | Holds |
|---|---|---|
| `storeProvider`, `apiProvider`, `vaultProvider`, `uploadQueueProvider` | `Provider` (overridden in `main`) | Hive store, HTTP client, photo vault, outbox |
| `profileProvider` | `NotifierProvider` | signed-in role and name; `signIn()`, `switchRole()` |
| `outboxProvider` | `Provider<OutboxSnapshot>` | live view of the outbox; rebuilds when the queue changes |
| `familyRequestsProvider`, `sevakRequestsProvider` | `FutureProvider` | request lists: network first, falling back to the Hive cache |
| `familyUpdatesProvider(id)` | `FutureProvider.autoDispose.family` | updates the family sees; loading it marks them received |
| `shiftsProvider` | `AsyncNotifierProvider` | Sevak availability with optimistic `toggle()` |

- The upload queue is a plain `ChangeNotifier` with no Riverpod dependency, so its tests need no widgets and no `ProviderScope`.
- Widgets use `ref.watch(outboxProvider.select(...))`, so a card rebuilds only when its own number changes.
- Services that need async setup (Hive, folders, loading the outbox) are created in `main()` and passed in with `ProviderScope(overrides: ...)`. Tests can swap in fakes the same way.

**What triggers a send:**
- a new update being saved;
- connectivity coming back (`connectivity_plus`);
- the app returning to the foreground (`AppLifecycleState.resumed`);
- the backoff timer firing;
- the Sevak tapping **Retry** or **Try now**.

---

## Upload lifecycle

```mermaid
stateDiagram-v2
  [*] --> SavedOnDevice: Save & send (written to Hive)
  SavedOnDevice --> Sending: online
  Sending --> Sent: server returns id
  Sending --> Waiting: timeout / no signal / 5xx
  Sending --> NeedsAttention: 4xx / photo missing
  Sending --> SavedOnDevice: app killed (recovered on restart)
  Waiting --> Sending: backoff timer / signal back / app reopened
  Waiting --> NeedsAttention: max attempts reached
  NeedsAttention --> SavedOnDevice: Retry
  NeedsAttention --> [*]: Remove
  Sent --> Delivered: family opened it
  Delivered --> [*]
```

### Why a retry never duplicates

```mermaid
sequenceDiagram
  participant App
  participant API
  participant Mongo
  App->>API: POST /requests/:id/updates (Idempotency-Key: K)
  API->>Mongo: insert update {idempotencyKey: K}
  Mongo-->>API: ok
  API--xApp: reply lost (signal dropped)
  Note over App: app restarts and finds item "Sending"
  App->>API: POST again (same key K)
  API->>Mongo: findOne {idempotencyKey: K}
  Mongo-->>API: existing update
  API-->>App: 200, same id. Nothing duplicated.
```

---

## Performance and optimisation

Built for low-end Android phones on weak networks.

**App**
- **Smaller uploads**: a photo whose shorter side is above 1080 px is scaled so that side is 1080 (4K 3840×2160 → 1920×1080), in its own format (PNG stays PNG, HEIC becomes JPEG). Smaller photos are sent exactly as picked. The server accepts JPEG, PNG, WebP, GIF, BMP, HEIC and AVIF, checked from the file's bytes.
- **Low image memory**: images are decoded at display size (`cacheWidth`), not at full camera resolution.
- **Lazy lists**: the outbox uses `ListView.builder`, so only visible tiles are built.
- **Cheap rebuilds**: the outbox keeps a cached sorted view and counters. It recalculates them only after a change, not on every frame.
- **Fewer disk writes**: draft typing is debounced (400 ms). The draft is written at once when the app goes to the background, so nothing is lost if Android kills it.
- **Drafts in memory**: drafts are read from Hive once and then kept in memory.
- **Small outbox**: finished updates older than 7 days are dropped at startup, so the outbox Hive rewrites on every change stays small.
- **Photo clean-up**: a photo is deleted from the phone once sent. Unused photos are removed at startup.
- **Sending one at a time**: only one send pass runs at a time. When the network looks down the pass stops early and does not try every item.
- **Battery and data**: the family screen does not poll while the app is in the background. Delivery checks run every 30 s, and only while some update is still *Sent*.
- **Offline cache**: the request lists are cached in Hive, so screens open instantly and also work offline.

**Backend**
- An index for every query. That includes one per branch of the Sevak `$or` query, so neither branch needs a full scan.
- Photos are stored in GridFS and served with `ETag` and `Cache-Control: immutable`. A repeat view returns **304** and downloads nothing.
- Projections and limits keep responses small.
- Connection pool size and server-selection timeout are set explicitly.
- Upload size is capped (default 8 MB). JSON bodies are capped at 100 KB.

---

## Project structure

```
.
├── sevahey_app/                     Flutter app
│   ├── lib/
│   │   ├── main.dart                startup, Hive, connectivity + lifecycle hooks
│   │   ├── models.dart              SevaRequest, ServerUpdate, OutboxItem
│   │   ├── state/
│   │   │   └── providers.dart       Riverpod providers and notifiers
│   │   ├── api/
│   │   │   ├── seva_api.dart        API interface, NetworkException / ApiException
│   │   │   └── http_seva_api.dart   HTTP client, timeouts, multipart upload
│   │   ├── storage/
│   │   │   ├── local_store.dart     Hive key-value store (+ memory store for tests)
│   │   │   ├── photo_vault.dart     durable copies of picked photos
│   │   │   ├── drafts.dart          per-visit drafts, lost-photo recovery marker
│   │   │   └── request_cache.dart   offline copy of request lists
│   │   ├── sync/
│   │   │   └── upload_queue.dart    the outbox: persist → send → backoff → recover
│   │   └── ui/
│   │       ├── theme.dart
│   │       ├── common.dart          floating nav bar, status words, banners
│   │       ├── role_screen.dart     role picker, account tab
│   │       ├── family_screens.dart
│   │       └── sevak_screens.dart
│   ├── assets/icon/                 app icon (SVG source + 1024 px PNGs)
│   ├── test/upload_queue_test.dart  interruption + restart regression tests
│   └── pubspec.yaml
│
└── sevahey_backend/                 Node.js API
    ├── src/
    │   ├── server.js                boot, env, graceful shutdown
    │   ├── app.js                   routes, validation, idempotency, errors
    │   └── db.js                    Mongo connection + indexes
    ├── scripts/smoke-test.js        API checks with in-memory fakes
    ├── .env.example
    └── package.json
```

---

## Getting started

### Requirements
- Node.js 18 or newer
- A MongoDB database (MongoDB Atlas or local)
- Flutter 3.29 or newer (Dart 3.7+), with the Android SDK

### 1. Backend

```bash
cd sevahey_backend
npm install
cp .env.example .env        # Windows: copy .env.example .env
```

Edit `.env`:

```env
MONGODB_URI=mongodb+srv://<user>:<password>@<cluster>/?retryWrites=true&w=majority
DB_NAME=sevahey
PORT=4000
MAX_PHOTO_MB=8
AUTH_SECRET=<long random string, 32+ characters>
```

```bash
npm run seed      # demo data: WARNING, empties the DB_NAME database first
npm run dev       # start with auto-reload
npm run smoke     # retry-safety checks, no MongoDB needed
```

Open `http://localhost:4000/health`. It should return `{"ok":true}`.
Indexes are created automatically on first start.

**Demo logins** (created by `npm run seed`, password for all: `Seva@123`):

| Account | Login IDs |
|---|---|
| Public (families) | `public01` Rakesh Sharma, `public02` Lakshmi Iyer, `public03` Hetal Patel, `public04` Anil Gupta, `public05` Sravani Reddy, `public06` Kavita Mehta |
| Sevak | `sevak01` Varanasi, `sevak02` Mumbai, `sevak03` Tirupati, `sevak04` Ujjain, `sevak05` Haridwar |

The seed adds 20 sevas in every status, 28 Sevak updates (16 with photos) and 7 days of shifts.
The login screen shows a "Use demo account" card; build with `--dart-define=DEMO_LOGINS=false` to hide it.

### 2. Flutter app

```bash
cd sevahey_app
flutter create . --project-name sevahey_app --platforms android
```

This adds the `android/` folder and keeps the existing `lib/` code. Then:

1. Delete `test/widget_test.dart`. It is a template test for a `MyApp` class that doesn't exist here.
2. In `android/app/src/main/AndroidManifest.xml`:
   ```xml
   <uses-permission android:name="android.permission.INTERNET"/>
   <application
       android:usesCleartextTraffic="true"   <!-- local http testing only -->
       ...>
   ```

```bash
flutter pub get
dart run flutter_launcher_icons   # generates the Android app icon
flutter test
flutter run
```

Fonts are fetched once by `google_fonts` and then cached. To make them work
offline from the first launch, add the `.ttf` files under `assets/google_fonts/`
and list that folder under `flutter: assets:`.

**Server address.** The default is `http://10.0.2.2:4000`, which is how the Android emulator reaches your computer.
On a real phone on the same Wi-Fi:

```bash
flutter run --dart-define=API_URL=http://192.168.1.20:4000
```

---

## API reference

All errors return `{"error": "plain message"}`. The app shows that message to the user as-is.

Every route except `/health` and `/auth/login` needs `Authorization: Bearer <token>`.
The server takes the user's name and id from the token, so a Public account sees only its own
sevas and only the assigned Sevak can post updates or complete a seva.

| Method | Path | Body | Notes |
|---|---|---|---|
| `POST` | `/auth/login` | `{loginId, password, role}` | `role` is `family` (Public) or `sevak`. 401 wrong password, 403 wrong account type |
| `GET` | `/auth/me` | | The signed-in account |

| Method | Path | Body / query | Notes |
|---|---|---|---|
| `GET` | `/health` | | Liveness check |
| `POST` | `/requests` | `{familyName, sevaType, place, date, notes}` | **Header `Idempotency-Key` required.** 201 new, 200 replay |
| `GET` | `/requests` | `?familyName=` or `?sevakName=` | Family's sevas, or open + Sevak's own |
| `POST` | `/requests/:id/accept` | `{sevakName}` | 409 if another Sevak took it. Same Sevak again → 200 |
| `POST` | `/requests/:id/complete` | | 409 if not accepted yet |
| `POST` | `/requests/:id/updates` | multipart: `text`, `photo` | **Header `Idempotency-Key` required.** 201 new, 200 replay |
| `GET` | `/requests/:id/updates` | `?viewer=family` | `viewer=family` marks updates as received |
| `POST` | `/updates/seen-status` | `{ids: [...]}` | → `{statuses: {id: true/false}}` |
| `GET` | `/updates/:id/photo` | | ETag + immutable cache, 304 on repeat |
| `GET` | `/shifts` | `?sevakName=` | `[{date, slot, available}]` |
| `PUT` | `/shifts` | `{sevakName, date, slot, available}` | Upsert. Safe to retry |

**Which errors the app retries**

| Response | App behaviour |
|---|---|
| No reply, timeout, socket error | Retry with backoff |
| `5xx`, `408`, `429` | Retry with backoff |
| Other `4xx` (e.g. `404` seva removed, `413` photo too big) | *Not sent*, with the message |

---

## Data model

**`requests`**
```js
{ _id, idempotencyKey, familyName, sevaType, place, date, notes,
  status: 'requested' | 'assigned' | 'completed',
  sevakName, createdAt, assignedAt, completedAt }
```

**`updates`**
```js
{ _id, idempotencyKey /* unique */, requestId, text, photoId /* GridFS */,
  createdAt, seenByFamily, seenAt }
```

**`shifts`**
```js
{ sevakName, date: 'YYYY-MM-DD', slot: 'morning' | 'evening', available }
// unique (sevakName, date, slot)
```

**On the phone (Hive box `sevahey`)**: `outbox_v1`, `drafts_v1`, `booking_draft_v1`,
`profile_v1`, `cache_family_<name>`, `cache_sevak_<name>`.

---

## Testing

### App: `sevahey_app/test/upload_queue_test.dart`

Regression tests for interruption and restart. They run without a device:

| Test | Checks |
|---|---|
| App killed mid-upload | Restart resends **once** and the server holds **one** copy |
| Offline save | Saved to storage with zero network calls. Visible after a fresh launch |
| Backoff | Not retried before it is due. Sends once the signal returns |
| Max attempts | After N failures, stops and asks the Sevak |
| Photo deleted from phone | Clear message, nothing uploaded |
| 4xx | Not retried automatically |
| Delivery | *Sent* → *Family received it* |

```bash
cd sevahey_app && flutter test
```

### Backend: `sevahey_backend/scripts/smoke-test.js`

Runs the real Express app against in-memory fakes. It checks that:
- a repeated booking is stored once;
- a repeated photo upload is stored once, photo included;
- a second Sevak accepting the same seva gets 409;
- delivery status flips when the family opens the update;
- an unknown seva gets 404.

```bash
cd sevahey_backend && npm run smoke
```

---

## Try the failure cases yourself

1. Sign in as **Sevak**, accept a visit, write a note and attach a photo.
2. Turn on **airplane mode** and tap **Save & send**. Status: *Saved on this phone*.
3. **Swipe the app away** and reopen it. The update is still in **Outbox**.
4. Leave the app in the background for a few minutes, then reopen it. The photo is still there.
5. Turn airplane mode off. Status goes *Sending…* → *Sent*.
6. Switch to **Family** with the same family name and open the seva. You see the photo.
7. Back as Sevak, the status becomes *Family received it*.

---

## Release build

```bash
flutter build apk --release --split-per-abi \
  --obfuscate --split-debug-info=build/symbols \
  --dart-define=API_URL=https://api.your-domain.com
```

- `--split-per-abi` makes each APK much smaller than one universal APK.
- `--obfuscate` + `--split-debug-info` shrink the Dart code. Keep `build/symbols` to read crash stack traces.
- Use **HTTPS** in production and remove `usesCleartextTraffic`.
- On the server: run behind a reverse proxy with TLS, and set `MONGODB_URI` from a secret store.

---

## Roadmap

- Phone OTP sign-in and self sign-up (today accounts come from the seed script)
- Push notifications when a Sevak accepts or posts an update
- Background upload with WorkManager when the app stays closed for a long time
- Crash reporting (Firebase Crashlytics or Sentry)
- Resumable chunked uploads for very large photos or videos
