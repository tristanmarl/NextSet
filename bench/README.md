# Bench: NextSet against Liftosaur's real server code

The bench runs the real app in the simulator against Liftosaur's own server code on this Mac. A robot presses
the buttons, Liftosaur's own phone code plays the phone, and a judge compares both sides afterwards. Why it is
built this way, the scenarios and the checks: "Test harness" in [the plan](../docs/LIVE_WORKOUT_PLAN.md).

Nothing here is part of a release, and nothing here talks to liftosaur.com.

```sh
bench/setup.sh                         # once: Liftosaur's code at the pinned commit, outside the repo
bench/contract.sh                      # what Liftosaur does: no simulator, seconds
bench/run.sh [--device fr965] [names]  # scenarios in the simulator; no names: all but the long ones
bench/run.sh --all                     # with the long ones
bench/run.sh --jobs 2                  # on two simulators at once; full@fr255s names a watch for one scenario
bench/run.sh --record [names]          # as above, and store the requests for check 7
bench/run.sh --broken all              # every deliberate bug has to be caught
bench/random.sh --hours 8 --long       # after a major rebuild of saving or upload: long scenarios, then random workouts
bench/run.sh random-17                 # one of them again
```

`bun bench/server/http.ts` starts the server alone, `bun test bench/server` tests the judge, and
`bun bench/server/smoke.ts` plays a perfect watch over HTTP.

## Parts

| Folder | What | Language |
| --- | --- | --- |
| `server/` | Liftosaur's request handler, the phone, faults, the judge, the control interface | TypeScript, run by bun |
| `scenarios/` | One object per scenario | TypeScript |
| `recordings/` | The requests of each scenario, made with the app as it is without the live workout | JSON |
| `contract/` | One case per row of "What Liftosaur does" in the plan | TypeScript |
| `app/` | Builds the bench copy of NextSet and contains the robot | Python, Monkey C |

Liftosaur's code stays outside the repo, in `${NEXTSET_BENCH:-~/.cache/nextset-bench}/liftosaur-<commit>`. The
bench imports it and never copies it. The commit is pinned in `setup.sh` and nowhere else.

## Interface

Server and app know each other only through this section. Change it here first.

### Control requests

The server listens on `127.0.0.1` only, port `BENCH_PORT` (default 8787). Liftosaur's API is under `/api/v1`,
everything below is under `/_bench`. Bodies and replies are JSON unless noted.

| Request | From | Reply |
| --- | --- | --- |
| `GET /_bench/scenarios` | runner | `[{"name": "full", "long": false}, ...]` |
| `POST /_bench/scenario` `{"name": "full"}` | runner | A new, empty world with this scenario: `{"run": "<id>", "device": null or "fr255s"}`. For a random run also `"optional": [3, 4, ...]`, the steps that can be left out, and `"without": [4, 9]` in the request leaves them out |
| `GET /_bench/script` | robot | `{"run": "<id>", "key": "<API key>", "prefs": {...}, "steps": [...]}` |
| `POST /_bench/do` `{"run": "<id>", "step": 7, "do": ["swap", 0, "legPress", "leverageMachine"]}` | robot | `{"ok": true}` once it is done. The same run and step again: the same reply, not done twice |
| `POST /_bench/judge`, body: the app's whole output as text | runner | `{"ok": false, "checks": [{"id": "1", "ok": false, "text": "..."}]}` |
| `POST /_bench/recording`, body as for judge | runner | The requests of this run in the form of [a recording](#recordings) |
| `GET /_bench/log` | anyone | Every API request of this run: time, method, path, body, status, reply size, fault |

`prefs` are phone settings (`saveGarminActivity`, `defaultRestSec`, ...) on top of the bench defaults: Garmin activity
off, vibration on, live workout off. A scenario turns it on with `prefs: { liveSync: 1 }` ("Send sets") or
`{ liveSync: 2 }` ("Send and receive").

### Steps

A script is a list of steps, each a list whose first item is its name.

| Step | Meaning |
| --- | --- |
| `["key", "start"]`, `["key", "down", 3]` | Press start, back, up, down or menu (hold UP), once or n times |
| `["item", "sync"]` | Choose the item with this id in the open system menu |
| `["until", "view", "Home", 20000]` | Wait for something, at most so many ms (default 20000), else the scenario fails. `view`: a name from the list below. `idle`: no request open, nothing staged; it has no value, so the limit comes third: `["until", "idle", 30000]`. `queue`: this many uploads waiting. `note`: the Home notice is this text. `error`: this error code (0 = none). `rest`: true or false |
| `["log", 3]`, `["log", "all"]` | Log sets as the lifter would: open the exercise when the Overview shows, START per set, START on questions, 2 s for a timed set. `all` ends at Resume / Save / Discard |
| `["lifter", "log", 3]`, `["maybe", "log", 3]` | [A thing the lifter wants](#the-lifter), from whatever screen is open. `lifter` fails when it is not possible, `maybe` goes on |
| `["crash", "stored", 3]`, `["crash", "stored", 3, 20]` | [End the app at an exact point](#crashes) from now on, with a fourth value again after every 20 more |
| `["until", "set", 0, 1, {"done": true}]` | The watch shows this set (exercise from 0, slot from 0, warmups from 100) with these values: `done`, `phone` (logged on the phone), `reps`, `weight`, `rpe10`. A done set's values, else the open set's draft. A sixth value is the limit in ms (default 45000) |
| `["until", "exercise", 1, "Leg Press"]`, `["until", "sets", 0, 3]`, `["until", "warmups", 0, 1]` | The watch shows this name, or so many sets |
| `["until", "exercises", 4]`, `["until", "shown", "Bench Press"]`, `["until", "phone", "Phone change not shown"]` | The workout on the watch has this many exercises, the exercise screen shows this exercise, or the workout screen shows this phone notice (default limit 45000 ms) |
| `["until", "reply"]` | A reply arrived after the step began: the next step acts while it is being merged |
| `["do", "agrees"]` | Live workout: wait until the watch and the open workout have the same sets, done and open, with the same values, also what the phone did. When the watch knows Liftosaur's entry ids, exercises are matched by id and their order is compared (an exercise only the watch has with working sets logged on the watch is not a difference; one only Liftosaur has, or an unlogged one only the watch has, is). The robot sends its sets again until then, and opens the Overview now and then so that the app looks. Gives up after 45 s, check 8 reports it. Nothing to do without a workout |
| `["wait", 500]` | Only where nothing can be waited for |
| `["do", "swap", 0, ...]` | Sent to `/_bench/do`: a phone action or a fault |
| `["die"]` | End the app like a crash, without `onStop`; the next launch goes on with the next step |
| `["quit"]` | End it normally, then the same |
| `["do", "shows"]` | Live workout: within 12 s the open workout in Liftosaur has what the watch has logged, values and day included (matched by Liftosaur entry id when known). The robot adds the watch's sets. Sets the phone's user touched are left out. `["do", "shows", "none"]`: no workout is open. `"untouched"`: nothing is done but what the phone did. Never fails the step, check 8 reports it |
| `["dump"]` | Print session, history and queue. Added at the end of every script |

NextSet ignores START on a new screen for 800 ms (finish choice, confirmation, question, set editor). The bench copy
shortens that to 200 ms, and the robot waits 250 ms there.

Views: `Home`, `Starting`, `Overview`, `Exercise`, `SetEdit`, `NumberEdit`, `Question`, `FinishChoice`, `Confirm`, `Finishing`,
`Summary`, `History`, `Feedback`, `Menu` (any system menu), `Other`.

### The lifter

These steps find their own way from any screen, also after the app was started again in the middle of one: the step
then simply runs once more.

| | |
| --- | --- |
| `sync` | Home menu, Sync, until it is through. Not possible during a workout |
| `start`, `start 3` | Open the workout that is running, else start the next day, or day 3, chosen with UP and DOWN on Home |
| `open 1` | Overview, select exercise 1 (from 0), open it |
| `log 3`, `log "all"` | As the step `log` |
| `weight 2` | Hold UP on the set screen, two steps up (negative: down), save |
| `correct 1`, `correct 1 -2` | BACK to the last logged set of this exercise: reps by 1, weight by -2 steps, save |
| `delete` | BACK to the last logged set, Delete |
| `add` | Overview, hold UP: one more set for the selected exercise |
| `upload` | What a lifter does until nothing waits any more: nothing while NextSet sends by itself, the retry in the Home menu when it holds the queue after a crash |
| `save`, `discard` | End the workout. `save` is done when the summary shows, or the workout is over already |

### Crashes

`["crash", "stored", n]`: right after the n-th stored record from now, before the app does anything else. `merged`:
right after the app's step that took over the n-th phone change, before it writes what else belongs to it. `asked`:
after the n-th request to `/api/v1` was sent. `answered`: when its n-th reply arrives, before the app sees it. The
app ends like a watch that runs out of memory: no exception it could catch, no `onStop`. Started again, it repeats
the step it was in. With the fourth value,
dying twice without getting on (same step, same number of logged sets: a sync starts again from the beginning) makes
the wait longer: first + 20, first + 40, ... Another `crash` step replaces one that has not happened yet, `["crash"]` only takes it back.

The simulator keeps the storage an app has written and crashed over: after about 30 crashes of one run every write
fails with "File Not Found Error", although only a few records are stored. So after every 20 crashes the robot exits
normally at the next launch, before NextSet starts, and the runner restarts the simulator.

Counted as stored: every saved or deleted record, the clock checkpoint, the due webhook, the time of the last sync and
the record `live` and the breadcrumb when it is written. Not counted, because nothing depends on them: `diag.*`, the reminder, hints, and
the breadcrumb when it is removed.

### Phone actions and faults

Exercises and sets are counted from 0, in the order of the phone's workout; warmups are left out. The phone syncs
before and after every action, unless it is offline.

| | |
| --- | --- |
| Phone | `start`, `sync`, `offline`, `online`, `tick e s`, `untick e s`, `correct e s reps weight`, `type e s reps weight` (null = not typed), `rpe e s value`, `target e s reps weight` ("Edit Target"), `swap e exercise equipment`, `addset e`, `addwarmup e`, `delset e s`, `delopen e s` (only a set nobody has done), `addexercise exercise equipment`, `addopenexercise exercise equipment` (only below 12 exercises), `delexercise e`, `delopenexercise e` (only an exercise nobody has done a set of, never the last one), `move e to`, `note text` (the workout's notes), `finish`, `discard` |
| Both at once | `collide action args...`: the phone does it, and its sync, which has read the server's copy already, stores only after the watch's next set write. That write is answered 200 and is gone |
| For the judge | `overruled action args...`: the watch's version is to stay, so the judge does not take note of the action. `maybe action args...`: never fails (random runs) |
| Program | `program name` (another text from `server/programs.ts`) |
| Faults | `fault match what n`: for the next n API requests (default 1) whose "METHOD /path" contains `match`, for example `["do", "fault", "POST /workout/sets", "slow 20000"]`. `gone n` / `gone "all"`: no connection (-104) for n requests or until `back` |

`what` is one of:

| | The server | The app sees |
| --- | --- | --- |
| `lost` | never gets the request | -300 |
| `noreply` | does it | -300 |
| `nophone` | never gets it | -104 |
| `toobig` | does it | -402 |
| `nomemory` | does it | -403 |
| `cut` | does it | half of the JSON |
| `401`, `429`, `500` | never gets it | this status with an error body |
| `slow 3000` | does it | the reply after that many ms |

In `tick`, `untick`, `correct`, `type`, `rpe`, `target`, `delset` a set from 100 is a warmup. Every action runs
through Liftosaur's own phone code. A set removed by a phone that is offline does not count as the user's wish.

A Connect IQ code cannot come from a server. The reply is then status 200 with `{"_benchCode": -300}`, and the
bench build hands that code to the app instead of the reply.

### Output of the app

One line per event, `@name {json}`. `t` is `System.getTimer()`. Everything else in the output is ignored, except an
`Error:` with its stack. What the app prints during a press that logs a set comes after its `@logged`, so there
the order of the lines is not the order in time; `t` is.

`run.sh` cleans the output before the judge sees it: monkeydo puts a backslash before every `"`, and the error of a
`die` is expected.

| Line | Fields |
| --- | --- |
| `@launch` | `run`, `step` (index it goes on with), `freeKb` |
| `@step` | `i`, `step`, `t` |
| `@press` | `key`, `view`, `t` |
| `@logged` | What a START logged, read from the screen's draft before the press: `session`, `entry`, `slot`, `warmup`, `reps`, `repsLeft`, `weight` ("60kg" or null), `sec`, `secLeft`, `t` |
| `@corrected` | The same fields as `@logged`, with the new values |
| `@deleted` | `session`, `entry`, `slot`, `warmup`, `t` |
| `@discarded` | `session`, `t`: this workout was thrown away, none of its sets may be in Liftosaur |
| `@trying` | The fields of `@logged`, `@corrected` or `@deleted` and `what`. Printed only when the app ends inside this press: the set may be in either state, but watch and Liftosaur have to agree on it |
| `@crash` | `what`, `n`: the crash happens now |
| `@unreached` | `what`, `n`, `seen` (how many there were): a crash that did not happen before the next `crash` step or the end |
| `@skip` | `step`, `why`: a `maybe` that was not possible. `maybe sync` gives up after 15 s |
| `@commit` | `domain`, `t`: every stored record |
| `@buzz` | `t` |
| `@request` | `t`, `active` (a workout is on the watch): a request to `/api/v1` was sent |
| `@timers` | `n`: more than three timers running at once; the scenario fails |
| `@sid` | `session`, `entry`, `slot`, `warmup`, `sid`: a merge gave this set Liftosaur's id (setting 2). `@logged`, `@corrected`, `@deleted`, `@trying` and `@set` have `sid` too when the set has one, and all six carry optional `lift` (Liftosaur's entry id of the exercise) once the live record knew it |
| `@phonechange` | `session`, `view`, `sinceKey` (ms since the last key), `timed` (a timed set runs), `t`: the workout changed without a key, so by a merge (setting 2), including added, removed and moved exercises |
| `@session` | `where` ("active" or "history"), `id`, `programId`, `week`, `day`, `startTime`, `endTime` (seconds), `outcome`. A history record does not know its week and day, so the robot notes them at the first logged set |
| `@set` | A set of the `@session` with this id: `session`, `entry`, `name`, `slot`, `warmup`, `done`, `reps`, `repsLeft`, `weight`, `rpe`, `sec`, `secLeft` |
| `@queue` | `id`, `state`, `error` (one line per waiting upload) |
| `@state` | `view`, `error`, `notice`, `sync` (the last sync problem), `freeKb` |
| `@low` | `kb`, `at`: the least free memory so far, and where. It says something on the 512 KB watches only (fr255s) |
| `@fail` | `step`, `why`, `view` |
| `@again` | The app ended on purpose: start it again |
| `@done` | |

The runner starts the app again after `@again`, and stops at `@done`, `@fail` or a crash that was not asked for. After
`System.exit()` Garmin's simulator runs no further program until it is restarted, so the runner does that after
`quit`, and the robot does not exit after `@done`.

### Scenario

```ts
export const full: Scenario = {
  name: "full",
  about: "One workout, everything as planned",
  world: { program: "small", unit: "kg" },
  steps: [["until", "view", "Home"], ["log", "all"], ...],
  expect: { records: 1, advanced: 1, weights: ["62.5kg", "42.5kg", "0kg"] },
};
```

`expect` holds what the judge cannot know by itself:

| | |
| --- | --- |
| `records` | How many workouts Liftosaur has afterwards |
| `advanced` | By how many days the program moved on |
| `weights` | What the program says for the first working set of each exercise of the day that was done. Shows a progression that ran twice or not at all |
| `open` | true: a workout may stay open |
| `waiting` | Uploads still waiting on the watch at the end, 0 unless given |
| `sweep` | true: this is a sweep, see below |
| `replay` | true, instead of `records`, `advanced` and `weights`: the judge sends the watch's saved workouts into a second, fresh world over a perfect connection. Program text, next day and records have to be the same in both |
| `missing` | Sets that are not in Liftosaur on purpose: `"all"` or `[{"exercise": 0, "set": 0, "warmup": true}]`, by position in the day's plan |
| `requests` | At least so many requests, `{"POST /workout/sets": 2}`. Shows that a retry or a second launch really happened |

A fault that was never used, or a crash that was not reached, fails the run: the scenario did not test what it says.
Only a sweep may have crashes that were not reached, and it has to have one: that proves it went through all points.

`receive: true` (setting 2, with `live`): every set has one last word, the watch's or the phone's, in the order of
the steps; a typed value counts for a set the watch logs afterwards. Added exercises' sets count like any others in
checks 1 to 3 (matched by `lift` when present). Check 1 holds Liftosaur to it, check 2 and check 3 also say an exercise
removed on the phone with no working sets logged on the watch must not be in Liftosaur or in the watch's history (and
one with watch-logged sets must keep them in the watch's history), check 3 says watch history and Liftosaur agree on
every set (by Liftosaur's set id, whatever the phone did), check 5 also says no phone change was taken over within 3 s
of a vibration, and check 9 that none (list changes included) was taken over over another screen than Overview or
Exercise, during a timed set or within 2 s of a key (a scenario without any taken over fails).
`saved: true` (random runs with a phone) expects one workout per workout the watch saved, instead of `records`,
`advanced` and `weights`.

`live: true` (a live workout, with `recording: false`) adds check 8: every `shows` step was right, the notes typed on
the phone are still there, and something was sent during a workout. Check 5 then also says that no request during a
workout went out within 3 s of a vibration (before it only for those nobody pressed a key for).
`uploadsMeanwhile: true` drops that part where an older upload may still be going.

`long: true` leaves a scenario out of the normal run, `--all` adds these.

`known: "text"` marks a scenario that fails for a reason that is understood but not fixed: a problem in NextSet, or a limit
of the simulator (no reply over 16 KB, so no day with more than about 35 sets). It does not count
as failed, but when it passes it does: then the mark has to go.

### Random runs

The seed in the name makes the program, the steps and the faults, so `random-17` is always the same run.
`random-17-live` is that run with the live workout on, and `random-17-sync` one with the watch taking over what the
phone changes: the same program and lifter, phone changes (including adding below 12 exercises, removing an unlogged
non-last exercise and moving exercises) between two `agrees`, and no crashes, restarts or added
sets (a crash in a live step ends the link; a set added but not logged is never sent). `random.sh` runs every fourth
seed live, every second of those as `-sync`. It has a
fixed start (sync) and end (connection back, no more crashes, save if a workout is open, upload, dump). Between them are only `maybe`
steps, faults NextSet retries by itself, crashes, restarts and syncs of the phone, so any of them can be left out.

`random.sh` runs seed after seed, changes the watch each time and gives the simulator free now and then. When a run
fails, it leaves out steps as long as the same check still fails. Everything goes to
`~/.cache/nextset-bench/random/<date>/`: a line per seed in `summary.txt`, and for each failure the output and the
shortest steps. A failure that is understood becomes a scenario with a name.

### Recordings

Check 7 compares the requests of a run with `recordings/<scenario>.json`. With the live workout off, NextSet has to
send exactly what it sent before there was one. A missing recording fails, unless the scenario says
`recording: false`.

A recording is a list of `{"method", "path", "headers", "body", "fault"}` without anything that differs from run to
run: ids become `program`, `set 1`, `set 2` in the order they appear, times become `start`, `end`, `end+1` of
their workout (`start 2` for the second one), the version in `X-Liftosaur-Client` becomes `*`. The key is never
in it. Equal requests in a row without a connection count once, their number depends on timing.

`--record` writes only when all other checks pass. A recording is changed on purpose or not at all: a difference is a
finding first.

## Rules

- The build stops when `liftosaur.com` is left anywhere in the copied source.
- Key and account are made up by the server for every run.
- The simulator is only used inside its queue (`scripts/sim.sh`).
- A check that does not catch its broken build does not count. `app/broken/<name>.json` holds one bug, the scenario
  that shows it and the check that has to fail (`"scenario"`, `"check"`). One with no patches yet says in `"open"` what
  has to be patched, and its build stops. `bench/run.sh --broken <name>` succeeds when
  that check fails, and `all` has to cover every check of the judge.
- Where the bench copy differs from the store app is listed in `app/build.py`, each with its reason.
