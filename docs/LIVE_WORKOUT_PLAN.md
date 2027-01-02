# Plan: live workout between watch and phone

Status: design for release 0.9.0, written 2026-12-30. Nothing in it is built. Each gate in [Release gates](#release-gates)
needs an OK before the next one starts.

Sources: NextSet's code, Liftosaur's server and API docs at commit `c33d2ed`, the Connect IQ 9.2.0 SDK
docs. On 2026-12-30 Liftosaur's server code and the workout and sync code of its phone app ran on the Mac with
an in-memory test database. The facts marked "tested" were checked there, never with a real watch or phone.
"Source" means read, not run. "To measure" means nobody knows yet.

## Goal

1. **Send:** every logged set is in Liftosaur within seconds when the phone is near.
2. **Take over sets:** weights, reps, added and removed sets and swapped exercises changed in Liftosaur
   show up on the watch.
3. **Take over exercises:** added, removed and reordered exercises too.

Not a goal: a separate online mode, swapping exercises on the watch (the API cannot do it), a workout
that needs the phone.

## How people use watch and phone together

Four habits, and the design has to serve all of them without asking which one it is:

- **Phone in the locker.** Everything on the watch, the phone comes back later. This is today's app.
- **Watch first, phone for fixes.** Log on the watch; swap, correct and look things up on the phone. The main case.
- **Phone first, watch for the rest.** Started on the phone, some sets ticked there, some on the watch.
- **Watch dies or stays at home.** The phone carries on alone.

"Step" is the first step of this plan in which the journey works.

| | The lifter | What happens | Step |
| --- | --- | --- | --- |
| **Start** | | | |
| 1 | Presses START on the watch, opens Liftosaur later | The workout is there, with every set so far | 1 |
| 2 | Starts on the phone, then presses START on the watch | The watch joins the same workout. Sets already ticked on the phone show as logged from step 2 on | 1 |
| 3 | Starts on both, the watch without a connection | Same as 2; the sets logged meanwhile are sent into the phone's workout | 1 |
| 4 | Forgot to close another workout on the phone, or runs an empty one there | The watch logs on its own and tries again during later rests, so finishing the old one on the phone is enough | 1 |
| **Log** | | | |
| 5 | Logs on the watch | The phone shows the set and starts its rest display | 1 |
| 6 | Ticks a set on the phone | The watch shows it as logged and moves to the next set. No rest starts on the watch | 2 |
| 7 | Logs the same set on both | One set. The later one wins | 1 |
| 8 | Watch dies, the lifter goes on with the phone | Everything sent so far is there. When the watch is back, it takes over what was ticked meanwhile (step 2) or asks to finish | 1 |
| **Edit** | | | |
| 9 | Corrects a logged set on the watch | Sent like any other change | 1 |
| 10 | Corrects a logged set on the phone | See [Correcting a logged set](#correcting-a-logged-set-on-the-phone) | 2 |
| 11 | Un-ticks a set on the phone | Opens on the watch with its values still in it: one START logs it again | 2 |
| 12 | Changes the target of a set on the phone ("Edit Target"), the program, the gym or a 1RM | New weight and reps on the watch | 2 |
| 13 | **Types a weight or reps into a set that is not ticked yet** | The typed values count, unless the lifter changed the same value on the watch. The watch shows the weight in most cases, the reps only after START. See [Values typed into an open set](#values-typed-into-an-open-set) | 2 |
| 14 | Goes lighter for the rest of the exercise | On the watch: the changed weight carries over, as today. A new target from the phone replaces a carried weight, but not one changed on that very set | 1 / 2 |
| **Swap** | | | |
| 15 | Machine taken, swaps on the phone before the first set | New name, weights and equipment on the watch | 2 |
| 16 | Swaps after two sets | The two sets stay as lifted, the open ones change | 2 |
| 17 | Wants to swap on the watch | Not possible, the API has no swap | – |
| **Add** | | | |
| 18 | Adds a set on the watch (hold UP) | Appended in Liftosaur | 1 |
| 19 | Adds a set or warmup on the phone | Appears on the watch | 2 |
| 20 | Adds a set on both | Two sets; one has to be deleted | 1 |
| 21 | Adds an exercise on the phone | Appears on the watch. Without history it has no weight and no reps, both show "–" and START asks for them | 3 |
| **Delete, skip** | | | |
| 22 | Deletes a logged set on the watch | It is open again in Liftosaur. The API cannot remove a set; an open one does not count at the end | 1 |
| 23 | Deletes a set on the phone | Gone on the watch | 2 |
| 24 | Removes an exercise or changes the order on the phone | See step 3 | 3 |
| 25 | Skips an exercise | Nothing to do on either side | 1 |
| **Rest, notes** | | | |
| 26 | Changes the running rest on the phone | Not visible to the watch, the API has no rest clock. The watch keeps its own | – |
| 27 | Types notes on the phone | They stay. The watch sends no finish notes for a workout that was live, because they would replace the phone's | 1 |
| **Finish** | | | |
| 28 | Saves on the watch | The phone closes the workout by itself | 1 |
| 29 | Taps Finish on the phone | The watch vibrates once and opens Resume / Save / Discard with Save selected | 1 |
| 30 | Finishes on the phone while the watch has unsent sets | As 29. The sets are missing in Liftosaur; the summary names them | 1 |
| 31 | **Taps Finish on a phone that is not up to date**, before or after Save on the watch | **Liftosaur keeps the phone's version: the watch's sets are lost, often their progression too.** Rare, see [Check after the finish](#check-after-the-finish) | 1 |
| 32 | Discards on the watch | Discarded in Liftosaur too | 1 |
| 33 | Deletes the workout on the phone | As 29, with Discard selected; the usual question follows | 1 |
| 34 | **Does the whole day on both, the watch without a connection** | **Today Liftosaur gets the day twice and raises the weights twice.** See [The same day twice](#the-same-day-twice) | 1 |
| 35 | Corrects something the next day | In Liftosaur's history, as today | – |

Two journeys stay weak whatever NextSet does: 17 (swap on the watch) and 26 (rest changed on the phone).
Liftosaur's API offers neither. Journey 13 works, but the watch cannot show typed reps beforehand.

### What Liftosaur's own Apple Watch app does

Read in its source, not run. It has a much easier job: it holds a full copy of the account and runs Liftosaur's
own code, while NextSet only has the public API.

| Apple Watch app | For NextSet |
| --- | --- |
| Sends no events. It compares its state with the last one it synced and sends the difference, to the phone and to the server | Confirms the computed outbox |
| When a set was logged while a merge was running, it merges again | Adopted: the commit counter in step 2 |
| A value still being dialled is not overwritten by an incoming change | Same as R4 |
| A set ticked on the phone moves the watch to the next set | Same as journey 6 |
| Deletes a finished workout only after the phone has said that it has it | Adopted: the finished job stays until the check after the finish |
| Offers add set and delete set on the watch, no swap and no target change | The same split as here: the phone is the place for these |
| Sees typed values of open sets, the rest clock and the exercise shown on the phone | Typed weights only indirectly, the rest not in the API. The first one is worth asking for |
| Every change carries a version, so an un-tick and an old state can be told apart | Not in the API, so NextSet needs [the signs](#un-ticked-or-lost) |
| Ends the workout at once when the phone finishes it | NextSet asks, because it may hold unsent sets and a Garmin activity |
| Shows a small spinner while syncing and a red cloud on failure | Not taken over: it does not change what to do next |

## Rules that never break

The design and the test harness are both built on these.

| | Rule |
| --- | --- |
| R1 | **The watch runs the workout.** START, BACK, UP and DOWN never wait for a request. A START press saves exactly what it saves today: one commit. |
| R2 | **A logged set never disappears by accident.** Only a deliberate step opens or removes it: Delete on the watch, or un-ticking or removing it on the phone. A write that got lost, on the server or through a phone that was not up to date, is sent again. |
| R3 | **The upload at the end stays.** It compares with the server and sends whatever is missing. Live sending only makes it shorter. |
| R4 | **Nothing changes under the thumb.** No change from the phone is applied while an editor, a question or a confirmation is open, during a timed set, or within 2 s of a key press. |
| R5 | **No live work near an alert.** No request, merge or save from 3 s before to 3 s after a vibration (the 2026-10-29 firmware crash). |
| R6 | **Off means off.** With the setting off, the app sends the same requests and stores the same records as before. |
| R7 | **When in doubt, go offline.** Anything unexpected ends the live link for this workout, never the workout. |

## What Liftosaur does

These facts shape the design. In the harness each one becomes a test.

| Fact | | Consequence |
| --- | --- | --- |
| `POST /workout/start` with the same program, day and `startTime` returns the open workout (200) with the same set ids. Another `startTime`: `409 workout_already_active`. | tested | The upload at the end can run unchanged on a workout that is already open. |
| Set writes are last-writer-wins and can be repeated. Every reply is the whole workout: 16 KB of JSON for 5 exercises, 33 KB for 10 with 4 sets and 2 warmups each. In the watch's memory that is up to 95 KB. | tested | No conflict protocol is needed, but every reply is expensive. |
| `POST /workout/sets` is all or nothing: one unknown set id rejects the whole batch. | tested | After a rejection, sets go one by one. |
| Two writes at the same moment are both answered with 200, and **one of them is lost**. The server reads the user record, changes it and stores it without checking for another save in between. Reproduced with two API writes and a database delay of 10 ms; a phone sync that read before the watch's write and stores after it drops that write too. | tested | A set the server confirmed can still be missing. R3 is needed, not just careful. |
| Prompted variables must come with the last open set of an exercise, and with every set that also asks for an RPE. On a set that is already complete they are ignored. | tested | They go with every set, as in today's upload. The last set waits until the question on the watch is answered. |
| Reps, weight and RPE of a completed set can be changed by sending it again. `completed: null` opens it. | tested | Corrections need nothing special. |
| The server stamps a set with the time it arrives. | source | Sets sent live get real times inside Liftosaur, late ones do not. [Issue 728](https://github.com/astashov/liftosaur/issues/728) stays useful. |
| A swapped exercise keeps its `entryId`, its set ids and its finished sets. Name, `exerciseId` and open weights change. | tested | Match by set id first, never by name. |
| Added sets get new ids, removed ones disappear, and ids move along when the order changes. | tested | Merging by set id works for steps 2 and 3. |
| Adding a set to an exercise whose `entryId` appears twice is refused: `409 ambiguous_entry`. A program cannot contain such a pair, and an exercise added on the phone gets a random id of its own. | tested | Practically impossible; the set then stays on the watch. |
| **A phone that is not up to date can undo a confirmed set.** It swaps an exercise in which the watch has just logged: the logged set is open again. It removes the set or the exercise: gone. Editing a target or note, reordering, adding or ticking other sets does no harm. | tested | The merge has to tell this from an un-tick |
| **A phone that is not up to date and taps Finish** stores its own version. The watch's confirmed sets are missing, also when the watch had finished the workout before. Their progression is missing too when the watch had not finished; when it had, it is undone only if the phone's finish changes the program itself. A tick on the phone before that is enough to sync it, and after a sync a finished workout is no longer offered. | tested | Check after the finish |
| The newest history record is small: about 400 bytes for three exercises (`GET /history?limit=1`). | tested | Cheap to look at before and after |
| Writing a record back (`PUT /history/{id}`) restores the sets, not the progression. Deleting it and sending the workout again restores both, but exercises that had already progressed do so a second time if their progression adds to the program's weight (`weights += 2.5kg`). With `lp` the result is right, it starts from the lifted weight. | tested | Two kinds of repair |
| **A day that is already finished can be started again** with another `startTime`: two records, and the weights go up twice. | tested | The same day twice |
| **Values typed into an open set** are not returned as such: `weight` and `reps` stay the target and `completed` is null. But `plates` and `loading.total` follow the typed weight. | tested | `loading.exact` is true and `loading.total` differs from `weight`: a typed weight. Not with weights the plates cannot make (`exact` is false then, as with an odd target) and not for exercises without equipment |
| **A set completed without `weight` or `reps`** gets the typed value, or the target when nothing was typed. After Delete or an un-tick it gets the **old logged values** again. | tested | Leave out what the lifter did not change, but only for a set that was never logged. Not documented, so a contract test watches it |
| `notes` in the finish replaces the notes typed on the phone. Without it they stay, also those of single exercises. | tested | No finish notes after a live workout |
| An added exercise without history has one set with `reps: null` and `weight: null`. A one-sided one is refused without `repsLeft`. | tested | NextSet rejects such a set today ("set has no reps"); step 3 needs it |
| Every write triggers a silent push to the phone, which then syncs. The app also syncs when it comes to the front, but does not ask on its own in between. | source | How long that takes, and how often iOS skips it: to measure |
| A set sent by the watch sets the rest timer in the phone's workout. | tested | Whether the phone also alerts: to measure |
| After a finish, repeating it answers 200, starting again answers `409 workout_start_time_taken`, and a set write answers `no_active_workout`. | tested | A workout ended on the phone is recognised without extra requests. |
| `DELETE /workout/current` needs `startTime` in the JSON body (400 without it). | tested | A Connect IQ app sends the body only when the `Content-Type` header is set to `Communications.REQUEST_CONTENT_TYPE_JSON`; without it `startTime` goes into the address and the server answers 400. Tested in the simulator on fr965 and fenix6xpro: 200 and the workout is gone, a repeat gets `404 no_active_workout`. A real watch sends through the phone app, so it still has to show the same. |

## Architecture

One path, not two modes: the watch works on its own copy, and a **link** compares that copy with the
server whenever the phone is there.

```mermaid
flowchart LR
    key[Key press] --> session[(Session on the watch)]
    session --> diff{Differs from what<br/>the server confirmed?}
    diff -- yes, phone near --> send[POST /workout/sets]
    diff -- yes, no phone --> wait[Wait, try again later]
    send --> reply[Reply: whole workout]
    poll[GET /workout/current<br/>while resting] --> reply
    reply --> merge[Merge, steps 2 and 3 only]
    merge --> session
    session --> finish[Save: upload as today,<br/>only what is missing]
```

### The outbox is computed, not stored

There is no queue of events. For every set the link knows the text of what the server last confirmed, for
example `5|6000|85` for reps, load and RPE. A set needs sending when its current text differs.

- Corrections, deletions, late RPE answers and a crash at any point need no code of their own.
- Losing the confirmations is harmless: everything is sent again, and repeating is safe.
- The text saved after a reply is the one that was **sent**. A set changed meanwhile differs again.

### Stored data

| Where | What | Written |
| --- | --- | --- |
| Session slot, new optional field `sid` | Liftosaur's set id, or our own id for a set added on the watch | Once after the start reply, then only when a merge changes the workout |
| Session exercise | `liftosaurEntryId` exists already | |
| New small key `live` | Session id, state, start time, reason when off, confirmed text per set id | After each reply, like the `ckpt` key |
| Upload job, new optional fields per set | `sid`, and whether the set was confirmed | At the end, with the job |

Set ids travel inside the session, so a set and its id can never get out of step. With the setting off
none of these fields is written (R6).

### States of the link

| State | Meaning | Next |
| --- | --- | --- |
| `off` | Setting off, no key, or ended for a reason that Diagnostics shows | stays for this workout |
| `waiting` | No phone, too little memory, another workout open in Liftosaur, or an older upload must go first | `opening` |
| `opening` | `GET /workout/next` as a check, then `POST /workout/start` (the order the upload uses today) | `open`, `joined`, `waiting` (another workout is open), `off` |
| `open` | Set ids known, differences are sent | `ended`, `off` |
| `joined` | Like `open`, but the workout was started on the phone and its start time is used, also for the finish | `ended`, `off` |
| `ended` | Finished or discarded on the phone; the finish screen opens at the next quiet moment | saved or discarded on the watch, or resumed without the link |
| `discard` | Discarded on the watch, the server does not know yet; survives a restart | removed |

Liftosaur allows one open workout, so the order of requests is fixed: a pending discard, then older
uploads, then the live workout with its look at the newest record. The webhook and the routine refresh come last, as today.

### Code

| File | Content | Tested by |
| --- | --- | --- |
| `source/LiveLogic.mc` (new) | Pure: confirmed text, what to send, when work is allowed, next state for each reply | unit tests, fuzz |
| `source/LiveMerge.mc` (new, step 2) | Pure: compact form of a reply, merge into a session | unit tests, fuzz, bench |
| `source/LiveLink.mc` (new) | Runs the states and the staged steps | bench |
| `LiftosaurSync` | Lends its one request slot, its one timer and its deadline; `/workout/sets` body shared with the upload | existing tests |
| `SessionController` | Three hooks: workout started, session committed, workout ended | existing tests |
| `UploadLogic.mapLive` (new) | Maps the final upload by set id; without ids `mapChecked` as today | unit tests, bench |
| `Store`, `Prefs`, `Breadcrumb` | Key `live`, setting `liveSync`, new crash steps 13 to 15 | unit tests |

No new timer (three is the limit) and no second request at a time. A rough guess is 1,000 to 1,500 lines
for the app and about the same for the harness.

## Step 1: send sets

1. **START** creates the workout exactly as today. The link begins at the first quiet moment.
2. **A set is logged.** After 3 s (logging vibrates), outside alerts (R5) and with no question open for that set, everything
   that differs goes out in one `POST /workout/sets`. Weight or reps are left out when the lifter did not
   change that value, the last reply had the same target as the watch, **and** the set has never been logged
   before. Then a value typed on the phone wins over the plan. In every other case they are sent, as today.
3. **The reply** is checked for the right workout and dropped. A reply too large for the watch
   (-402, -403) counts as confirmed, as in today's upload.
4. **Without the phone** nothing is tried. When the phone is back, one request sends everything.
5. **Save** makes the upload job as today. After the start reply `mapLive` sends a set when the server
   shows it as open or the watch has an unconfirmed change. Everything else stays as the server has it, so
   a correction made on the phone survives. Nothing left to send: straight to finish.
6. **Discard** sets the state `discard` and sends the `DELETE` when possible.
7. **No finish notes** for a workout that was live. Extra warmups then stay in the watch's history only.

| What goes wrong | What happens |
| --- | --- |
| Timeout, no connection, HTTP 408, 429, 5xx | Try again with the next set, or after 30, 60, then 120 s |
| Reply lost after the server applied it | Sent again, no effect |
| `set_not_found`, `entry_not_found`, `ambiguous_entry`, `missing_set_input` | Batch is sent one by one; a refused set waits for the upload at the end |
| Three refused sets, any other 4xx, start reply that does not fit | Link off for this workout, reason in Diagnostics |
| 401, 403 | Link off; the upload at the end shows the error as today |
| `no_active_workout` | State `ended` |
| Another workout is open in Liftosaur | Same program, week and day: join it. Any other: back to `waiting`, next try during a later rest, 5 minutes apart at the least. Only the short refusal is loaded, not the preview again |
| Not enough memory for a reply | Back to `waiting`; everything goes at the end |
| NextSet crashes in a live step | The workout resumes with the link off (`Breadcrumb.hold`) |

### How step 1 is built

Settled 2027-01-01, where it differs from the text above it counts:

- **The stored session does not change.** The set ids live only in the record `live`; `sid` in the session comes with
  step 2, when a merge needs it. A session written with the setting on is the same as one written with it off.
- **Values are always sent**, as in today's upload. Leaving out what the lifter did not change (typed values, journey
  13) comes with step 2, which also shows them.
- An older upload that still waits goes first, and NextSet does not retry it during a workout. When the phone comes
  back only after START, this workout is therefore not sent live; both go up in order at the end.
- The setting offers Off and Send sets. Send and receive is added with step 2.

Record `live`, one plain key like `ckpt`: `{"id": session id, "state", "startTime": ms, "reason": String or null,
"sets": {key: [set id, confirmed text or null]}}`. `key` is the session's `entryId`, `|` and the slot number (warmups from
`Model.WARMUP_BASE`). The confirmed text is null as long as nothing was sent for that set.

| Part | Files | Needs |
| --- | --- | --- |
| **1a Foundation** | `LiveLogic.mc`; `live` in `Store`; setting `liveSync` in `Prefs`; `UploadLogic.mapLive` and its job fields in `Model` | – |
| **1b Link** | `LiveLink.mc`, hooks in `LiftosaurSync` and `SessionController`, joining, discard, Diagnostics with reply times | 1a |
| **1c Bench** | The Send, Crash and journey scenarios of step 1, a broken build per new check | 1a; runs with 1b |
| **1d Endings** | Finished on the phone, check after the finish | 1b |

### Joining a workout started on the phone

`409 workout_already_active` at the start: ask `GET /workout/current`. Same program, week and day, and started
between 3 hours before the watch's START and its Save: the link uses that workout's start time (`joined`).
`mapChecked` finds the set ids by exercise and position, as in today's upload. The upload at the end does the
same when the watch had no connection before.

This belongs to step 1: without it, everybody who starts on the phone gets a blocked upload at the end, as
today. In step 1 the watch does not show what is already ticked on the phone; logging such a set again overwrites
it.

### Finished on the phone

One vibration, then Resume / Save / Discard with the caption "Finished on phone" and Save selected. The rules
R4 and R5 apply, so it never interrupts a set. Without this the Garmin activity would run on until somebody
notices. Resume keeps logging on the watch only.

### Check after the finish

Reading the record costs one tiny request and answers the only question that matters: is everything there? The
finished upload job stays on the watch until this check is done.

- **Phone finished first:** checked before the summary.
- **Watch finished:** checked once more at the next launch, because the phone can still replace the record until
  it has synced.
- **Sets missing:** "3 sets missing in Liftosaur", with their names in Diagnostics. It never repairs anything on
  its own, because somebody may have corrected the record on purpose.

It takes a phone whose first action after the watch's sets is Finish, before it has synced. That should be rare, so
the first version only tells. If the beta shows that it happens, a "Restore?" follows:

- **The watch had not finished, and no logged set is left in the record:** delete it and send the workout again
  with the weights that were lifted. Sets and progression are right.
- **Everything else**, also when the answer to the watch's finish got lost: write the missing sets into the
  record and say that the next weights need a look. Sending everything again could raise weights twice.

### The same day twice

Whoever ticks and finishes the day on the phone while the watch logs it without a connection gets two records.
Before a workout is opened in Liftosaur, live or by the upload, NextSet therefore looks at the newest record. Same
week and day, and started between 3 hours before the watch's START and its Save: the upload waits and asks
"Already in Liftosaur. Add it again?" Skip is preselected.

This needs no live link. Today's app has the same gap, so the check is built and tested on its own, before step 1.

## Step 2: take over sets and swapped exercises

### When the watch looks

- Every reply to a sent set is used, so most changes arrive for free.
- While a rest or its overtime is on screen: `GET /workout/current` every 20 s, at most 6 times in a row
  without a change. Liftosaur asks for no more than every 10 s.
- Once when the Overview opens and when NextSet comes back, if the last reply is older than 10 s.
- Never while a set is being done.

A reply that arrives at a bad moment (R4, R5) is dropped and asked for again later. Raw replies are never
kept: at up to 95 KB they are the largest thing in memory.

### From a reply to the screen

Each step runs in its own 150 ms callback, like the sync: check the envelope, reduce the reply to a
compact form (reusing `Catalog`'s projection), merge into a copy of the session, validate and save, redraw.
No difference: stop after the merge, no save.

These steps take more than half a second, and START works all the time (R1). Every commit raises a counter; when
it has changed by the time of saving, the merge starts again from the compact form. Otherwise a set logged in
that moment would be lost.

### Merge rules per set, matched by set id

| Server shows | On the watch | Result |
| --- | --- | --- |
| New target | Set open, not touched (a weight carried over from the set before counts as not touched) | New target and new draft |
| New target | Set open, already changed with UP/DOWN | The lifter's draft stays |
| Typed weight (`loading.total`) | Set open, not touched | Shown as the draft, still counted as not touched |
| Completed | Open | Logged with the phone's values, marked as from the phone. FIT lap written in a later step. No rest starts, because the time is unknown |
| Other values | Logged and confirmed | The phone's values, also in the watch's history. Once the watch has them, a second FIT lap with the new values replaces the first, like a correction on the watch today |
| Other values | Logged, change not confirmed yet | The watch's values, sent again |
| Open, and no reply after our own write has shown it as logged | Logged on the watch | A lost write: stays logged and is sent again |
| Open, although a later reply had shown it as logged | Logged on the watch | Un-ticked, if [the signs fit](#un-ticked-or-lost): opens again with the logged values still in it. The first lap is marked void, like Delete on the watch. Otherwise lost: sent again |
| Open | Logged from the phone | Open again |
| Set is gone | Open | Removed, unless it was added on the watch and not sent yet |
| Set is gone, although a later reply had shown it | Logged on the watch | Same signs: removed here too, lap marked void. Otherwise it stays logged and is named at the end |
| Set is gone, never seen in a later reply | Logged on the watch | Stays logged; a set added on the watch is added again |
| Unknown set | | Added at the same position |

Warmups follow the same rules. Sets added on the watch beyond the plan's warmups still go into the finish
notes.

**A swapped exercise** changes name, load type, unit, equipment and weight step of the open sets. Logged
sets and their laps keep what was lifted. If a swap would mix kg and lb in one exercise, the watch keeps
its version and says so.

**Two properties make this testable:** merging the same reply twice changes nothing the second time, and
merging a reply that matches the session changes nothing at all.

### Un-ticked or lost?

A reply looks the same whether somebody un-ticked a set or a phone that was not up to date overwrote it. The
watch takes it as deliberate only when all of these are true:

- the set was logged more than 60 s ago, and a later reply had shown it as logged,
- it is the only set of the exercise that opened or disappeared since the last look,
- the exercise itself was not swapped in the same look.

A wrong guess is cheap in both directions: an opened set keeps its values, so one START logs it again, and a set
sent again by mistake can be un-ticked once more, this time after the 60 s.

### Values typed into an open set

Typing 85 into the next set on the phone and then pressing START on the watch is the most natural thing to do
with a phone in the hand. It must not log the old 95.

- **Writing:** the watch leaves out what the lifter did not change (step 1, point 2), so Liftosaur logs the typed
  values. The reply contains them, and the watch takes them over.
- **Showing:** a typed weight is read from `loading.total` before the reply's `loading` block is dropped. Typed reps
  and weights the plates cannot make stay invisible until START.
- **In step 1** the reply is not used, so the watch's own history and the Garmin lap keep the planned value.
- Both rely on behaviour that Liftosaur does not promise. The [first wish](#worth-asking-liftosaur-for) would make it
  official.

### Correcting a logged set on the phone

The expected use: something was logged wrong, and typing is easier on the phone.

- **Step 1:** the correction stays in Liftosaur, because the final upload only sends sets that are missing
  there or changed on the watch since. The watch's own history and the Garmin laps keep the old values.
- **Step 2:** the watch takes the correction over with its next look, so with the next logged set or within
  about 20 s during a rest.
- If the same set was changed on both, a change on the watch that was not sent yet wins.
- A correction after the last look and before Save stays in Liftosaur, but does not reach the watch's history
  or the Garmin activity.
- A written lap cannot be changed: the Garmin activity shows the old lap and the new one.

### How step 2 is built

Settled 2027-01-01, where it differs from the text above it counts. Setting value 2, "Send and receive"; with 0 and 1
requests and stored records stay exactly as they are.

**Ids travel with the sets.** Phone changes move slot numbers, and session and record are two writes. So with value 2
every slot, warmups included, carries the optional field `sid` (Liftosaur's set id), stamped by the first merge after
the workout is open. A set added on the watch to such an exercise gets its own new id at once. The record `live` keeps
its form and its keys `entryId|slot`, but `LiveLogic.rekey(session, record)` puts its rows in the session's order by
id: after every merge, when a record is loaded, and before Save. The session is written first, then the record; a crash
between them costs at most a repeated send. A set added on the watch that Liftosaur does not have yet has the reserved
text `Liftosaur.LIVE_NEW`: sent with `append` once it is logged, also by the final upload, never sent while open.

**One rule instead of a table.** B = the record's text, W = the watch's, S = the server's (the five values of
`LiveLogic.rowText`, without prompted answers, which a reply does not repeat; "" for an open set).

| | Result |
| --- | --- |
| S = W | nothing to do; the record takes it |
| S = B | the watch's version stays and is sent if it differs |
| W = B, S differs | the phone's version, except the two rows below |
| W, B and S all differ | the watch's version, sent again |
| S open or gone, W = B logged on the watch | un-ticked or removed only with [the signs](#un-ticked-or-lost); else open: sent again, gone: stays and is not sent |
| S open or gone, W logged from the phone (`completed["phone"]`) | follows the phone |

"A later reply had shown it" is kept in memory only, and the reply to the write of that very set does not count. After a restart a set counts as not shown, so it is sent again
rather than opened.

**Open sets.** `planTargets` and the draft follow the server's target. A field the lifter changed on that very set stays:
`updateDraft` marks it in the draft (`ownLoad`, `ownReps`; `durationEdited` exists), only in slots with a `sid`. A carried
weight is not marked. A typed weight becomes the draft without a mark. An un-ticked set keeps its logged values, marked.

**Typed values.** In the first live write of a set, weight or reps are left out when the value equals the target and is
not marked, and the target is not null. Reps of an AMRAP set and an asked weight (`60kg+`) are always sent: Liftosaur
refuses the set without them (`missing_set_input`), so a value typed there on the phone does not count. The reply then shows what was logged. The final upload always sends the values:
without a connection between typing and Save, the watch's count. The same holds when Save comes before the watch could
take over the reply to a set it sent without weight or reps.

**Order.** Server sets in the server's order, then the sets only the watch has. The record's planned count is the number
of server sets. `rest`, `lastCompleted` and `timedRun` move along; a rest whose set opened or went ends. A phone tick
starts no rest and ends none.

**Swap.** Same Liftosaur entry, other `exerciseId` or name: name, equipment, type, unit, step and targets are new, all
open drafts too, marked or not; "last time" is empty. A swap can also add or remove sets and warmups in the same look. With a logged set and another load type or unit the watch keeps its
version of the exercise. This, more than 10 sets in an exercise and more than 60 in the workout are "not shown".

**Memory.** A parsed reply takes about 3 KB per set, two thirds of it `loading` (probe in the simulator, 2027-01-01). With a
workout running, the fr255s has 133 KB left while it holds a reply of 30 sets, and 13 KB with 60; the fenix6xpro has 736 KB
with 60. So the reply callback looks at the free memory first: below a floor of 60 KB, and on -402 or -403, the reply is
dropped, the watch stops looking for this workout and says "Phone change not shown" once. Logged sets still go out.
The floor is a guess until a real fr255-class watch has been tried.

**Not in step 2:** entries the record does not know are taken out of a reply before it is checked (one without reps would
make all of it unusable). Entries missing in the reply are left alone.

**Applying.** Reply callback: note only. Then one timer step each: check, reduce (and free the reply), merge in parts that
fit the watchdog, commit, record, one FIT lap per step (new values, or void). If the session changed since the merge
began, drafts included, the merge starts again from the reduced form. Only over the Overview or the exercise screen,
outside its edit mode, 2 s after the last key and in the quiet times of step 1; else the reply is dropped and asked for
again.

```
LiveMerge.reduce(reply, record) as Array?            // takes the unknown entries out, null: not usable
  [[session entryId, Catalog entry, working sets, warmups], ...]   a set: [set id, text, typed load100 or null]
LiveMerge.merge(session, record, looks, seen, now, config) as Dictionary?   // null: nothing changed; looks may be a part
  {"session", "record", "laps" [[entryId, lap payload], ...], "changed" [entryId, ...], "notShown" Boolean}
Catalog.projectEntry(...), Catalog.sessionExercise(...)             // taken out of projectChecked and createSession
```

Two properties are tested with random input: merging the same reply twice changes nothing the second time, and a reply
that matches the session changes nothing at all.

| Part | Content | Needs |
| --- | --- | --- |
| **2a Merge** | `LiveMerge.mc`, the two functions out of `Catalog`, `sid`, `rekey`, `LIVE_NEW`, marks, unit and fuzz tests, heavy steps in the watchdog probe | – |
| **2b Link** | Looks every 20 s, staged applying, laps, "Changed on phone", "Phone change not shown", the setting | 2a |
| **2c Bench** | The phone's changes in the test server, scenarios for journeys 6, 8, 10 to 16, 19, 23, the collisions, the old phone; a broken build per new check; phone changes in the random runs | runs with 2a |

## Step 3: take over exercises

| On the phone | On the watch |
| --- | --- |
| Exercise added | Projected like a synced one and inserted at its position. "Last time" values are read in a step of their own. Without target reps and weight both show "–", and START asks for them, as `askLoad` does for the weight today |
| Exercise removed, nothing logged on the watch | Removed. If it is on screen: back to the Overview |
| Exercise removed, sets logged on the watch | Stays, no longer sent, named once at the end ("Uploaded · 1 exercise missing"). The API cannot put it back |
| Order changed | New order; the exercise on screen stays on screen |
| Superset changed | Taken over; the next switch follows it |
| More than 12 exercises, 10 sets each or 60 in total | Not taken over. "Phone change not shown" once; logged sets still go out by id |

Such a change never opens the finish screen, even when it leaves no open set. Only finishing or discarding on the
phone does.

### How step 3 is built

Settled 2027-01-01, where it differs from the table above it counts. Nothing new in the setting: it belongs to "Send and
receive". Exercises are told apart by the session's own `entryId`; the record maps it to Liftosaur's entry and set ids.

**Order of work.** The looks of a reply now hold every entry, unknown ones with `null` as session id. After the merge of
the known ones (step 2, unchanged) come, each in callbacks of its own: remove, add one exercise per callback, put in order.
Then one commit, one record and the laps as today. A change meanwhile starts it all again from the looks.

| | Rule |
| --- | --- |
| Removed | Open sets and sets ticked on the phone go. Sets logged on the watch stay, marked `LIVE_GONE`, always, without the signs of an un-tick: one exercise with lifted sets is worth more than a tidy list. No working set left: the exercise goes, logged warmups with it (void laps). Back in a later reply: it is an exercise again |
| Last one removed | Not taken over, "Phone change not shown": a workout keeps one exercise |
| Present but without working sets, or not usable | Counts as present, is left alone |
| Added | New `entryId`, a number no exercise of this workout ever had (optional session field `lastEntry`). "Last time" from the watch's own cache. Sets ticked already are logged as in step 2 |
| No reps in the plan | Flag `askReps`, the twin of `askLoad`: "–" on the screen, START opens the editor, the value is always sent |
| Too many (12 exercises, 10 sets, 60 in all) or not usable | That one is left out, "Phone change not shown" once; the others are taken over |
| Order | The server's. An exercise only the watch still has stays behind the one it followed |
| Superset | The label follows the server; the running rest is not changed |
| Rest, last set, timed set | Of a removed exercise: as for a removed set in step 2 |

**Screens.** The Overview remembers the selected exercise by `entryId`, not by position; is it gone, the one that took its
place. The exercise screen of a removed exercise goes to the Overview. No finish screen opens by itself. "Changed on
phone" over the Overview also when the list changed.

**Upload.** The exercises of the job follow the session. If the workout is gone in Liftosaur and the day is uploaded as in
today's app, an exercise the program does not have is named as missing, like today.

| Part | Content | Needs |
| --- | --- | --- |
| **3a App** | `LiveMerge`, `LiveReceive`, screens, `askReps`, unit and fuzz tests, watchdog steps | – |
| **3b Bench** | Scenarios for the table, one broken build per new check, exercises in the random runs | runs with 3a |

## What the lifter sees

- **Nothing new on the set screen.** No link icon: it would not change what to do next.
- **"Changed on phone"** in the bottom row for 4 s, only when the shown exercise changed. Without it a
  different weight looks like a bug.
- **"Finished on phone"** or **"Discarded on phone"** as the caption of the finish screen, which opens by itself. The
  workout in Liftosaur is not created twice.
- **Summary:** the check mark as today.
- **Phone setting "Live workout":** Off, Send sets, Send and receive. Read at START only, like Save Garmin
  activity. Off in 0.9.0.
- **Diagnostics:** "Live: open, 14 sets sent" or "Live: off, HTTP 400 missing_set_input".
- **README:** Liftosaur shows its own rest timer for each set. If both alert, turn off its rest timer notification.
  Finishing on the phone can also save the workout to Apple Health; with Garmin Connect writing there too, it
  appears twice. Saving on the watch avoids that.

## Budgets

| What | Limit | How |
| --- | --- | --- |
| Watchdog per step | 75 % on fr255s, the limit used today | `scripts/watchdog.sh` with new steps: build request, reduce reply, merge, save |
| Free memory before a live request | `SYNC_NEED_DAY` (110 KB) | Existing guard. Free memory **during** a workout on a 512 KB watch: to measure |
| Extra saves per set | One write of the small key `live` | Commit counter in the bench |
| Transfer time and battery | To measure on the FR965 | Gate 5. If a normal reply takes longer than a short rest, only step 1 is offered until Liftosaur has a short reply |

## Test harness

How to use it: [bench/README.md](../bench/README.md).

The harness comes **first** and runs against the app that is in the store today. That gives a baseline,
and it may find bugs that already exist.

### Idea

Run the real NextSet in the simulator against Liftosaur's **real server code** on this Mac, with a program
playing the phone and one playing the lifter. A self-written fake server would only repeat our own
misunderstandings.

```mermaid
flowchart LR
    subgraph Simulator
        robot[Robot: presses keys] --> app[NextSet, bench build]
    end
    app <--> faults[Fault proxy]
    faults <--> server[Liftosaur's handler,<br/>in-memory database]
    phone[Phone player:<br/>swap, add, tick, finish] --> server
    judge[Judge: checks the rules] --- server
    judge --- app
```

| Part | How | State |
| --- | --- | --- |
| **Server** | Liftosaur's own request handler (`getRawHandler`) with the in-memory database of its tests (`buildMockDi`), behind a small HTTP wrapper. Pinned commit, cloned outside the repo | Runs, `bench/server/` |
| **Fault proxy** | Per request: drop before the server, drop the reply, delay, repeat, cut the JSON, answer 401 / 429 / 500, or ask the app to act as if it got a Connect IQ code (-104, -300, -402, -403) | Runs, without "repeat" |
| **Phone player** | Liftosaur's own app code without its screens (`MockReducer`, `Thunk_sync2`), so taps, merging and syncing are the real ones. It can be held back on purpose to play a phone that is not up to date | Runs, `bench/server/world.ts` |
| **Robot** | `WatchUi.getCurrentView()` (API 3.4) returns the active delegate; the robot calls its `onStartKey`, `onUpKey` and so on. It fetches its script from the server, so one build runs every scenario | Runs, `bench/app/Robot.mc` |
| **Bench build** | A throwaway copy, patched like `scripts/watchdog/probe.py` does today: server address, short waits, robot, own app id. The store app gets no test switch | Runs, `bench/app/build.py` |
| **Judge** | Compares the watch's session and history with Liftosaur's history and the list of actions | Checks 1 to 6 run, 7 is open |

Setting up the server takes a sparse clone, `bun install --ignore-scripts`, a copy of `localdomain.default.js`,
`scripts/build-markdown.js`, and one bundle in which the phone app's native modules are replaced by the stubs
Liftosaur ships in `src/utils/rnStubs`. A database delay is needed, or collisions never happen.

The simulator refuses `http` addresses with -1001 until "Use Device HTTPS Requirements" is off. A script does that
with the line `UseHttpsRequirements=0` in the simulator's `simulator.ini`, written while the simulator is closed.
The bench adds it for its own run and takes it out again, all while it holds the simulator queue (`scripts/sim.sh`).

Safety: the build script stops if `www.liftosaur.com` is still in the patched source. The bench creates its
own account and key, so no real key is ever involved.

### Levels

| Level | What | When |
| --- | --- | --- |
| 1 Unit and fuzz | `LiveLogic` and `LiveMerge` with the existing seeded mutators; the two merge properties; replies recorded from the bench as fixtures | every change |
| 2 Contract | Only the server part, no simulator: every row of "What Liftosaur does" is a test. Runs in GitHub Actions against the pinned commit, weekly against Liftosaur's newest one, so an API change shows up before users notice | weekly |
| 3 Scenarios | The table below, on fr965 | before a merge |
| 4 Random runs | Seeded random lifter, phone and faults. A failure prints its seed and is then shortened by leaving out steps | an hour, once saving or upload is rebuilt |
| 5 Budgets | Watchdog and memory with the largest workout | before a release |
| 6 Watch | Beta app on the FR965 with a separate Liftosaur program, so progression of the real one is untouched | gate 5 |

### Scenarios

| | Scenario |
| --- | --- |
| **Journeys** | Every row of [the journeys](#how-people-use-watch-and-phone-together) that says step 1, 2 or 3, once with the phone up to date and once with it held back |
| **Today's app** | Full workout; offline workout; four queued workouts; restart during each request; discard; program changed before the upload |
| **More than 60 sets** | A day with 60 sets including warmups, plus one set added on the watch, everything logged. The upload was refused for good until 0.8.0 |
| **Send** | Phone gone for one set, for the whole middle, at Save, at Discard; reply lost after each kind of request; correct and delete before and after confirmation; RPE and prompted variables; timed and one-sided sets; pounds; an older upload waiting at START |
| **Crash** | App killed after each stored write and each request, then started again |
| **Phone ends it** | Finished or discarded on the phone while resting, while a set is logged offline, during Save |
| **Take over sets** | Each row of the merge table, once on the shown exercise and once on another; during an editor, a question, a timed set, the last 3 s of a rest |
| **Collision** | Phone and watch save at the same moment, so one write is lost; START pressed during each step of a merge |
| **Typed values** | Weight, reps, both, a weight the plates cannot make, a changed unit; with and without a change on the watch; no connection between typing and START; logged, deleted and logged again |
| **Old phone** | A phone that is not up to date swaps, removes a set or exercise, or finishes, before and after Save on the watch; the same day finished on both |
| **Exercises** | Each row of the step 3 table; all at once; the shown exercise swapped twice |

### What the judge checks after every run

1. Every set logged and not deleted on the watch is in Liftosaur's history exactly once, unless the phone
   removed or un-ticked it, or the watch named it as missing. A value corrected on the phone is never
   overwritten by the older one.
2. Liftosaur has no set that nobody logged.
3. Watch history and Liftosaur history agree on every set that was sent.
4. The program moved on by exactly one day, and no workout is left open.
5. Each START press made one commit, and no live work ran within 3 s of an alert.
6. No crash, no watchdog stop, memory above the limit.
7. With the setting off, the requests are identical to a recording made with today's version.

**The harness itself is tested too.** For each check there is a deliberately broken build, for example one
that forgets unconfirmed sets. A check that does not catch its broken build does not count.

### What it cannot show

Bluetooth speed, battery, how the firmware parses a large reply, how quickly the real phone app hears about a
change (iOS may delay or skip silent pushes), and whether both devices alert. These stay checks for a real watch
and phone.

## Release gates

The live workout goes into the store with 0.9.0 (decided 2026-12-31). 0.8.0 is finished but not released (decided
2027-01-01): its fixes, among them the upload reminder, the round weight steps, the fix for days with 60 sets and
the check for the same day twice, go out with 0.9.0. Every step gets its own branch and is merged before the next starts; gates 2 to
4 are passed in the simulator. Real workouts come once, in the beta app, when all three steps are built (decided
2027-01-01).

| Gate | Work | Done when |
| --- | --- | --- |
| **0 Facts** | Done in the simulator: reach the local server, DELETE with a body. Open: the same DELETE on the FR965; time, battery and free memory for about 20 replies on the FR965; how long the phone app takes to show a watch set while open, in the background and locked, and whether it alerts | All "to measure" entries have numbers |
| **1 Harness** | Levels 2 to 5 against today's app plus the fixes listed above; recordings for check 7 | Green, or its findings fixed; every broken build is caught |
| **2 Send** | Step 1 | Scenarios and merge checks green |
| **3 Take over** | Step 2 | As gate 2 |
| **4 Exercises** | Step 3 | As gate 2, and once an hour of random runs over all three steps, with the phone's changes in them |
| **5 Real workouts** | All three steps in the beta app on the FR965, with the open points of gate 0 | Five workouts match in Liftosaur and on the watch; "to measure" has numbers |
| **6 Release 0.9.0** | All of it in the store, setting off by default | The usual release checks; with the setting off, check 7 is green on all three test watches |
| **7 Send by default** | A later version | Four weeks without a related report or crash |

Gate 0 holds up no step; its numbers come from Diagnostics at gate 5. Until then it is not known how long a reply
takes on a real watch. If it turns out longer than a short rest, 0.9.0 offers only "Send sets" at first.

If a gate fails or takes too long, 0.9.0 can still go out with the steps that passed. The setting then offers
fewer choices, and nothing has to be taken out.

Going back is always possible: the setting returns the app to today's behaviour, also for users with a
problem. Records written with it on can still be read.

## Decisions for the owner

The design assumes the first answer. All of them can change without a rewrite.

| Question | Assumed | Alternative |
| --- | --- | --- |
| A set logged on the watch is un-ticked on the phone | **Decided 2026-12-31:** it opens again when [the signs fit](#un-ticked-or-lost) (fixing a mistake on the phone is a normal case) | It always stays logged; mistakes can only be undone on the watch |
| Workout finished on the phone while the watch still runs | **Decided 2026-12-31:** the finish screen opens with Save selected | The watch goes on until Save, and so does the Garmin activity |
| A set ticked on the phone | **Decided 2026-12-31:** no rest starts on the watch | Rest starts when the tick arrives |
| Typed on the phone, not changed on the watch, START pressed on the watch | **Decided 2026-12-31:** the typed value counts, even when the watch still showed the plan | The value on the watch counts |
| The setting in 0.9.0 | **Decided 2026-12-30:** off | Send sets |

## Worth asking Liftosaur for

Asked once, after all three steps are built and the real workouts are done (gate 5), with their battery numbers.
Steps 1 to 3 can be built without any of this. The first wish lets the watch show what will be logged, the second
makes step 2 cheap.

1. **Typed values of open sets** in the workout reply. The app stores them as `completedReps` and
   `completedWeight`; the API leaves them out until the set is ticked. This is journey 13. Also a word on
   whether completing a set without values may be relied on.
2. A short reply for writes (only an OK) and a "nothing changed" answer for `GET /workout/current`.
3. Workout writes that check for a phone save in between. Today one of two simultaneous
   writes is lost. The code for the check exists and is used for friends' programs
   (`applyStorageUpdateIfUnchanged`).
4. A finish on a phone that is not up to date should not drop sets the server already has. This happens between
   any two devices, not only with NextSet.
5. Set times in the write ([issue 728](https://github.com/astashov/liftosaur/issues/728)).
