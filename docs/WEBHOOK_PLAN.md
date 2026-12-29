# Plan: sync webhook and Connect IQ phone settings

Status: built for 0.7.0 (2026-12-29); how it works for users is in [WEBHOOK.md](WEBHOOK.md). The
design changed on 2026-12-20 after the first version of this file: **one webhook URL, no token
setting and no bearer header**. The receiver's secret is part of the URL, as with Slack, Discord,
Home Assistant or Zapier hooks. Prompted by the liftosaur2garmin (L2G) author's offer of a tighter
integration. Scope: the barebones version only, a webhook
that tells the receiver "a workout was uploaded, sync now", with no workout data.

## Context: L2G today (l2g.zettt.com, v2.2.1, read 2026-12-20)

- Hosted service (self-hosting also exists) that reads Liftosaur workouts and uploads its own
  FIT to Garmin Connect: exercise mapping for the muscle map, heart rate from Garmin's all-day
  monitoring (90 bpm estimate without it), Keytel calories. Set and rest times are estimated
  from fixed defaults; the public Liftosaur API has no per-set times.
- When a Garmin watch activity exists for the same time, L2G offers Replace, Merge or Describe.
  A NextSet activity has laps but no native sets, so Merge ends in "Review sets".
- **Instant Sync**: `POST …/api/cron/sync?token=…&limit=N` syncs the latest workout (up to 5
  with `limit`) and skips workouts already synced. 202 = accepted, 412 + JSON error = Garmin
  disconnected. The token is the user's **Liftosaur API key**, in the query string, and the
  dashboard shows the URL as `http://`.
- Direction (author's r/liftosaur post): free tier with manual sync, paid tier (€2–4 a month
  under consideration) for instant sync and auto-sync.

## Architecture

One owner per piece of data, no double write:

- **Liftosaur** owns the workout (and, once
  [astashov/liftosaur#728](https://github.com/astashov/liftosaur/issues/728) lands, the set
  times).
- **L2G** owns the Garmin activity. NextSet saves none when the user turns **Save Garmin
  activity** off, so there is no duplicate, no race between the watch's Garmin sync and L2G,
  and no Review sets step.
- **NextSet** uploads to Liftosaur as today and then calls the webhook: "sync now".
- L2G keeps no state from the call; Instant Sync syncs the latest workouts as it does today.

Changes on L2G's side:

1. Needed: show the Instant Sync URL as `https://` (Connect IQ requests must use HTTPS).
2. Recommended: a separate random token per user in the URL instead of the Liftosaur API key. The
   URL only has to say whose workouts to sync; the key grants full read and write access to the
   Liftosaur account and cannot be revoked for the webhook alone. L2G uses the token to find the
   user, so it stays in the query string. Until then the URL holds the Liftosaur key, and NextSet
   treats the whole URL as a secret.

Forward compatible with #728: when Liftosaur accepts per-set times, NextSet adds
`completed.timestamp` to its set upload and L2G reads real times from Liftosaur's history. The
webhook does not change.

Not chosen:

- A bearer token in a header: a second setting, a second change for L2G, and L2G users would paste
  their Liftosaur key twice.
- A switch "send the Liftosaur key as token": one wrong URL would send full account access to the
  wrong server.
- Set times and heart rate in the webhook body: L2G would have to store data that exists
  nowhere else, and set times would exist twice after #728.
- NextSet keeps its activity and L2G reads its FIT laps: stateless, but double write and the
  race, and L2G coupled to NextSet's developer fields.

Cost of the choice: with Save Garmin activity off, heart rate comes from all-day monitoring (as
for every phone-logged workout in L2G), and Garmin's training effect, training load and
recovery time are probably missing for these sessions (to confirm with the L2G author). Hence
the setting stays on by default and says so.

---

## Part 1: Connect IQ settings

Typing a URL or a 40+ character key with the `TextPicker` on five buttons is not acceptable,
so the webhook needs phone-side settings.

### Mechanics

- New `resources/settings/properties.xml` (ids, types, defaults) and
  `resources/settings/settings.xml` (labels, `settingConfig` types), strings in
  `resources/strings/strings.xml`. All jungles use `resources/`. No new manifest permission.
- New `source/Prefs.mc` (`module Prefs`): the only place that calls
  `Application.Properties.getValue` / `setValue`. Each read in `try` (a missing or wrongly typed
  property throws), validated, cached in memory.
- `NextSetApp.onSettingsChanged()` → `Prefs.reload()`, `SessionController.settingsChanged()`,
  `WatchUi.requestUpdate()`. Cheap: no requests. Settings that affect a workout are read when
  the workout starts, never mid-workout.
- Plain preferences move from `config.settings` to properties; one-time migration copies
  non-default values (`prefs.migrated` flag). The watch menu items that stay write through
  `Prefs`, so phone and watch agree.
- Settings arrive only while the phone is connected; defaults must work forever.

### Settings

| Setting | Type | Notes |
|---|---|---|
| Liftosaur key | password | The only copy of the key (decided 2026-12-20). Watch entry and Clear key write the property; the `apikey` storage domain is only a safety copy: properties reach the disk when the app stops, so it is kept until the next launch finds the key in the property. Validation stays in `LiftosaurSync.saveKey`; shown masked on the watch. README and store text say the key passes through Garmin Connect. CLAUDE.md, AGENTS.md, README and the `Store.mc:518` comment change with it. |
| Webhook URL | password | Masked because it contains the receiver's secret. Empty = off. `https://` only, at most 512 bytes, no spaces, query string allowed (`&limit=4`). The watch shows only the host, never the path or query. |
| Save Garmin activity | boolean, default on | Off: no FIT recording (`StrengthRecorder` not started, `fitState` "off", finalization skips the FIT steps). Read when a workout starts. Garmin Connect shows no description for a switch, so its title says when to turn it off; README and WEBHOOK.md name the cost (heart rate, Garmin training metrics). |
| Weight step (kg) / (lb) | list | Liftosaur sends no increment; today Change weight is fixed at 2.5 kg / 5 lb (`Model.defaultIncrement100`). Applied in `createSession`. |
| Vibration, Default rest | boolean, number | Mirrors of the existing watch settings. |

Not added: Liftosaur base URL (would send the key to any host), units, layout toggles. Later,
if asked for: rest warning on/off, RPE prompts on/off, read-only Diagnostics text.

Verify on a real watch: `Properties.setValue` from the watch shows in the phone app;
`onSettingsChanged` fires on the FR965 and a CIQ 3.4 watch; a password field keeps a 40+
character key intact; live HR on the set screen still updates without a recording session
(`Activity.getActivityInfo().currentHeartRate`, else `Sensor`), FR965 and a MIP watch.

---

## Part 2: Barebones webhook

### Behaviour

- **When:** after an upload finishes (`markUploadDone`), NextSet sets a persisted flag
  `hook.due` (a small storage key, like `ckpt`: `[dueSince, attempts]`). When no upload is left
  to send and nothing is in flight, it sends one request, **before** the routine refresh that
  follows an upload: many lifters close the app right after saving. Several
  workouts uploaded together give one call; `&limit=4` in the URL (NextSet queues at most four)
  lets L2G pick all of them up. A lost flag (crash right after an upload) costs at most a delayed
  sync: the next call catches the workout through `limit`.
- **Request:** `POST <url>`, empty body (NextSet passes `{}`; the simulator sends `Content-Length: 0`
  for it, measured 2026-12-29), one header `Content-Type` =
  `Communications.REQUEST_CONTENT_TYPE_JSON`. Its own header builder: never `apiHeaders` /
  `makeApiRequest`, and NextSet never adds the Liftosaur key itself (a test asserts it). The
  empty body can grow later (fields added, never changed) without breaking receivers.
- **Reply:** 2xx = done, flag cleared. Codes that say the server answered but the watch could not
  use the body (`-400` and `-1002` not JSON, for example an empty 202; `-402` / `-403` too large)
  also count as delivered.
  The response type is plain text: with the JSON type the simulator reports every other reply as
  404, also a 200 "OK". `LiftosaurLogic.retryable`
  codes retry with `scheduleRetry` (-104 waits for the phone) for up to 7 days. Anything else
  (412 Garmin disconnected, 401/403 wrong secret, 404) is final: flag cleared, reason saved.
- **UI:** with Save Garmin activity **on**, a failed webhook only shows in Diagnostics
  ("Webhook: HTTP 412"). With it **off**, the workout reaches Garmin only through the receiver,
  so a final failure also shows on Home (`Err.WEBHOOK_FAILED`, "Garmin sync failed · HTTP 412").
  Settings → **Test webhook** (only with a URL) sends the same request and shows the result
  (for L2G it also syncs the latest workout, which is harmless).

### Code changes

| Where | Change |
|---|---|
| `source/WebhookLogic.mc` (new, pure) | `validUrl`, `host(url)`, `headers()`, `outcome(code)` (done / retry / final). Unit-tested. |
| `source/Liftosaur.mc` | `REQ_WEBHOOK`, `REQ_WEBHOOK_TEST` purposes (memory only). |
| `source/LiftosaurSync.mc` | `markUploadDone` sets `hook.due`; `advanceWebhook` after `advanceUploadQueue` finds the queue empty; `makeWebhookRequest`; reply handling. Single in-flight rule unchanged. |
| `source/ErrorCodes.mc` | `WEBHOOK_FAILED` (message + short message). |
| `source/SessionController.mc`, `StrengthRecorder` callers | Skip recording when Save Garmin activity is off. |
| `source/ui/Navigator.mc` | Test webhook item; Diagnostics line (`diag.hook`). |
| README, `docs/WEBHOOK.md` | Setup (URL, Save Garmin activity), what is sent, failure handling; L2G as a third-party service with paid hosted features. |

### Tests

- `WebhookLogic`: URL validation (http, spaces, too long, empty), host without path or query,
  headers, outcomes for 2xx, -400, retryable and final codes.
- Sync tests: no request while uploads or a routine sync are pending; one request for several
  uploads; flag cleared on done and final, kept on retry; Liftosaur key never in webhook
  headers; no URL → no request, no storage write.
- Recording off: finalization completes without FIT steps; history, upload and webhook still run.
- `TEST_DEVICE=fenix6xpro scripts/test.sh` keeps building.
- Device: FR965 and a CIQ 3.4 watch against a test receiver, then a real L2G Instant Sync URL;
  over phone Bluetooth and watch Wi-Fi. Record in `docs/DEVICE_TESTS.md`.

### Order

1. 0.7.0: `Prefs`, settings XML, Liftosaur key in settings, weight step, mirrored settings, webhook,
   Test webhook, Diagnostics line, Save Garmin activity (first planned as two releases).
2. After #728: `completed.timestamp` in the set upload.

### Later, to discuss with the L2G author

Not part of the barebones version; an architecture is agreed later, and only if needed:

- **Set times and durations** (when each set was done and how long it took). The preferred
  route is #728. If Liftosaur does not implement it, NextSet and L2G pick another way (for
  example the webhook body or NextSet's FIT laps), weighing the state L2G would have to keep.
- **Exact heart rate during the workout** (the watch's own readings instead of all-day
  monitoring). Liftosaur has no place for it, so this needs its own design either way.

The watch side stays here (it touches the store, the single in-flight request, breadcrumbs and
watchdog-sized steps); the L2G author changes only the items above.

### Open with the L2G author

- Training effect, training load and recovery time for activities L2G uploads (wording of the
  Save Garmin activity setting).
- The `https://` URL, and a separate sync token instead of the Liftosaur key in it.
