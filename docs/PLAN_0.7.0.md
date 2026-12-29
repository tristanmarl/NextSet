# Plan: NextSet 0.7.0

Status: approved 2026-12-29, webhook added the same day. Built on `feature/0.7.0` and tested in the
simulator; the checks on a real watch are open (`DEVICE_TESTS.md`).

Theme: **setup on the phone, a plan that is always current, no lost or wrong sets.**

## Evidence

- Store: about 10 downloads, one rating (5.0), no written review. Crash reports (ERA): none on
  2026-12-29. No open GitHub issues.
- Liftosaur server source (`src/models/progress.ts`, `lambda/utils/apiv1Workout.ts`), read
  2026-12-29.
- Lift Log for Liftosaur, the other Garmin app for the Workout API: key entry in Garmin Connect,
  touch, live sync with the phone, a glance. Its open issues: the fixed 5 lb weight step, a
  crash at workout start, rest timers that differ between phone and watch.
- Everything marked "code" was found by reading the source; none of it was reproduced on a watch.

## Scope

### A. Correctness and resilience

**A1. Sets without a planned weight are uploaded as 0 kg (code; since 0.6.2).**
Liftosaur asks the lifter for the weight when a set has none (`shouldAskWeight` = `askWeight` or
`weight == null`). NextSet makes it a bodyweight set: no Change weight, upload "0kg".

- `weight: null` on an exercise whose `equipment` is neither `null` nor `"bodyweight"` becomes a
  weight exercise. It starts at the last logged weight (`LastPerformance`), else it must be
  entered before the first set can be logged.
- Real bodyweight exercises stay as they are.
- `UploadLogic.mapWorkout` compares load types and rejects the whole job on a mismatch. A plan
  without a weight must match a saved weight exercise there.
- Done when: `Triceps Dip, Leverage Machine / 2x12` can be logged and uploaded with 75 kg, and
  `Pull Up / 3x8` behaves as before.

**A2. One stuck upload blocks all later ones (code).**
`advanceUploadQueue` only looks at `ids[0]`. A job that fails for good (`program_changed`,
`program_error`) stays there, and with four waiting workouts no new one can start.

- Go on with the next job after a permanent failure in the preview or at `/workout/start`; the
  failed one stays and is named on Home.
- A failure in `/workout/sets` or `/workout/finish` still stops the queue: the server keeps that
  workout open, so the next start would be refused with 409.
- `blocked` (another workout is open in Liftosaur) still stops the queue: it affects every job.
- Done when: with a failed first job, the second uploads in the same run.

**A3. Exercises left out of an upload are not reported (code).**
When a saved exercise has no match in the reply, `mapWorkout` skips it and the summary still
shows a green check.

- Record the skipped names in the job, show "Uploaded · 1 exercise missing", put the names in
  Diagnostics. Not in the finish notes: a `//` line breaks liftosaur2garmin's parser.

**A4. A request whose callback never comes blocks sync and upload until the app restarts (code).**
Only Test key has a timeout, and even that leaves `_requestInFlight` set.

- One time limit for every request (120 s, so a large reply over slow Bluetooth is not cut off;
  Test key keeps its 60 s), then handle it like CIQ -300 (retry later). A request
  number drops a late reply. All writes are safe to repeat.
- Done when: a test without a callback ends in "No response · will retry" and the next request
  can start.

**A5. The memory guard is too low for today's replies (measured in the simulator, 2026-12-29).**
The server now sends a `loading` object with every weighted set. A heavy day (10 exercises, 4 sets
each) needs 129.5 KB at its peak instead of 77.8 KB with the old fields; the guard lets a sync
start from 110 KB. Only the 512 KB watches (FR255, FR255S) come near that.

- Keep the guard. Raising it to 155 KB would stop watches with five synced days.
- Drop the fields NextSet does not use while a day is converted, so the peak is the reply itself
  (about 94 KB).
- Home keeps a small day list instead of all routines. It reloaded them at every redraw, also
  during a sync (about 21.6 KB per heavy day).

### B. Always the current plan

**B1. Refresh at launch.** Today NextSet syncs by itself only after its own upload. After a
workout or a program edit on the phone, Home shows the old day and old weights until a manual
sync.

- At launch: key set, no active workout, online, uploads done, last successful sync more than
  6 h ago → run the existing sync.
- A failure stays silent when routines are cached (Diagnostics only).
- Starting a workout pauses the sync; it goes on after the workout.
- Done when: a changed weight in Liftosaur shows on the watch after opening the app, with no key
  press.

### C. Setup on the phone

**C1. Connect IQ settings**, as designed in `WEBHOOK_PLAN.md` part 1: Liftosaur key, weight step
(kg / lb), default rest, vibration. The key moves to the settings as its only copy (decided
2026-12-20). Watch entry stays.

- After a key arrives from the phone, the first sync starts by itself.
- Done when: a new user can paste the key in Garmin Connect and see their program without typing
  on the watch.

### D. Webhook

**D1. Call a webhook after an upload.** Design in `WEBHOOK_PLAN.md`, user guide in `WEBHOOK.md`.

- One setting, the webhook URL. NextSet sends an empty POST to it after the Liftosaur upload ("sync now").
  No workout data, no token field, no bearer header.
- Order at every run: uploads, webhook, routine refresh.
- "Save Garmin activity" (default on) can be switched off when the receiver creates the activity.
- Done when: a test receiver gets one call per upload run, an offline call is sent at the next
  launch, and nothing is recorded with the switch off.

### E. Production check (added 2026-12-29)

**E1. Every step stays inside the watchdog budget.** Measured with worst-case data (days of 60
sets, 8 days) in a normal app run in the simulator: on the FR255 (120 000 bytecodes per callback)
opening the app, START, sync and reopening a running workout went over the limit; opening the app
with 8 such days would also exceed it on the other watches (240 000). Fix: load only what a step
needs, validate a record once, split long work into 150 ms steps.

- Done when: `scripts/watchdog.sh` shows no step above its limit on fr255s.

**E2. No crash loop.** A sync or an upload that stopped the app does not start by itself at the next
launch; Home names it and the user decides.

**E3. Dead code removed** (old editor, exercise replacement, unused helpers).

## Order

1. A1, then A2 + A3 (same code: `UploadLogic`, `advanceUploadQueue`).
2. A4, then B1 (B1 adds requests, so the timeout comes first).
3. A5 (measure after B1).
4. C1, then D1 (D1 needs the settings and the request timer).
5. Device check, release.

## Device check before the release (FR965)

- One real workout with an exercise without a planned weight (A1).
- Finish offline, reopen with the phone: upload, then refresh (A2, B1).
- Paste the key in Garmin Connect; change the weight step there (C1).
- Webhook against a test receiver, then against a real liftosaur2garmin address.
- Save Garmin activity off: live heart rate, rest alerts and the app staying in front without a
  recording.
- One CIQ 3.4 or fenix 7 / 8 watch if a tester is available (settings, A4).

The user confirmed on 2026-12-29 that all recent workouts were logged with NextSet, so real
durations, held seconds, completed warmups and unilateral reps are now marked as confirmed in
`DEVICE_TESTS.md`.

## Later

| Item | Why not now |
|---|---|
| Separate sync token for liftosaur2garmin | Its webhook address contains the Liftosaur key today; needs a change on the other side |
| Plates per side / stack pin during the rest | Useful, and the data is already in the reply; needs A5 first (memory) and a rule for changed weights |
| Glance with the next day | Small, but it does not help during a workout |
| Real set times | Waits for astashov/liftosaur#728 |
| Live sync with the phone, touch watches | A different product; NextSet's strengths are offline use and buttons |
| Native Garmin sets | Not possible for a Connect IQ app |
