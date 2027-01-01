# NextSet architecture

How the app works and why. The rules that must not be broken are also listed as "Traps" in [CLAUDE.md](../CLAUDE.md).

## Overview

Liftosaur is the source of routines and progression. The watch talks directly to `https://www.liftosaur.com/api/v1` through `Communications.makeWebRequest`; there is no other transport. API details are in [LIFTOSAUR_API.md](LIFTOSAUR_API.md).

`SessionController` owns the workout session and config, and owns a `LiftosaurSync`. `LiftosaurSync` holds routine sync, the upload queue, key storage and test, and the API request plumbing. The controller forwards the UI calls and gives it a narrow host surface: `errorCode` / `setErrorCode`, `hasActiveSession`, `hasPendingFinalization`, `syncConfig`, `routineIds`, `settleRoutineSync`, `applyRoutineSync`.

Only one request is in flight. Requests need the phone or watch Wi-Fi, so they stay asynchronous and outside watchdog-sensitive work. A reply that does not fit device memory must give a recoverable error.

Stored and wire strings (job states, journal phases, request purposes, error codes) are constants in `module Liftosaur` (`source/Liftosaur.mc`). The values are persisted: never change them.

`NextSetApp` owns the timers and resumes pending work on launch.

## Sync

### Which requests

Sync reads no program text. The first `GET /workout/next` gives program id and name, week W and the next day. It is only envelope-checked. Then the sync asks `/workout/next?programId&week=W&dayInWeek=1`, `2`, …, one request per day. Only the week `/workout/next` reports is synced (at most eight days). A manual sync restarts from the beginning.

Journal phases: `first` → `probe` (`index` = days done; `nextWeek` / `nextDay` from the first reply) → `probed` → pivot (`applyRoutineSync`).

The probe stops at the first `404` with error code `day_not_found` (Liftosaur's `buildNextWorkout` in `lambda/utils/apiv1Workout.ts`), by committing `probed`, which only the pivot follows. `LiftosaurSync.probeEnded` also accepts a 404 whose body could not be read. Any other 404 code is an error, and a 404 for day 1 is always an error.

After day `Model.MAX_TEMPLATES` (8) it asks day 9 once. If that exists, the journal notes "days 9+ not synced" in `skipNote` (without a `skipCount`) and goes to `probed`.

Day names come from each reply's `dayName` ("Week 7 - Day 1" and all). Program, week and dayInWeek of every reply must match the request; a reply for another one stops the sync. The routine id is `sync-<seq>-d<dayInWeek>`.

Journals of the older phases `program`, `next`, `week` and `days` still load (`Store.validRoutineSync`), but `advanceRoutineSync` restarts them from `first` (`restartRoutineSync`): their unused routine domains are dropped, committed ones are rewritten under the same ids.

### Steps

Each reply is handled in steps, none of which walks a heavy day twice. A real FR255 hit the watchdog in `validRoutine` when one callback did everything.

1. The web callback checks the envelope (`Catalog.dayCoordinates`), walks the raw reply once (`Catalog.checkReply`) and keeps it for the timer (`_pendingReply`, `STAGE_PROJECT`).
2. On the 150 ms timer `stepProjectRoutine` projects it (`Catalog.projectChecked`) and drops the reply.
3. `stepValidateAndCommitRoutine` runs the single `Catalog.validRoutine`, then `Store.commitPairChecked`, which skips its own validation.
4. The journal commit, which also sends the next request (`STAGE_JOURNAL`).

`Catalog.parseRoutine` = project + `validRoutine`, for everything else. Per-set validators take the load type as a number, once per exercise (`Model.loadKind`, `validPlanTargetKind`).

The journal lives in `_journal` while a sync runs (reloaded only after a relaunch). The routine is always committed before the journal points past it, so a relaunch asks the same day again. `pumpAsyncWork` does nothing while steps are staged.

`runPendingStep` runs one step and `continueAsyncWork` is the timer target (both public). Tests run the steps without a timer through `pendingSteps()` / `SessionController.pendingSyncSteps` / `runPendingSyncStep`, and call `syncSettle(controller)` after `handleApiResponse` of a sync reply.

### Memory

Before each sync request `enoughMemory` checks `System.getSystemStats().freeMemory` against `LiftosaurLogic.syncMemoryNeed(purpose)`. Below it the sync stops with `Err.SYNC_LOW_MEMORY` and "Low memory: N KB free, M KB needed" in Diagnostics.

`projectChecked` removes the fields nothing reads (`loading`, `plates`, `originalWeight`, `imageUrl`, `description`) from the reply as it goes, so its peak stays at the reply's own size: about 94 KB for a heavy day, which `SYNC_NEED_DAY` = 110 KB relies on. `applyRoutineSync` reads only the heads of the new routines (`Store.peekRoutine`); each was validated when committed.

### What a day becomes

`Catalog` validates each reply and projects the day at once into a compact cached routine, including per-set targets and warmups.

- An exercise with no working sets (empty `sets`, e.g. a program line without a set count, or only warmups) is left out. `Catalog.leftOut` holds a note ("W1 D2 Back Extension: no sets, left out"), stored as `skipNote` without a `skipCount`, so the notice stays "Synced 3 days". `MAX_ENTRIES` still counts the raw entries. Non-list `sets` still rejects.
- A day whose exercises are all left out (`Catalog.dayEmpty`) is handled like an empty day.
- A day with a valid envelope but no exercises, or exercises `Catalog.parseRoutine` rejects (bad weight, over the set or exercise limits, mixed units, …), or a routine that fails validation, is skipped instead of failing the sync. The index advances without a routine id (`Store.validRoutineSync` allows `routineIds.size() <= index`), it counts in `skipCount` / `skipNote`, the notice reads "Synced 3 days, 1 skipped" and the note stays in `diag.sync`.
- `Catalog.nextRoutineId` offers the next synced day when Liftosaur's next day was skipped.

### Loads, timed sets, rest

- A plan set with `weight: null` (or none) has load 0 and no unit (`Model.planLoad100`). All null = bodyweight exercise, unless it names equipment other than "bodyweight" (see below). Null mixed with weighted sets = weight exercise, the null sets at load 0 in the others' unit. Mixed kg and lb is rejected. Upload still sends `weight` "0kg" for bodyweight sets. An explicit "0kg" stays bodyweight.
- Weight not in the plan: an exercise with equipment and no weight in any working set (`Triceps Dip, Leverage Machine / 2x12`) is a weight exercise with `askLoad` = true and load 0 (`Catalog.usesEquipment`). Its unit (`askLoadUnit`) comes from its warmups, else another exercise of the day, else the watch.
- `createSession` keeps the last logged weights and drops the flag. Without any, the weight shows as "–", START opens the one-field Change weight editor (`Navigator.askLoad`) and `SessionLogic.completeSet` refuses working sets (`needsLoad`) until a load was entered (0 counts). `UploadLogic.mapChecked` accepts a saved weight or assistance exercise for a live entry without weights (`weightless`).
- `Model.timedSet` (set timer and one rep) decides what is a timed hold, everywhere. A timed hold uploads the plan's own weight string when it is above 0 (weighted hold), else "0kg".
- A set timer with more reps (EMOM) is a weight/reps set: shown and logged like one, uploads `reps` and `weight` without `setTimer`, no work-window clock. Not yet confirmed by a real write.
- Each working set's `timer` is stored as `restSec` and `isAmrap == true` as `amrap` in its set target; `createSession` copies both onto the slot (only when present).

### Automatic refresh

`NextSetApp.launch` calls `launchRefresh` after `resumeUploads`. When the last successful sync (`sync.at`) is more than 6 h old, a sync runs after the uploads. With cached routines it is quiet (`_quiet`, journal field `auto`): no notice, no retry, a failure only in `diag.sync` (`quietFailure`), except a rejected key.

`prepareWorkoutStart` calls `pauseForWorkout`: no sync request, step or pivot runs until the workout is over; after it the upload goes first. A routine id that a pivot replaced resolves to the new routine of the same program, week and day (`successorRoutine`).

Sync uses a persisted journal and replaces the active routine snapshot only after successful downloads.

## Requests and timers

### One timer

At most three `Timer.Timer` may run in an app. A fourth ends it with "Too Many Timers Error", which cannot be caught (reproduced on fr965 and fenix6xpro in the simulator).

`LiftosaurSync` therefore has exactly one timer for its three uses (request deadline, 150 ms async step, retry delay): `arm` starts it for the nearest due time, `runDue` runs what is due. It is created on first use. In a workout that makes tick + draft + sync = 3; `retryPendingFinalization` stops the tick and `commit` the draft timer before `_startTimer` runs. Never add a timer.

### Tickets and deadlines

Every request goes through `openRequest`, which numbers it, and a `RequestTicket` whose two-argument `onReply` passes the number on. A late reply has an old number and is dropped.

Do not use `:context`: `Communications.cancelAllRequests()` calls the pending callback synchronously with two arguments (-1003), and a three-argument callback then crashes. `closeRequest` ends the request and raises the number before it cancels, for the same reason.

Without a callback, `requestTimedOut` gives up after `REQUEST_TIMEOUT_MS` (120 s; Test key 60 s) and handles it like -300. All writes are idempotent.

Tests use `useFakeTransport()` (nothing sent, no timer started), so a change to the real path also needs a run with a real request.

### Headers and failures

`LiftosaurLogic.requestHeaders`: `Content-Type` only on POST and only as `Communications.REQUEST_CONTENT_TYPE_JSON`. Never the string "application/json": fenix 7 / fenix 8 firmware rejected it with CIQ -200 before sending (the FR965 accepted it).

`LiftosaurLogic.retryable`: HTTP 408, 429, 5xx; CIQ -1…-5, -101, -103, -300, -1003, -1004. These give `Err.NO_RESPONSE_WILL_RETRY` and `scheduleRetry`, for sync and upload. -104 stays "phone not connected". Final: 400, 401, 403, 404, 409, 422 and CIQ -102, -200…-202, -400, -401, -402, -403, -1000…-1002. Exception: an upload's preview, start, resume, sets or finish reply that cannot be read (CIQ -400, or a 200 without a body for preview, start and resume) counts as no reply and is retried, because the workout may be open in Liftosaur.

### What the user sees

A failed request names its code (`LiftosaurLogic.codeLabel`: "HTTP 404" / "CIQ -400").

- Sync: `LiftosaurSync.syncFailedNotice` on Home for `Err.ROUTINE_SYNC_REQUEST_FAILED` ("Sync failed · <code>", or "Sync request not sent" when `makeWebRequest` threw), and "Request failed: <code>" in `diag.sync`.
- Settings → Test key: read-only `GET /programs/current`, reads only the name. Shows `LiftosaurLogic.keyTestFailure` ("No response · …" for retryable codes, "Request failed · …" otherwise), or after `LiftosaurLogic.KEY_TEST_TIMEOUT_MS` (60 s) without a callback "No response after 60 s" (only while the feedback screen is shown).
- Every rejection ending in `Err.ROUTINE_SYNC_INVALID_RESPONSE` records a short reason (`Catalog.lastProblem`; `Model.liftosaurWorkoutProblem` / `liftosaurEntryProblem` / `liftosaurSetProblem` return the text, the `valid…` functions are `problem == null`; `LiftosaurSync.reject`). It is saved in storage key `diag.sync` (`LiftosaurLogic.saveSyncProblem`, cleared by a successful sync); Settings → Diagnostics shows "Last sync: …". Strings are built only on failure.

`Err` (`source/ErrorCodes.mc`) holds every error code with its long text (`message`) and Home notice (`shortMessage`) in two switch functions. Add a code in all places there, not in the UI.

## Upload

### The job and the queue

`UploadLogic` converts completed local sets into a job. The upload starts a workout with explicit program, week, day and start time, maps to the returned set IDs, posts the completed sets, then finishes with `intervals: [[startTime, endTime]]` (without it Liftosaur recorded `duration: 2s`).

`notes` are sent only for substitutions or extra warmups. They become a `//` line above the Liftosaur history record, and liftosaur2garmin up to `dda3034` fails on any such line, so do not add routine notes. Finish notes are cut at 2000 UTF-16 units (`UploadLogic.capNotes`; the server limit is 2500).

The persisted queue holds at most four workouts and retries across launches. A full queue blocks a new workout. Home menu and Settings offer confirmed "Skip this upload" (acts on the first stuck job, `stuckUpload`) and "Clear upload queue".

### Preview, start, sets

A job in state `start` first does a non-mutating `GET /workout/next` and POSTs `/workout/start` only if `UploadLogic.mapChecked` accepts it. A mismatch stores `lastError=program_changed` (`Err.WORKOUT_UPLOAD_MAPPING`), not `blocked`. An exercise with logged warmups and no working set is in the job with empty `sets`: its mismatch is no failure (it is listed in `missed`), and warmups alone never map to a workout.

The web callback only validates a preview or start reply. The job is loaded and mapped by staged timer steps (`mapUploadReply`), and `busy()` blocks everything else until then. The reply to `/workout/sets` is not read but is as large as the day, so the job is also saved by that step, after the reply is gone (both together ran out of memory on the 512 KB fr255).

One `/workout/sets` request carries up to `Model.MAX_MAPPED_SETS` (108) sets, logged warmups included, because sets added on the watch count only against the 60 working sets.

`/workout/start` with our program, week, day and startTime answers 200 with the live workout when it is ours (Liftosaur's `ApiV1_startWorkout`). So `409 workout_already_active` is a different open workout: the job is `blocked`. The upload makes no `/workout/current` request (only the live link does). Request purposes exist only in memory.

A `-402` / `-403` reply to `/workout/sets` or `/workout/finish` counts as applied (both are idempotent; a finish replay returns the summary). One to `/workout/start` or the preview is `Err.WORKOUT_UPLOAD_RESPONSE_TOO_LARGE` (skip the upload).

### When a job fails

The queue goes on with the next job only when the failed one cannot have a workout open in Liftosaur: the preview failed or did not map, or `/workout/start` was refused with a final 4xx. `_failedUploads` skips it for this run and `showFailedUpload` puts its error back on Home at the end. A refused `/workout/sets` or `/workout/finish` leaves the workout open on the server, so it stops the queue.

Exercises without a match in the live workout are left out and named in the job's `missed`: notice "Uploaded · 1 exercise missing", names in `diag.upload` (Diagnostics "Last upload"), never in the finish notes.

### Same-day check

A day finished on the phone and also logged offline on the watch would be recorded twice and progressed twice (`/workout/start` accepts a finished day under another `startTime`).

So between the mapped preview and the start, `checkHistory` asks `GET /history?limit=3&cursor=<endTime + 1>` (`REQ_UPLOAD_HISTORY`). `cursor` = only records that started before this workout ended, so later workouts and other queued jobs hide nothing.

`UploadLogic.sameDayRecorded` matches: same program name (from the preview; a job has only the id), week and day in the record's text, record id (= its start time) from 3 h before the workout's start to its end, and not our own `startTime`.

A match stores `lastError=same_day` (`Err.WORKOUT_UPLOAD_SAME_DAY`, state stays `start`), the queue goes on and Home shows "Already in Liftosaur · MENU choose". The question (`Navigator.askSameDay`, `SameDayAction`: Skip upload first, Add again; BACK decides nothing) opens from the Home menu and Settings item "Already in Liftosaur" (instead of "Skip this upload") and from START on the summary. `answerSameDay` skips the job, or stores `addAgain` in it (never checked again) and uploads. Until answered every retry and launch checks again, so deleting the record in Liftosaur also ends the question.

A retryable failure of the check waits like one of the preview. A final failure or unreadable reply starts the workout without the check.

## Storage

`Model` validates API data and persisted records. Config schema v4 has per-routine storage; older schemas reset to defaults and need a fresh routine sync.

No routines in memory: the config (`readConfig`) holds settings, counters and `routineIds`. Home and the routine menus use `SessionController.routineDays()` / `nextRoutineId()`, a small list built from `Store.peekRoutine` and replaced by a pivot. `SessionController.routine(id)` loads and validates one routine when used.

`Store.peekRoutine` / `peekUpload` / `peekHistory` return only the fields a list shows and check only those. Never use a peek result as the record itself (History opens a workout with `historyRecord`).

### Generations

`Store` uses two generations for persisted state and journals and validates each unchanged generation once per launch. Preserve staged commits and retry safety when changing upload or sync state.

- `_revs` caches the revision of every generation seen or written in this launch (filled by the first read or write).
- `loadPair` validates only the newer generation and turns to the older one when the newer is unusable. When both revisions are known and the older one was already validated, it reads only the newer.
- `commitPair` never reads the old envelopes back.
- The cache is dropped on commit and delete; a delete or failed write drops the domain; a damaged or newer-version record is never cached.
- `forgetRevisions` is for tests that write storage behind the store's back.

### Clock checkpoint

The 30 s workout clock checkpoint writes only the small `ckpt` key (`[sessionId, time]`). Recovery uses it when it is newer than the session's own `lastCheckpointAt` and not in the future.

### Live workout

Setting `liveSync` = "Send sets" or "Send and receive" (`docs/LIVE_WORKOUT_PLAN.md`, steps 1 and 2). Off: no record and no live request. `LiveLogic` is the pure part, `LiveLink` runs it. `LiftosaurSync` owns the link and lends it the one request slot, the one timer (`_liveDue`) and `liveSend`, which changes no error code, notice or upload retry. Live requests time out after 30 s.

- **Hooks:** START (setting and key are read there only), every session commit (only sets the due time to 3 s later), `finish`, finalization (`saving` / `discarded`) and `resumeUploads` (launch with a running workout or a pending discard).
- **Quiet times:** `LiveLogic.quietWaitMs`: nothing within 3 s of a commit (logging a set vibrates), from 3 s before to 3 s after an expected vibration, or during a timed set. Replies are only noted in the web callback; checking, mapping and every storage write run from the timer.
- **Order:** a pending discard, then older uploads (`liveTurn`), then the running workout. A record whose upload is still queued is not overwritten: the new workout waits.
- **Opening:** preview, the same-day look at the history, `/workout/start` with the session's start. `workout_already_active`: `/workout/current`; the same day started up to 3 h before is joined, anything else is tried again after 5 minutes.
- **Sending:** a set is sent when its text differs from the text last confirmed, at most 30 per request. Sets with an open question wait (`holdSet` / `releaseSets`). Without a readable answer they are confirmed as "unknown", which differs from everything. A refused batch goes one by one; three refused sets or another 4xx turn the link off.
- **Record:** the plain key `live`: state, Liftosaur set ids and the confirmed text per set (format in `LiveLogic`). `Store.loadLive` returns it only for its session, `loadAnyLive` for a discard.
- **Save:** `markDeleted`, then the job gets `live` (no finish notes) and, when joined, `joinedStart` (`UploadLogic.startOf`). `mapLive` maps the start reply by set id: sets Liftosaur has as last sent are left alone, `"completed" => null` opens a deleted one, and an empty `setsBody` goes straight to finish. With a record the upload is mapped in four callbacks (record, job, mapping, save and send).
- **Discard:** state `discard`, then `DELETE /workout/current` with the start time; `no_active_workout` counts as done. It survives a restart.
- **Finished or discarded on the phone** (`no_active_workout`, or `workout_start_time_taken` while opening): state `ended`. `GET /history?limit=1&cursor=<start + 1>` tells which: a record with that start is "finished", none is "deleted", no readable answer counts as finished. 3.2 s later, over the Overview or a set screen only (`Navigator.phoneEnded`), one vibration and the finish choice with its reason and Save or Discard selected; once per workout. At Save the job gets no set ids: finished goes straight to the history (`phoneDone`, no preview), deleted uploads as without a link.
- **Check after the finish:** `LiveLogic.missingSets` compares the watch's stored history with the record: working sets counted per exercise name, so corrections and additions do not count; silent about what may have been swapped. It runs when the upload of a live workout (`linked`) finds the record already there, and else once at the next launch (key `liveCheck`, one `GET /history?limit=1`). "3 sets missing in Liftosaur" on Home and the summary, names in Diagnostics.
- **Joining at upload:** a `linked` job whose start gets `workout_already_active` asks `GET /workout/current`; the same day started up to 3 h before its START is joined (`joinedStart`), anything else blocks as before.
- A record whose set ids the start reply does not know at all (deleted on the phone, started again) is ignored by `mapLive`.
- **Diagnostics:** "Live: open, 14 sets sent", reply times and lowest free memory; stored at Save / Discard in `diag.live`.
- **Receiving (setting 2, record `receive`):** the replies to sent sets, the start reply and `GET /workout/current` (every 20 s while a rest is on screen, at most 6 without a change; once when the Overview opens or the app comes back and the last reply is older than 10 s). `LiveReceive` takes one over in steps of a callback each: `LiveMerge.reduce` cuts it to one "look" per known exercise, `reducePart` reduces `REDUCE_PART` of them and then frees it, `merge` applies `PART` of them to copies, then session (`commitMerged`, no commit of the lifter's), record and one FIT lap per step. Only over the Overview or the set screen, no timed set, 2 s after the last key, outside the quiet times; else it is dropped and asked for again. A session changed meanwhile: the merge starts again from the looks. At Save and when the app closes, what is committed still gets its record and laps (`stopping`).
- **Merging:** sets are found by `sid`, Liftosaur's set id on the slot. A logged set the phone removed keeps its place. Values the lifter changes with "Send and receive" are marked as their own even before the ids are known. A warmup without reps takes the first working set's. `seen` remembers the server text shown for a logged set (`forgetSent` takes out what was just sent); only a set unticked after it was seen is reopened. `LiveLogic.rekey` brings the record's `entryId|slot` keys back in line with the slots. Record texts besides the sent values: `new` (added on the watch, appended once logged), `gone` (logged here, deleted there: kept, not sent). Sets sent without weight or reps are listed (`omitted`) until a reply is taken over; at Save they count as unknown.
- **Memory:** a reply with the workout that leaves less than `LiveLogic.REPLY_FLOOR` free, or answers -402 / -403, is dropped first thing in its callback; no more looks (`noLooks`), "Phone change not shown" once. A write is still confirmed by its 200.

### Drafts

UP/DOWN draft edits go through `SessionController.updateDraft` into memory only. `flushDraft` (2 s timer, app stop) persists them, and any other commit includes them. `commit` records the longest save time for Settings → Diagnostics.

## START and finishing

### START in steps

Each in its own 150 ms callback:

1. `prepareWorkoutStart`: checks, loads the one routine.
2. `continueWorkoutStart`: reads the last-weights cache (one history record per call when it must be rebuilt).
3. `reserveWorkoutStart`: `Catalog.createSession`, session counter.
4. `commitWorkoutStart`.

`createSession` trusts a routine loaded through `Store` and does not validate it again. Finalization is split the same way: read the cache, merge and save it, make the upload job, queue it.

A cancelled workout runs only the finalizing commit, the FIT discard and the tombstone commit (no history, last-performance or upload). Afterwards `Navigator.finalized` returns to Home with a notice instead of exiting.

`FinishingWorkoutDelegate` retries a failed save with START or hold UP.

### Finish flow

Key-only, no Menu2. BACK on the Overview, BACK on Home with an active workout, and the prompt after the last set or last skipped exercise call `Navigator.review()` directly. It pushes `FinishChoiceView` (`source/ui/FinishViews.mc`) even with no set logged.

- Three choices: Resume (preselected), Save, Discard, in `FONT_MEDIUM` (selected yellow and underlined, others gray), with a small caption of workout time and sets (`UiFormat.reviewStats`).
- Pure rules in `FinishLogic` (`label`, `move` wraps, `actionFor(selected, setsDone)`; unit-tested).
- UP/DOWN move, START acts, BACK resumes. Save calls `requestWorkoutFinish("completed")`; with no set it only shows "Log a set before saving".
- Discard pushes `ConfirmView("Discard workout?", "Keep", "Discard")` with `DiscardWorkoutAction`: Keep pops confirm and choice (back to the workout), Discard calls `requestWorkoutFinish("aborted")`, BACK on the confirm returns to the choice.
- There is no menu, Workout… submenu or Cancel workout item.
- START within 800 ms of a screen opening is ignored (`FinishGuard`), so the set-logging press cannot confirm the end-of-workout prompt.

`ConfirmView` draws its title with `UiFormat.drawTitle` and its choices in `FONT_MEDIUM`. Delete set N and the upload-queue, skip-upload and clear-key confirmations are the same view with a `ConfirmAction` (`DeleteSetAction`, `QueueAction`). Settings and the routine and history menus stay Menu2.

### Summary

`SummaryView` shows "START: Sync to Liftosaur" (caption font, green, 89 %, falling back to "START: Sync" when the round screen is too narrow there) only while `SessionController.syncActionable()` (`LiftosaurLogic.syncActionable(state, uploading, hasKey)`: upload pending, not uploading, key set; unit-tested). The status row shows arrow, check or red error text live.

`SummaryDelegate`, on START:

1. If the Garmin activity is unresolved: the Garmin retry choice (which also has "Sync to Liftosaur").
2. Else while actionable: sync with `retryUploads()`. When this workout waits for the same-day answer (`summarySameDay`): "START: Choose" and that question.
3. Else exit (ignored while uploading).

BACK exits (or opens the Garmin choice) and never syncs.

## Sessions and sets

### Warmups

Each session exercise has optional `warmupSlots` (max 4, from the routine) addressed as slot `Model.WARMUP_BASE + i` (100+). Use `Model.slotAt` and `SessionLogic.activeSlot` (warmups first, then working sets) instead of indexing `slots`. `nextSlot`, totals, prefill and superset rotation are working-sets-only.

Warmup FIT laps use lap field `set` = 0. Upload rows `warmups` map by position onto the start reply's `warmupSets`; extras go to `extraWarmups` (finish notes).

### Logging and rest

Plain (weight and bodyweight) sets and warmups log in one START press (`completeDraft`). There is no set clock; a stored `setRun` from an old version is ignored and dropped on load.

`SessionLogic.completeSet` rests for the logged slot's `restSec` (warmups default 60), else the exercise's `restSec` (routines cached earlier have no per-set rest). A superset round rests for the slot that ended it. `UiFormat.repsText` shows an AMRAP set's reps as "3+" (set screen, Overview line, routine preview); prefill, logging and upload are unchanged by AMRAP.

Rest expiry and the timed-set target alert change the session in memory and are saved about 2 s later by the draft timer, so no storage write runs in the same tick as the 1 s vibration and redraw (a real watch's firmware crashed in that second; see [DEVICE_TESTS.md](DEVICE_TESTS.md)). Keep commits, FIT laps and requests out of the alert tick.

### Superset cue

`NextSetApp.buzz(true)` is a single-profile vibration plus a second one from a later `onTick` (`BuzzLogic`, `_buzzRepeatAt`), never in a tick that vibrates or whose checkpoint write is due (`SessionController.checkpointDue`). Multi-profile `Attention.vibrate` patterns did not vibrate at all on a real FR965 (in the sibling app ColdStart), so do not use them.

### Weight steps

The step is 2.5 kg / 5 lb unless the phone settings `stepKg` / `stepLb` say otherwise (`createSession` takes it from the `withPrefs` config). The Liftosaur data NextSet reads has no rounding or increment field, so `Catalog` uses `Model.defaultIncrement100` (kg = 250, lb = 500) for new routines. A cached routine with the old kg default 100 is read as 250 in `createSession`. Stored `config.incrementOverrides` (by exercise name) are still read and win over the setting, but nothing in the UI sets them.

Steps land on round numbers (`EditorLogic.stepLoad`: set editor, and kg/lb prompted values through `QuestionLogic.stepValue`). The grid is `Model.defaultIncrement100`, or the step itself when it is no multiple of that. From an uneven weight the first step goes to the next grid value, and one press never jumps over the weight the editor opened with.

## Screens and input

The UI rules are in [CLAUDE.md](../CLAUDE.md#ui-rules). `source/ui/` holds the views and delegates. `Navigator` owns screen transitions; its finish-flow functions are in `source/ui/WorkoutNavigator.mc` (same module). Callbacks passed to `method(:callback)` must be public: private ones can compile and fail at runtime.

### Keys

Every custom view delegate extends `KeyDelegate` (`source/ui/KeyDelegate.mc`, a `WatchUi.InputDelegate`, never a BehaviorDelegate): touch is consumed everywhere and the five keys go to `onStartKey` / `onBackKey` / `onUpKey` / `onDownKey` / `onMenuKey` (hold UP arrives as KEY_MENU). Only Garmin's own `Menu2` menus and the `TextPicker` take touch.

On the set screen keys act on press. On the FR965 only hold UP reaches an app; hold START, DOWN and LIGHT are firmware shortcuts (hold DOWN opens music controls), so do not use holds.

`ExerciseDelegate` sets `_anyPressType = true` (dispatches START/UP/DOWN whatever the press type), keeps the `_armed` re-arm on `onKeyReleased` and the 800 ms `lastSetSavedAt` guard.

### Set screen

UP/DOWN change the reps (the duration of a timed set), START logs. There is no load focus; hold UP opens Change weight. There is no exercise menu; the controller functions `skipWarmups`, `closeExercise` and `completeTimed` exist.

BACK steps back in time: set screen → last logged set of this exercise in the two-level editor → Overview → Resume / Save / Discard. `ExerciseView.stepBack` pauses a running timed set, then opens `SessionLogic.lastLoggedSlot` (working sets; warmups only while no working set is logged) with `Navigator.setEdit(entryId, slot, true, false)`, or pops to the Overview when `EditorLogic.backOpensEditor` says nothing is logged.

Hold UP is `ExerciseView.changeLoad` (`EditorLogic.holdUpAction`: weight / time / none; none = bodyweight, no edge icon). A paused timed set is resumed with START; Change time resets it.

An exercise closed early by an older version is reopened by `Navigator.exercise` (Overview START calls `closeExercise(entryId, false)` first). START on a finished exercise opens its set screen with the green check (BACK still reaches its last set).

### Set editor

`SetEditView(entryId, slot, correcting, single)`, buttons only. Fields per load type are in `EditorLogic.fields` (weight/assistance: `load100`, `reps`; bodyweight: `reps`; timed: `durationSec`). `RapidPress` speeds up fast same-direction presses (x2 from the 4th, x4 from the 8th).

One-field mode (`single`, `EditorLogic.singleField`): hold UP → **Change weight** (**Change time** for timed sets, paused and reset first; none for bodyweight). It starts in EDIT, UP/DOWN change the field (weight by the exercise's `weightIncrement100`), START saves (`updateDraft`) and closes, BACK closes without saving (`EditorLogic.startSaves`).

Two-level mode (`correcting`, `EditorLogic.MODE_SELECT` / `MODE_EDIT`), titled "Set N" / "Warmup N":

- SELECT rows (`EditorLogic.rows`): **Continue** first (`ROW_CONTINUE`, preselected, `isContinueRow`; medium text, green when selected, framed white), the fields big (`UiFormat.drawBigFrom`), **Delete** last (`isDeleteRow`). `fieldOffset` maps row to field index. Four rows use the MEDIUM number font at 41/55/69/83 %, three the LARGE one, so they fit the round fenix7s. The selected row is framed white; UP/DOWN move.
- START on Continue saves any change (`correctSet`) and pops only the editor, so BACK then START on the set screen just continues. Edge icon `EditorLogic.startIcon`: play on Continue, check elsewhere.
- START on a field enters EDIT: the field is yellow and underlined, START keeps it, BACK restores the value from before.
- START on Delete pushes `ConfirmView("Delete set N?", "Keep", "Delete")` with `DeleteSetAction` (`undoSet`, pops confirmation and editor, so the set shows as open again; on failure the editor shows "Not deleted").
- BACK in SELECT saves changed fields (`correctSet`; nothing written when unchanged; a second BACK after a failed save leaves without saving), and `SetEditView.leave(false)` pops the editor and the set screen below it, landing on the Overview.

The one-time hint "Hold UP: change weight" (weight/assistance exercises) uses storage key `hint.load`.

### Layout

`UiFormat.drawTitle` (name, one line medium or two lines small), `Icons.setProgress`, `UiFormat.drawBig` (number font with small units, focus part yellow and underlined) and `UiFormat.drawHrRow` (live HR from `Activity.getActivityInfo()`, or an error in red) sit at fixed heights 25 / 39 / 57 / 79 %.

Set progress is always one row of dots, never "Warmup 1/2" or "4/8" text:

- First one smaller gray dot per warmup: done filled gray, up-next filled white, open a gray outline.
- Then one bigger dot per working set: open with a thick light-gray outline, done green, current white with a ring.
- Order, states and sizes come from `DotsLogic.kinds` / `DotsLogic.layout`, which shrink the gap, then the dots, to the width `Icons.dotsWidth` allows between the screen chord and the hold-UP ring.

A one-sided timed set shows "Left side" / "Right side" in a small line under the dots.

The Overview uses the same rows: exercise name; the dots for the shown exercise at 39 % (current = `SessionLogic.activeSlot`, none when complete); "Exercise 2/8" (gray, `FONT_XTINY`, 51 %); the next set in `FONT_SMALL` at 64 % (`UiFormat.draftLine`, kg/lb aware, "Warmup " prefix, only while a set is open); heart rate.

Hold UP on the Overview adds a set (`OverviewView.addSet` → `SessionLogic.canAddSet` / `SessionController.addSet`, `buzz(false)`, error text in the bottom row, edge icon `Icons.addMarker`).

`NextSetApp.onTick` redraws the set screen and Overview when the HR changes and keeps avg/max in memory for the summary.

### Icons and rest ring

UI hints are icons drawn with Dc primitives (`source/ui/Icons.mc`; button angles come from the fr965 simulator layout and live in one place). Hold-UP kinds (`Icons.holdMarker`): "menu" dots (Home), "plus" (Overview), "weight" dumbbell and "time" clock (set screen, `Icons.loadMarker` from `EditorLogic.holdUpAction`).

While a rest runs, `ExerciseView.drawRestRing` draws a dim ring at the very edge (outside the button icons; inside them it crossed the title) with a blue arc for the remaining fraction (`RestClock.ringFraction`, `ringEndDegrees`, unit-tested) and a full green ring in overtime. It adds no redraw beyond the 1 s rest redraw.

## FIT recording

`StrengthRecorder` records a Training / Generic FIT activity with per-set lap fields and session summary fields. It is a Garmin activity fallback, not a native planned workout. The exercise lap field is 64 bytes; `fitText` cuts names at whole characters. `active_s` is the measured duration for timed sets and 0 otherwise. FIT weights are converted to kg (`Model.toKg`).

Setting "Save Garmin activity" off: `commitWorkoutStart` reads it once; the session then has `fitState` "off", no recorder is ever started for it (also not after a relaunch), and summary and history leave the Garmin part out. The session's state decides, not the setting.

## Phone settings

`resources/settings/` and `source/Prefs.mc`, the only code that touches `Application.Properties` (typed getters with defaults, cached; `Prefs.useTestStore` for tests).

Default rest and vibration moved there from `config.settings` (one-time copy, storage key `prefs.migrated`; the stored config keeps the old fields unread).

`onSettingsChanged` only reloads and calls `settingsChanged`, which starts a sync from the 150 ms step when a different valid key arrived and no workout runs. Rest, weight steps and Save Garmin activity are read when a workout starts (`withPrefs`), never during one.

### Liftosaur key

The app setting `liftosaurKey`, entered in the phone app or on the watch (Settings → Liftosaur key, `TextPicker` via `NextSetApp.afterKeyEntry`). `Store.loadApiKey` / `saveApiKey` / `deleteApiKey` are the only access.

Properties reach the disk only in `onStop`, so a key typed on the watch, or taken over from the older storage, also stays in the old `apikey` domain until the next launch finds a key in the property.

It is shown only masked. Settings has Test key (`key_test`) and Clear key.

## Webhook

See [WEBHOOK.md](WEBHOOK.md); design in [WEBHOOK_PLAN.md](WEBHOOK_PLAN.md).

`markUploadDone` sets `hook.due` (`[since, attempts]`) when a valid URL is set. `sendDueWebhook` sends one POST per run once the queue has nothing left to send or stopped for good, before the routine refresh.

It has its own URL and headers (`WebhookLogic.headers`, never `apiHeaders`, never the Liftosaur key), an empty body, response type plain text, and the same `transmit`, ticket and deadline as every request.

`WebhookLogic.outcome`: done, retry (up to 7 days) or final. A final failure goes to `diag.hook` and, only with Save Garmin activity off, to Home (`Err.WEBHOOK_FAILED`, restored at launch until a call gets through).

The URL holds a secret: show only `WebhookLogic.host`, never log or store it elsewhere.

## Background

Upload reminder (`source/Reminder.mc`, permission `Background`): when the app closes and `uploadWaiting()` says the next launch would send a queued job, `Reminder.schedule` stores `remind.until` (12 h) and registers a temporal event (305 s, then every 15 min).

The event only decides (`Reminder.decide`: stop, later, ask) and asks once with `requestApplicationWake`. It cannot upload: a start reply is larger than the whole background process (64 KB, 32 KB on Connect IQ 3.4 watches).

`NextSetApp` is `(:background)`, so its `initialize`, `onStart` and `onStop` also run there: they must not touch the controller, storage, resources, timers or the breadcrumb. Everything a launch does is in `launch()`, called from `getInitialView` (foreground only). The controller and the timers are made on first use.

`uploadFailed` stores `http-<code>` as `lastError` for a failure that will be retried, a server word only for a final one; `uploadWaiting` tells them apart by that (`LiftosaurLogic.retryableError`).

## Crash guard and breadcrumb

### Crash guard

`NextSetApp.launch` passes `Breadcrumb.hold(Breadcrumb.last(), version)` to `SessionController.holdAfterCrash`.

- A sync step holds the sync (no journal resume, no launch refresh) until `syncRoutines()`.
- An upload step holds the queue until the user retries, skips or clears it.
- A finalization step skips only the optional last-weights write.
- A record of another app version holds nothing.

Automatic callers use `resumeUploads()` (keeps a hold; first request from the timer). Only the user's own retry calls `retryUploads()` (lifts it). `crumb.last` is one record, so a sync and an upload that both crash can alternate, one crash per launch.

### Breadcrumb

Out-of-memory, watchdog and null/type deaths cannot be caught, so heavy steps write storage key `crumb` = `[step, week, day, freeKB, launchSeq]` (Numbers only, no reads) with `Breadcrumb.enter` and clear it with `Breadcrumb.leave` (one `deleteValue`). Both swallow storage errors. Step codes 1-12 are persisted: never renumber.

Hooks (only these):

| Where | Steps |
| --- | --- |
| `LiftosaurSync.handleApiResponse` around `handleApiResponseBody` | 1/2/3 program, next, day reply; 7/8/9 upload start, sets, finish (`Breadcrumb.enterForPurpose`) |
| `runPendingStep` around `runPendingStepBody` | 3 projection, 4 routine commit, 5 journal commit |
| `applyRoutineSync` in `advanceRoutineSync` | 6 |
| `SessionController.advanceFinalization` around `advanceFinalizationBody`, and the `saveRecording()` call | 10, 11 |
| `LiveLink`: checking and mapping a live reply, finding and sending sets, the reply to sent sets; `LiveReceive`: a step of taking a reply over | 13, 14, 15, 16; after one the workout resumes with the link off |

Step 1 is no longer written (the name stays for crumbs left by older versions); 2 and 3 cover the sync replies. Step 12 (history) is reserved, unused. `Breadcrumb.at(week, day)` runs when a day request goes out (memory only). `NextSetApp.onStop` calls `leave`. Never add hooks to onTick, rest/alert code, the set-logging press or `updateDraft`.

`NextSetApp.launch` calls `Breadcrumb.onLaunch(versionCode)`: a left-over crumb moves to `crumb.last` (`[step, week, day, freeKB, launchSeq, version]`). A successful sync clears `crumb.last`.

Diagnostics shows `Breadcrumb.summary` ("NextSet <version> <partNumber> · Stopped in: day reply W1 D3, 38 KB free · Last sync: <reason>", each part only when present) followed by the timings.

## Units and values

Weights keep the account's unit (`Model.weightUnit`; exercise `loadUnit` / routine `unit` = "kg" or "lb"; `load100` is hundredths of that unit). Jobs store `unit` per exercise (absent = kg) and upload with `UploadLogic.weightString`. FIT fields are converted with `Model.toKg`.

Values Liftosaur asks for: plan targets keep `logRpe` / `rpe10`; exercises keep `prompts` and `userVars` (defaults = advertised values). `QuestionLogic.afterSet` decides what `QuestionView` asks after a set; answers go to the completed set's `rpe10` and the exercise's `userVars`.

One-sided timed sets store the left hold in the draft (`leftSec`) and complete with `durationLeftSec`. `UploadLogic.mappedCompleted` sends `rpe`, `userVars` and `setTimerLeft`, falling back to the program's suggestion.

RPE, prompted variables, one-sided timed sets, pounds and timed-set progression have not been verified by a real Liftosaur workout write. Keep these limitations visible until the approved device check confirms them.

## Testing details

### Unit tests

Pure logic tests are functions marked `(:test)` in a module named after their file (`tests/WorkoutTests.mc` → `module WorkoutTests`), taking `Test.Logger` and returning `Boolean`. Call another file's helpers qualified (`WorkoutTests.check`, `UploadStoreTests.UploadMemoryStore`).

Do not add top-level functions in `tests/`: Connect IQ 3.4 allows only 253 members in module `globals` (about 98 used), and `TEST_DEVICE=fenix6xpro scripts/test.sh` must keep building.

Split long boolean chains into named variables and sequential `check` calls: one huge `&&` of mixed-type calls made the typechecker run out of memory (`OutOfMemoryError`).

Keep fixtures sanitized under `tests/resources/`. `monkeydo <prg> <device> -t testName` runs one test.

### Fuzz tests

`tests/FuzzLogic.mc` (module `Fuzz`) and `tests/FuzzTests.mc`: a seeded LCG plus value mutators feed mutated Liftosaur replies and stored records to every outside-data parser; a case passes when nothing throws. The helpers are in `module FuzzKit` (globals limit).

Each case prints `fz <label> seed=N | <mutations>` before its call. A caught exception is logged with its seed. A fatal Monkey C error (method on a value of the wrong type, "Symbol Not Found", array out of bounds, "Failed invoking <symbol>") cannot be caught and aborts the test, so the last `fz` line before the stack trace names the seed.

Rules found: validators (`Model.valid*`, `Store` loads) must never throw on any input; consumers (`startBody`, `createSession`, `SessionLogic.*`) are only called on validated data.

Limits: the call stack overflows at about 45 nested calls, the runner's own included (the mutators walk iteratively); `0.0f/0.0f` throws; a started sync request leaves a running timer, so the sync and upload tests share one `SessionController`.

### Simulator, watchdog, bench

`scripts/test.sh` exits 0 only on "PASSED (passed=N, failed=0, errors=0)".

`monkeyc -l 3` (strict typecheck) does not build clean yet: 486 errors for fr965 and fr255s, almost all `Any` from untyped Dictionary reads passed to `Object?` parameters such as `Model.sameString`.

`scripts/clean-bin.sh` keeps only the newest store `.iq`, `ciq-devices.zip` and device logs in `bin/`.

`scripts/watchdog.sh` runs all heavy steps in one go with worst-case data, each followed by a loop using the other 25 % of the budget, and measures exactly only a step that dies. `--exact` measures every step's share (about 5 minutes; for [DEVICE_TESTS.md](DEVICE_TESTS.md) and before a release). The limit is `watchdogCount` in the device's `simulator.json`. A normal app run in the simulator enforces it; the unit-test runner does not.

The app has no test switch for the bench: `bench/app/build.py` patches a throwaway copy, and stops with a message when a patched line changed. See [bench/README.md](../bench/README.md).

### Device log

[DEVICE_TESTS.md](DEVICE_TESTS.md) holds only the open checks for a real watch, what a real watch confirmed, and the measurements the code relies on. Keep it at about one page: move a finished check to Confirmed as one line or delete it, and delete checks for things that no longer exist.

## Icon

`resources/icon/nextset.svg` is the source: an original T-rex with a barbell. NextSet is unofficial: never reuse Liftosaur's logo, mascot or colours.

Render with `qlmanage -t -s 500 -o <dir> resources/icon/nextset.svg` and `sips -z 65 65` / `sips -z 40 40`:

- `resources/drawables/launcher.png`: 65 px, scaled by the compiler for other sizes.
- `resources-launcher40/drawables/launcher.png`: 40 px, for the 40 px launcher devices, through per-product `resourcePath` lines in `monkey.jungle` and `monkey.beta.jungle`.
- `docs/store/icon-500.png` and `icon-500.jpg`: store (under 150 KB).
