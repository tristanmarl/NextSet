<p align="center"><img src="docs/store/icon-500.png" width="120" alt="NextSet icon: a T-rex holding a barbell"></p>

# NextSet: Unofficial Liftosaur Companion

[![Lint](https://github.com/tristanmarl/NextSet/actions/workflows/lint.yml/badge.svg?branch=main)](https://github.com/tristanmarl/NextSet/actions/workflows/lint.yml)

**Log your [Liftosaur](https://www.liftosaur.com) workouts on your Garmin watch.**

NextSet is a Connect IQ watch app for strength training. It downloads the current week of your Liftosaur program to the watch. You log every set with the buttons, and the finished workout goes straight back to Liftosaur, so progression, 1RMs and your next day update as if you had used the Liftosaur app. Garmin Connect still gets an activity with heart rate and duration.

No phone in your hand at the gym, no second app, no server in between.

> NextSet is an independent hobby project. It is not affiliated with or endorsed by Liftosaur or Garmin.

<p align="center">
  <img src="docs/screenshots/set.png" width="200" alt="Set screen: Seated Row, set dots, 55 kg × 9 with the reps underlined, heart rate">
  <img src="docs/screenshots/rest.png" width="200" alt="Rest: blue ring and 1:57 countdown, the next set 55 kg × 9">
  <img src="docs/screenshots/edit-set.png" width="200" alt="Change weight: the weight yellow and underlined">
  <img src="docs/screenshots/last-set.png" width="200" alt="BACK on the set screen: the last set with weight, reps and Delete">
  <img src="docs/screenshots/finish.png" width="200" alt="Finish? 2 sets, 1 exercise, 0:40">
</p>
<p align="center"><sub>Forerunner 965 simulator with a made-up program (<code>monkey.demo.jungle</code>).</sub></p>

## Features

- **Your Liftosaur program on the watch.** Sync downloads the days of the current week (up to eight) with per-set targets, warmups, rep ranges, rest timers, supersets and timed sets. After a sync you can train without the phone.
- **One press per set.** UP/DOWN adjust the reps (the weight is in **Change weight**), START logs the set and starts the rest. The rest is a blue ring around the screen with the time left, and the centre already shows the next set's weight, so you can load the bar or move the pin. A medium vibration comes 10 s before the rest ends, a long one when it is over, and the ring turns green while the overtime counts up.
- **Heart rate.** The live heart rate sits at the bottom of the set and rest screens; the summary shows the workout's average and maximum.
- **Kilograms or pounds.** Weights stay in the unit your Liftosaur account uses (`kg` or `lb`), on the watch and in the upload.
- **Programs that ask for values.** Sets that log an RPE ask for it right after the set, and exercises with prompted variables (Liftoscript `state.name+`) ask for each value after the last set. Both start at the program's suggestion: START saves, BACK keeps the suggestion.
- **Warmups, supersets, timed sets.** Warmups come from the program and upload as Liftosaur warmup sets. Supersets alternate automatically. Timed sets (planks, dead bugs) count down and log the held time; one-sided timed sets record the left and then the right side.
- **Change things on the fly.** Change the weight of the next set, edit or delete the last set, add a set or skip warmups. The weight step is 2.5 kg or 5 lb and can be changed in the phone settings.
- **Direct upload to Liftosaur.** Up to four finished workouts are queued and uploaded over the phone connection. An interrupted upload retries safely, and nothing is sent twice. If the program changed since you trained, the upload stops and tells you, instead of writing to the wrong day.
- **Garmin activity.** Each workout is also a Training activity in Garmin Connect, with heart rate, duration and one lap per set.
- **Crash safe.** The workout is saved after every set. If the watch or app restarts, you continue where you were.

## Supported watches

Garmin watches with five buttons and Connect IQ 3.4 or newer:

| Family | Models |
| --- | --- |
| Forerunner | 165, 170, 255 (all variants), 265 / 265S, 570, 70, 955, 965, 970 |
| Forerunner (CIQ 3.4) | 945 LTE |
| fēnix | 6 Pro / 6S Pro / 6X Pro (Sapphire, Solar), 7 / 7 Pro (S, X, Solar), 8 (43 / 47 / 51 mm, Pro, Solar), 9 (all), E |
| Other | epix (Gen 2) and epix Pro, Enduro 3, MARQ (Gen 1 and Gen 2), Instinct 3 AMOLED, Instinct Crossover AMOLED, D2 Mach 1 / 2 / 2 Pro, Descent Mk2 / Mk2S, Mk3 and G2 |

NextSet is developed and used daily on a **Forerunner 965**. All other models build and have the same button layout, and the Home screen has been started in the simulator on a sample of them (including Forerunner 255S, fēnix 7S and Instinct 3 AMOLED); on the fēnix 6X Pro and 6S Pro the unit tests pass and the workout screens were checked in the simulator. None has been tested on a real watch yet. Reports are welcome (see [Contributing](#contributing)).

Not supported: two-button touch watches (Venu, vívoactive) and small-memory watches such as fēnix 6 / 6S (non-Pro), Enduro (Gen 1), Forerunner 55, Instinct 2 / 3 Solar and Instinct E. Forerunner 745 and 945 (non-LTE) are not in the build yet.

## What you need

- A supported Garmin watch, paired with Garmin Connect on your phone (sync and upload use the phone's connection).
- A Liftosaur account with **Liftosaur Premium** (needed for API access) and an API key (`lftsk_…`). See the [Liftosaur API docs](https://www.liftosaur.com/doc/api).
- A Liftosaur program whose days do not depend on prompted values (see [Limitations](#limitations)).

## Install

Install NextSet from the **Connect IQ Store**: open the Connect IQ app on your phone, search for "NextSet" and install it on your watch. Store installs update automatically, and your workouts and settings are kept.

The Connect IQ Store is the only way to install NextSet; GitHub releases carry the release notes, not build files. Developers can build and run it from source (see [CONTRIBUTING.md](CONTRIBUTING.md)).

## Set up

1. **Enter your key.** On your phone, open NextSet's settings in the Garmin Connect or Connect IQ app and paste your API key into **Liftosaur key**. The first sync starts by itself while NextSet is open. You can also type the key on the watch: **Menu → Settings → Liftosaur key**. The watch shows it masked (`lftsk_…ab12`). **Test key** checks it, **Clear key** removes it.
2. **Sync.** NextSet refreshes your routines when you open it and the last sync is more than six hours old. To sync by hand, with the phone nearby, choose **Menu → Settings → Sync routines**, or press START on Home when nothing is synced yet. Home shows "Synced N days" when done.
3. **Train.** Choose the day with UP/DOWN on Home and press START.

The small icons at the screen edge show what each button does. Every workout screen keeps the same places: the exercise at the top, set dots (warmups first as small gray dots, then the working sets; the rest time sits below them during a rest), weight and reps in the middle, heart rate at the bottom. Yellow and underlined is what UP/DOWN change. **BACK steps back in time:** set screen, then the last set you logged (START there continues), then the Overview, then Resume / Save / Discard (see below). There is no menu during a workout; hold UP is a single shortcut on the set screen and on the Overview.

## Using NextSet

- **Log a set:** UP/DOWN change the reps, START logs the set and starts the rest. A second press within 800 ms is ignored. If the program asks for an RPE or prompted values, a question screen follows (UP/DOWN change, START saves, BACK keeps the suggestion).
- **Change the weight (buttons only):** hold UP on the set screen (**Change weight**, shown by a dumbbell icon; **Change time** for a timed set, shown by a clock; bodyweight sets have no hold action and no icon, their reps change with UP/DOWN). The weight opens big, yellow and underlined: UP/DOWN change it by 2.5 kg or 5 lb, or the step you chose in the phone settings (fast presses speed up, two then four steps per press). From an uneven weight the first press goes to the next round one: 102.5 lb becomes 105, then 110, and on the way back 102.5 comes up again. START saves and closes, BACK closes without saving. A changed weight carries over to the following sets unless the program gives them a different weight. Reps can be changed straight on the set screen with UP/DOWN.
- **Continue, fix or delete the last set:** press BACK on the set screen. The last set you logged for this exercise opens (**Set N**, or **Warmup N** while only warmups are logged) with **Continue** selected first, then the weight and reps big and **Delete**. START on **Continue** goes straight back to the set screen (so an accidental BACK costs one more press: BACK, START), saving anything you changed. UP/DOWN pick a row, START enters a field (yellow and underlined; UP/DOWN change it, START keeps it, BACK restores the old value). START on **Delete** asks **Delete set N?** (**Keep** is selected first, **Delete** removes the set and you are back on the set screen with that set open again). BACK from the rows saves what you changed (nothing when you changed nothing) and goes on to the Overview. An exercise with nothing logged yet goes straight to the Overview.
- **Weight not in your program:** if the program names equipment but no weight (`Triceps Dip, Leverage Machine / 2x12`), NextSet starts with the weight you logged last. The first time it shows "–"; START then opens **Change weight** before the first set.
- **Timed sets:** START starts the countdown, START again logs the held time, BACK pauses. A one-sided set shows "Left side", then "Right side": hold each side and press START after each.
- **Overview:** BACK from the last-set editor (or from a set screen with nothing logged) shows the exercises one at a time: the name, the same set dots as the set screen (warmups small and gray, then the sets), "Exercise 2/8" and the next set ("55 kg × 9"). UP/DOWN browse, START trains the shown exercise, so you can go out of order (START on a finished exercise opens its set screen, where BACK reaches its last set). **Hold UP adds a set** to the shown exercise (a short buzz, the count updates; "Max sets reached" when no more fit). BACK opens the finish screen.
- **Finish:** BACK on the Overview, BACK on Home during a workout and the prompt after the last set open one screen like a Garmin activity: **Resume** (selected first), **Save** and **Discard** (UP/DOWN move, START confirms, BACK resumes). A small line shows the workout time and sets. **Save** finishes the workout (with no set logged it only says "Log a set before saving"). **Discard** asks "Discard workout?" (**Keep** selected first, **Discard** throws the workout away: no history, no upload, the Garmin activity is discarded). These screens, and the confirmations for deleting a set or clearing the upload queue, answer only to the buttons.
- **Summary and sync:** after saving, the summary shows the workout time and a status row (Garmin, Liftosaur: arrow while uploading, check when done, a short red error on failure). While the upload is waiting or failed it also shows **START: Sync to Liftosaur**; START uploads now. Once uploaded START exits; BACK always exits (a waiting upload retries at the next launch). If the Garmin activity needs a retry, START opens that choice first (it has a **Sync to Liftosaur** item too). Without a Liftosaur key nothing about syncing is shown.
- **History:** the last four workouts, one per page, with a check for the Garmin activity and the Liftosaur upload. START shows the sets.
- **Touch is ignored.** NextSet is operated with the five buttons only, so a wet or sweaty screen cannot change a weight or log a set. (Settings uses Garmin's own menus.)
- **Phone settings:** NextSet's settings in the Garmin Connect or Connect IQ app hold the Liftosaur key, default rest, weight step (kg and lb), vibration, webhook address and **Save Garmin activity**. Changes to rest, weight step and activity apply from the next workout on.
- **Webhook (optional):** NextSet can call a web address after an upload, for example to start liftosaur2garmin, which then creates the Garmin activity. Turn **Save Garmin activity** off in that case. See [docs/WEBHOOK.md](docs/WEBHOOK.md).
- **When something goes wrong:** pending uploads retry after 2, 5 and 10 minutes while the app is open and at every launch. If you close NextSet while an upload is waiting, the watch asks once "Workout not uploaded. Open NextSet?" as soon as the phone is connected again (checked after about 5 minutes, then every 15 minutes for 12 hours; not with Do Not Disturb on). It cannot upload in the background. **Settings → Retry workout upload** retries now. **Skip this upload** and **Clear upload queue** remove stuck jobs; local history is kept. A workout that no longer fits your program stays in the queue while the others upload. "Uploaded · 1 exercise missing" means Liftosaur's workout no longer has an exercise you logged; **Settings → Diagnostics** names it.

## Limitations

- RPE, prompted variables, one-sided timed sets, pounds and timed-set progression follow Liftosaur's API documentation but have not been confirmed with a real workout upload yet.
- Heart rate on screen comes from the running Garmin activity; the summary's average and maximum are lost if the app restarts during the workout (the Garmin activity keeps them).
- The Garmin activity is a Training activity with NextSet's own lap fields. It does not create Garmin's native strength sets: a Connect IQ app cannot write those. Garmin Connect can show the lap fields (exercise, set, reps, weight) only when NextSet was installed from the Connect IQ Store, not from a sideloaded build; this has not been checked with a store install yet.
- Only the Forerunner 965 has been tested on real hardware. Details are in [docs/DEVICE_TESTS.md](docs/DEVICE_TESTS.md).

## Privacy and security

- NextSet talks only to `https://www.liftosaur.com/api/v1`, through Garmin's phone connection, and to the webhook address if you enter one ([what is sent](docs/WEBHOOK.md)). There is no NextSet server, tracking or analytics.
- Your API key is one of NextSet's app settings, so it passes through Garmin's phone app and is stored on the watch. NextSet never shows it in full, logs it or sends it anywhere but Liftosaur. Treat it like a password: it gives full access to your Liftosaur account. If it leaks, delete it in Liftosaur and create a new one.
- The **Background** permission is only used for the reminder about a waiting upload. It checks whether the phone is connected and sends nothing.
- Workout history on the watch stays on the watch, apart from what is uploaded to Liftosaur and the Garmin activity.

## FAQ

**Does it work without the phone?** Logging does, once routines are synced. Sync and upload need the phone's connection. Finished workouts wait in the queue until the phone is back.

**I use [liftosaur2garmin](https://github.com/Zettt/liftosaur2garmin). Does that work?** It should, with liftosaur2garmin v2 ([l2g.zettt.com](https://l2g.zettt.com)), but this has not been confirmed with a real upload yet. Older versions failed on any Liftosaur workout that has a note; its author says v2 fixes that. NextSet adds a note only for a replaced exercise or extra warmups (up to 0.3.5 it added one to every workout). Since 0.7.0 NextSet can also start the sync itself, see [docs/WEBHOOK.md](docs/WEBHOOK.md).

**Test key or sync fails with a code. What does it mean?** "HTTP" codes come from Liftosaur, "CIQ" codes from the watch or the Garmin Connect app. [docs/ERROR_CODES.md](docs/ERROR_CODES.md) lists them all.

**Why five buttons only?** Every action is mapped to UP, DOWN, START, BACK and hold UP, so it works with sweaty hands and gloves. Touch-only watches would need their own controls.

## Contributing

Bug reports, watch reports and pull requests are welcome. See [CONTRIBUTING.md](CONTRIBUTING.md) for setup, build, tests and conventions.

## License

[GNU AGPL v3.0](LICENSE) © 2026 Tristan Marl
