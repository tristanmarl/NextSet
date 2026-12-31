# Device tests

What still has to be checked on a real watch, what has been confirmed, and the measurements the code relies on. The simulator is not a watch: a check is done only when someone saw it on real hardware.

Keep this file at about one page. When a check is done, move it to **Confirmed** as one line with the watch, version and date, or delete it if daily use covers it. Delete checks for things that no longer exist. Results of unit tests and builds do not belong here. The long log kept until 2026-12-29 is in the git history (`git show 7068cf2:docs/DEVICE_TESTS.md`).

## Open

New in 0.7.0, on the Forerunner 965:

- [ ] **Phone settings.** The settings page opens in Garmin Connect. A key of 40+ characters and a long webhook address stay intact. A pasted key starts the first sync while NextSet is open. Changing another setting does not clear the key. The key from 0.6.6 is still there after the update, and a key typed on the watch shows up on the phone. Then once on a Connect IQ 3.4 watch (fenix 6 Pro, Forerunner 945 LTE).
- [ ] **Webhook from the watch.** An uploaded workout calls the address; without the phone the call is sent later. The receiver's side works, see below.
- [ ] **Save Garmin activity off.** Heart rate shows on the set screen, rest alerts vibrate, NextSet stays in front during a long rest, and Garmin Connect gets no activity from NextSet.
- [ ] **Exercise without a planned weight and without history.** The set screen shows a dash, START opens Change weight, the next START logs, and Liftosaur has the weight.
- [ ] **Refresh at launch.** Change a weight in Liftosaur and open NextSet more than six hours after the last sync: the new weight is there. Without the phone the old routines stay and no error shows.
- [ ] **Sync and upload under bad conditions.** Start a workout during a sync. Lose the phone connection during a request ("No response · will retry"). Leave the app during an upload: the workout arrives once. A workout that no longer fits the program does not hold back the next one.
- [ ] **Lap fields with a store install.** Open a workout recorded with NextSet from the Connect IQ Store in Garmin Connect, tab Laps: exercise, set, reps and weight show per lap, and the sets and volume show in the summary.

New after 0.7.0, on the Forerunner 965:

- [ ] **Upload reminder.** Finish a workout without the phone, close NextSet, bring the phone back: within about 20 minutes the watch asks once "Workout not uploaded. Open NextSet?". Yes opens NextSet and the workout uploads, No ends it. Then once on a Connect IQ 3.4 watch.
- [ ] **No reminder during another activity.** The same with one of Garmin's own activities running: no question until it is over. The simulator cannot show whether the background part sees that activity.
- [ ] **Weight steps from an uneven weight.** With 41.25 kg or 102.5 lb, UP goes to the next round weight and DOWN back to the uneven one.

Needs another watch or a special program:

- [ ] **A day with 40 or more sets:** sync, log a set, upload. Garmin's simulator answers every reply over 16 KB with CIQ -402, such a day has 20 KB and more. Whether a real watch does the same is unknown; if so, such a day cannot be synced.
- [ ] **Forerunner 255 or 255S with a full week:** sync, open the app, START. Crash reports came from this watch (0.5.0 and 0.6.1, "Watchdog Tripped Error"); the fix is checked in the simulator only.
- [ ] **fenix 7 or fenix 8:** Test key and a sync. CIQ -200 was reported with 0.6.5; 0.6.6 changed the request headers, not yet confirmed by a user.
- [ ] **Values not yet seen in a real upload:** RPE, prompted variables, one-sided timed sets, pounds, and progression after timed sets.

## Confirmed on a Forerunner 965

- **Daily use:** all workouts since 2026-11-01 were logged with NextSet (user, 2026-12-29).
- **Sync and upload** (0.3.0, 2026-09-30): key entry on the watch, routine sync, supersets, upload, a workout finished offline and uploaded later, progression in Liftosaur.
- **In Liftosaur's history** (read 2026-12-29): real workout duration, seconds of timed sets, completed warmups, exercises with both sides counted.
- **In Garmin Connect:** the activity shows as Strength Training with heart rate and duration. The FIT file has one lap per set with NextSet's own fields; Garmin Connect did not display them for a sideloaded build. The firmware's "Set 1" screen does not appear.
- **Resume after a watch reboot** (0.3.4, 2026-10-29): the workout went on at the right set. Garmin Connect then has two activities.
- **Buttons** (0.3.5, 2026-10-29): only hold UP reaches the app. Hold DOWN opens the music controls, hold START does nothing.

## Confirmed without a watch

- **liftosaur2garmin Instant Sync** (v2.2.1, 2026-12-29): an empty `POST` over https, sent from a browser, was answered with 202. The mock workout was in Garmin Connect about half a minute later, with its 5 sets, reps and weights. Two exercises got a different name, there was no heart rate, and liftosaur2garmin kept showing "Garmin upload pending confirmation".

## Firmware crash on 2026-10-29

A Forerunner 965 (firmware 29.05, NextSet 0.3.4) rebooted during a workout, 89 to 90 s after a set was logged, in the second a 90 s rest would end. The watch's `err_log.bak` says "RTL Trap", error `0x035`; Connect IQ logged no NextSet error. At that moment NextSet saved the session, vibrated for 1 s and redrew the screen. The same moment passed about 18 more times in that workout without a fault, so this is probably a firmware fault that NextSet may trigger. Since then nothing is saved in the tick that vibrates.

If it happens again at the end of a rest, report it to Garmin with `/GARMIN/DEBUG/err_log.bak` and `/GARMIN/DEBUG/dump/RAM.zip`.

## Measurements (Forerunner 965, 2026-12-31)

Firmware 29.52, release build of the code after 0.7.0 (`6d5a820`), `scripts/watch-probe.sh`: every step three times with the largest data, a day of 10 exercises with 4 sets and 2 warmups each, 32 cached exercises, up to three uploads waiting. All 40 steps did their work, none stopped the app. Medians:

| Step | ms |
| --- | ---: |
| Launch: nothing pending / three uploads waiting | 386 / 622 |
| Launch during a full workout / with three uploads waiting | 1077 / 1241 |
| START, its four steps together | 1124 |
| Log the first / the last set, until it is saved | 368 / 472 |
| Save the workout, the longest of six steps | 453 |
| Sync one day: check, convert, save | 203 + 343 + 189 |
| Upload, the longest step (map the start reply) | 691 |

Lowest free memory after a step: 377 of 763 KB. Not measured: the transfer over the phone and what the firmware needs to parse a reply, the memory peak inside a step, the battery, FIT recording (off in the probe).

## Measurements (simulator, 0.7.0)

Largest day: 10 exercises with 4 sets each, 2 warmups on 3 of them (memory) or on all of them (watchdog). Same memory numbers on fr255s and fenix6xpro.

| What | Value |
| --- | --- |
| Raw reply for one day | 95 560 bytes |
| Peak while it is converted | 95 720 bytes (132 200 before the unused fields were dropped) |
| Free memory required before a sync request (`LiftosaurLogic.SYNC_NEED_DAY`) | 112 640 bytes |
| Estimated free memory on a 512 KB fr255 with 8 full days | 230 to 250 KB |
| Watchdog limit per callback | 120 000 bytecodes on fr255 and fr255s, 240 000 on the other 65 watches |
| Heaviest steps on fr255s, share of that limit | mapping an upload with its warmups 68 % (94 % with 20 sets added on the watch), opening the app during a full workout with 3 uploads waiting 66 %, saving 53 %, START 52 %, checking a day reply 29 % |

Measure the watchdog with `scripts/watchdog.sh --exact`. It runs with Save Garmin activity off, so FIT recording is not included. The simulator does not show the memory the firmware needs to parse a reply.
