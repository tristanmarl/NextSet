# CLAUDE.md

NextSet is a Monkey C Connect IQ strength-training app for five-button Garmin watches on Connect IQ 3.4+ (67 products in `manifest.xml`), developed and device-tested on the Forerunner 965 (`fr965`). Liftosaur is the source of routines and progression; the watch talks to its REST API directly.

Platform limits:

- Minimum API is 3.4.0 (fenix 6 Pro / 6S Pro / 6X Pro, FR945 LTE, Descent Mk2 / Mk2S, MARQ Gen 1, all 1.28 MB app memory). Guard any API above 3.4 with `has`: MIP watches such as the fr255 family and the fenix 6 have no `Graphics.getVectorFont`.
- The 128 KB CIQ 3.4 watches (fenix 6 / 6S, Enduro, FR55, Instinct 2) are too small (NextSet uses about 254 KB). `scripts/pack-devices.sh` packs the device files CI needs.
- The watchdog allows 120000 bytecodes per callback on fr255 and fr255s, 240000 on the other 65 watches.

More: `docs/ARCHITECTURE.md` (how it works and why; see the table at the end), `docs/LIFTOSAUR_API.md` (API), `CONTRIBUTING.md` (contributing and releases), `AGENTS.md` (repository rules).

## Commands

Connect IQ SDK 9.2.0 with its `bin` on `PATH`. It needs `-y` even for simulator and test builds.

```sh
KEY="$HOME/.garmin-keys/NextSetDeveloperKey.der"
mkdir -p bin
monkeyc -f monkey.jungle -d fr965 -o bin/NextSet.prg -y "$KEY"    # app; run: monkeydo bin/NextSet.prg fr965
monkeyc --unit-test -f tests.jungle -d fr965 -o bin/NextSet-tests.prg -y "$KEY"
monkeydo bin/NextSet-tests.prg fr965 -t    # -t required; -t testName runs one test
scripts/test.sh                            # build, run, check the summary; arguments = only these modules, e.g. SyncTests
scripts/check.sh [--merge|--all]           # what Development speed asks for; a passed check is not repeated
bench/run.sh [--device fr965] [scenario…]  # real app against Liftosaur's server code (bench/README.md; bench/setup.sh once; about 25 s per scenario)
bench/contract.sh                          # 10 s, no simulator: what NextSet relies on in Liftosaur
scripts/watchdog.sh [--exact] [device] [steps]  # heavy steps below 75 % of the budget; fr255s, about 40 s
```

- `TEST_DEVICE=fenix6xpro scripts/test.sh` runs the unit tests on a CIQ 3.4 watch.
- While iterating build only `fr965` (454 px) and `fenix7s` (240 px); build `fr255s` (MIP, no vector fonts) and `fenix6xpro` (CIQ 3.4) once before a merge.
- The test runner may exit 1 after reporting all tests passed: read the PASS/FAIL summary.
- Simulator or build results are not watch results: never log them in `docs/DEVICE_TESTS.md`.
- GitHub lints every push with rafiki (`.github/workflows/lint.yml`, rules in `rafiki.toml`, pinned version, no secrets). An exception is a comment in the code with its reason: `// rafiki: ignore[rule] reason`.
- `monkeyc -l 3` (strict typecheck) does not build clean yet; the normal build is clean.
- The simulator is shared by all sessions and projects on this Mac (`scripts/sim.sh`, a queue with two places). Never start, close or `pkill` a simulator outside of it. Scripts source it (`sim_acquire`, `sim_start`, `sim_run`, `sim_stop`, `sim_release`); `scripts/sim.sh <command>` takes both places. ColdStart, TimeFirst and TimeFirst Pilot use the same file: change it in all four at once. At most two `monkeyc` at once, each with its own output folder.
- Release: build the store `.iq` (`monkeyc -e -r -f monkey.jungle -o bin/release-X.Y.Z/NextSet-X.Y.Z.iq -y "$KEY"`), afterwards `scripts/clean-bin.sh`. `monkey.demo.jungle` switches screens every 3 s for screenshots.

## Development speed

Short waits are a goal of their own, next to correctness. The checks fit the size of the app: a rare bug that gets through is fixed in an update.

| When | What runs |
| --- | --- |
| While working | a build for fr965 and the unit tests of the changed code; nothing for docs, texts and store files |
| Before a commit | the unit tests on fr965 (`scripts/check.sh`) |
| Before a merge to `main` | `scripts/check.sh --merge`: unit tests on fr965 and fenix6xpro, builds for fenix7s and fr255s, `scripts/watchdog.sh`, and the bench scenarios it names when sync, START, saving, upload or storage changed |
| Before a release | `scripts/check.sh --all`: the same, plus unit tests on fr255s and `bench/run.sh` once on fr965 |
| Only after a major rebuild of saving or upload | `bench/random.sh` for an hour, `bench/run.sh --all` (crash sweeps) |
| Only when the bench's own checks change | `bench/run.sh --broken all` |

Simulator runs belong at the end of a piece of work, not after every step. A bug found there costs one more round; running everything each time costs that round always. After a fix, rerun two or three of the cases that failed, not all of them.

- **Smallest check first.** Run the check that is most likely to fail and quickest to answer. A check that passed is not repeated on unchanged code.
- **In parallel.** The simulator is the bottleneck: next to it run what does not need one (builds, `bun test`, `bench/contract.sh`, reading, writing). Compile before queueing for it, and never hold it while thinking.
- **In the background.** Anything over a minute runs in the background while the work goes on.
- **Split work by interface.** Two pieces that touch different files are done at the same time, after the interface between them is written down (as in `bench/README.md`).
- **Slow checks are bugs.** When a check takes over a minute, or the same wait comes up a third time, find out where the time goes and fix that. Never by leaving out what the check proves.

## UI rules

Every screen change follows these rules; check fr965 (454 px) and fenix7s (240 px) in the simulator.

**Everything earns its place.** Screen space on a watch is tiny: an element stays only if the lifter needs it at that moment to decide what to do. When in doubt, leave it out or move it to a menu. Never shrink or cut text to make room: remove something instead.

1. **One glance, one question.** Each screen answers one question: the set screen "what do I lift", the rest screen "when do I go and with what", the summary "how did it go". Everything else lives in a menu.
2. **One meaning per colour.** Yellow = you are changing something (edit field, UP/DOWN arrows). Blue = resting (ring, rest time). Green = done or go (logged, rest over, uploaded). Red = something is wrong, and the heart. White = information. Gray = secondary text.
3. **Fixed positions.** Weight and reps, HR, and the set position sit in the same place on every workout screen.
4. **Fixed buttons.** START = the obvious next step, BACK = back and never destructive, UP/DOWN = change what is highlighted, hold UP = one shortcut (set screen: Change weight, Overview: Add set; there is no menu). No other holds.
5. **Undo over confirm.** Confirm only what cannot be undone (discard a workout, clear the upload queue, clear the key). Everything else is fixable afterwards (BACK to the last set: edit or Delete).
6. **Feel it without looking.** One single-profile vibration per event, told apart by length: set logged short, 10 s before rest end medium, rest over long.
7. **Show progress, don't describe it.** Dots for sets instead of "2/14 SETS"; icons (check, clock, cross) for status.
8. **Teach once.** No permanent button help in text: the edge icons show what each button does. A hint may show the first time a screen is used, then never again.
9. **Readable in the worst case.** Sweat, motion, sunlight, 240 px MIP: high contrast, big numbers for weight, reps and time, at most one small line per screen, no dark blue on black.
10. **One press per set.** Following the plan must stay one START per set; never add a step to that path.

Words appear only when something is wrong; success is an icon. One clock per screen: rest countdown during rest, total time only on the summary.

## Liftosaur key and live writes

- The key is the app setting `liftosaurKey`; `Store.loadApiKey` / `saveApiKey` / `deleteApiKey` are the only access. It grants full account access.
- Never hard-code, print, log or commit it, or put it in fixtures. Show it only masked.
- Tests use sanitized fixtures and fakes. No live POST to Liftosaur unless the user explicitly approves the first real workout write.
- RPE, prompted variables, one-sided timed sets, pounds, timed-set progression and EMOM sets are not yet verified by a real workout write. Keep these limitations visible until an approved device check confirms them.

## Never

- Never restore or regenerate the old Garmin exercise catalog, seed routines, manual Upper/Lower routine editor or NAS transport (superseded plans are only in git history).
- Never reuse Liftosaur's logo, mascot or colours; NextSet is unofficial.
- Never add routine notes to the finish request: they become a `//` line in Liftosaur history that breaks liftosaur2garmin (`source/UploadLogic.mc`).
- Never use a button hold other than UP (`source/ui/`): the others are firmware shortcuts.
- Never use multi-profile `Attention.vibrate` patterns: they did not vibrate on a real FR965 (`source/NextSetApp.mc`).

## Traps

Breaking one of these crashes the app, loses or doubles a workout, or corrupts stored data.

**Runtime**

- At most three timers can run; a fourth is an uncatchable crash. Never add a `Timer.Timer` (`source/LiftosaurSync.mc`, `source/NextSetApp.mc`).
- Functions passed to `method(:callback)` (timer, web) must be public; private ones compile and crash on the watch (all of `source/`).
- Never use `:context` on a request: `cancelAllRequests()` calls the callback with two arguments (`source/LiftosaurSync.mc`).
- Every request goes through `openRequest` and a `RequestTicket`; `closeRequest` raises the number before it cancels (`source/LiftosaurSync.mc`).
- No `Long.compareTo` and no `String.compareTo` (both missing on CIQ 3.4); for numbers use `<`, `>`, `==`, `!=`.
- POST `Content-Type` only as `Communications.REQUEST_CONTENT_TYPE_JSON`, never a string; none on GET (`source/LiftosaurLogic.mc`).
- Keep heavy work staged, one step per callback, or the watchdog kills the app; run `scripts/watchdog.sh` (`source/LiftosaurSync.mc`, `source/SessionController.mc`).
- No storage write, commit, FIT lap or request in the rest/timed-set alert tick (`source/NextSetApp.mc`, `source/SessionController.mc`).
- No routines in memory: config holds only `routineIds`; load one with `SessionController.routine(id)`. Convert large replies at once, keep no raw reply (`source/SessionController.mc`, `source/Catalog.mc`).
- Background process: `NextSetApp.initialize`, `onStart`, `onStop` must not touch controller, storage, resources, timers or breadcrumb (`source/NextSetApp.mc`, `source/Reminder.mc`).
- `tests/`: no top-level functions (CIQ 3.4 allows 253 globals), and no long `&&` chains: split them into named variables, or the compiler runs out of memory.

**Stored data**

- Persisted strings in `module Liftosaur` (job states, journal phases, request purposes, error codes) never change (`source/Liftosaur.mc`).
- Breadcrumb step codes 1-12 are never renumbered; no breadcrumb in onTick, alert code, the set press or `updateDraft` (`source/Breadcrumb.mc`).
- `peekRoutine` / `peekUpload` / `peekHistory` results are partial: never use or save one as the record (`source/Store.mc`).
- Keep the commit order: routine before the journal points past it; preserve staged commits and two generations (`source/Store.mc`, `source/LiftosaurSync.mc`).
- Validators never throw on any input; consumers get only validated data (`source/Model.mc`, `source/Store.mc`).
- Weights keep the account's unit (`load100` is hundredths of kg or lb); convert only for FIT (`source/Model.mc`).

**Upload**

- All writes must stay idempotent: they are retried after timeouts and relaunches (`source/LiftosaurSync.mc`, `source/UploadLogic.mc`).
- `/workout/start` only after the preview maps and the same-day check: otherwise a day can be recorded, and progressed, twice (`source/LiftosaurSync.mc`).
- The queue passes a failed job only if it cannot have a workout open in Liftosaur; a refused `/workout/sets` or `/finish` stops it (`source/LiftosaurSync.mc`).
- `/workout/finish` needs `intervals`, or the duration is lost (`source/UploadLogic.mc`).
- A sync never runs or pivots during a workout (`source/LiftosaurSync.mc`).

**Secrets**

- The webhook URL is a secret: show only `WebhookLogic.host`, never log or copy it; never send it the Liftosaur key or `apiHeaders` (`source/WebhookLogic.mc`).

## Where to read more

| Topic | Section in `docs/ARCHITECTURE.md` | Read it before you change |
| --- | --- | --- |
| Overall structure | Overview | `source/SessionController.mc` |
| Routine sync, refresh, projection | Sync | `source/LiftosaurSync.mc`, `source/Catalog.mc` |
| Timers, deadlines, retries, errors | Requests and timers | `source/LiftosaurSync.mc`, `source/LiftosaurLogic.mc`, `source/ErrorCodes.mc` |
| Upload queue, same-day check | Upload | `source/UploadLogic.mc`, `source/LiftosaurSync.mc` |
| Records, generations, peeks | Storage | `source/Store.mc`, `source/Model.mc` |
| Workout start, finish flow, summary | START and finishing | `source/SessionController.mc`, `source/ui/FinishViews.mc`, `source/ui/WorkoutNavigator.mc`, `source/ui/SummaryView.mc` |
| Warmups, rest, supersets, weight steps | Sessions and sets | `source/SessionLogic.mc`, `source/EditorLogic.mc`, `source/RestClock.mc` |
| Layout, keys, set editor, vibration | Screens and input | `source/ui/` |
| FIT activity | FIT recording | `source/StrengthRecorder.mc` |
| Settings and the key | Phone settings | `source/Prefs.mc`, `resources/settings/` |
| Webhook | Webhook | `source/WebhookLogic.mc` (also `docs/WEBHOOK.md`) |
| Upload reminder | Background | `source/Reminder.mc`, `source/NextSetApp.mc` |
| Crash hold, breadcrumb, Diagnostics | Crash guard and breadcrumb | `source/Breadcrumb.mc` |
| Units, RPE, prompted values | Units and values | `source/Model.mc`, `source/QuestionLogic.mc` |
| Tests, fuzz tests, device log | Testing details | `tests/`, `docs/DEVICE_TESTS.md` |
| Launcher and store icon | Icon | `resources/icon/` |
