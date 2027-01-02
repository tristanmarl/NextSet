// The live workout, step 3 ("Take over exercises" in docs/LIVE_WORKOUT_PLAN.md, setting "Send and
// receive"). Covers exercises added, removed, reordered, the 12-exercise limit, a combined sync
// and refusing to remove the last exercise. Superset changes are left out (world.ts has no action
// for them).
import { act, lifter, once, shows } from "./live";
import { agrees, count, done, finish, key, named, receive, rest, set, wait } from "./receive";
import { small, unchanged } from "./steps";
import type { Scenario, Step } from "./types";

const exercises = (n: number): Step => ["until", "exercises", n];
const shown = (name: string): Step => ["until", "shown", name];
const phone = (text: string): Step => ["until", "phone", text];
const note = (text: string): Step => ["until", "note", text, 60000];

const add = receive(
  "sync-ex-add",
  "Added on the phone during a rest: logged on the watch, first set already ticked, and without reps or weight",
  small,
  [
    lifter("start"),
    lifter("log", 2),
    shows,
    // Added with a target during a rest, then logged on the watch.
    act("offline"),
    act("addexercise", "chestPress", "leverageMachine"),
    act("target", 3, 0, 10, 50),
    act("addset", 3),
    act("online"),
    exercises(4),
    named(3, "Chest Press"),
    set(3, 0, { done: false, reps: 10, weight: "50kg" }),
    lifter("open", 3),
    lifter("log", 1),
    agrees,
    // Added with its first set already ticked on the phone.
    act("offline"),
    act("addexercise", "legPress", "leverageMachine"),
    act("target", 4, 0, 8, 80),
    act("addset", 4),
    act("tick", 4, 0),
    act("online"),
    exercises(5),
    named(4, "Leg Press"),
    done(4, 0, { phone: true, reps: 8, weight: "80kg" }),
    set(4, 1, { done: false, reps: 8, weight: "80kg" }),
    // Added without history (no reps or weight in the plan): START opens the editor.
    act("addexercise", "bicepCurl", "dumbbell"),
    exercises(6),
    named(5, "Bicep Curl"),
    lifter("open", 5),
    key("start"),
    ["until", "view", "SetEdit"],
    lifter("log", 1),
    agrees,
    ...rest([agrees]),
  ],
  once
);

const remove = receive(
  "sync-ex-remove",
  "Removed on the phone with nothing logged on the watch: another one (ticked on phone) and the one on screen",
  small,
  [
    lifter("start"),
    lifter("log", 2),
    lifter("open", 1),
    shown("Bench Press"),
    // Finish Squat on the phone so no open set remains later while Squat's rest keeps running.
    act("tick", 0, 1),
    // Ticked only on the phone, then removed: must still go.
    act("tick", 2, 0),
    done(0, 1, { phone: true }),
    done(2, 0, { phone: true }),
    act("delexercise", 2),
    exercises(2),
    shown("Bench Press"),
    // Removing the shown exercise leaves no open set: back to Overview, never FinishChoice.
    act("delexercise", 1),
    exercises(1),
    ["until", "view", "Overview"],
    wait(2000),
    ["until", "view", "Overview"],
    agrees,
    ...finish,
  ],
  // Only Squat was done; Bench Press was removed before logging.
  { records: 1, advanced: 1, weights: ["62.5kg", "40kg", "0kg"] }
);

const removeLogged = receive(
  "sync-ex-remove-logged",
  "Removed after sets were logged on the watch (online and by a phone that is behind): stays, named missing",
  small,
  [
    lifter("start"),
    lifter("log", 2),
    lifter("open", 1),
    lifter("log", 1),
    shows,
    // Online phone removes Bench Press (index 1); phone now has [Squat, Chin Up].
    act("delexercise", 1),
    count("sets", 1, 1),
    done(1, 0),
    // Behind phone removes Chin Up (now index 1 on the phone) after the watch logs set 0.
    lifter("open", 2),
    act("offline"),
    lifter("log", 1),
    shows,
    act("delexercise", 1),
    act("online"),
    count("sets", 2, 1),
    done(2, 0),
    exercises(3),
    // Squat is still in Liftosaur and finishes the day.
    lifter("log", "all"),
    agrees,
    ...finish,
    note("Uploaded · 2 exercises missing"),
  ],
  {
    records: 1,
    advanced: 1,
    weights: ["62.5kg", "40kg", "0kg"],
    missing: [{ exercise: 1, set: 0 }, { exercise: 2, set: 0 }],
  }
);

const move = receive(
  "sync-ex-move",
  "Order changed on the phone while an exercise is on screen: it stays on screen",
  small,
  [
    lifter("start"),
    lifter("log", 2),
    lifter("open", 1),
    shown("Bench Press"),
    // Move Bench Press to the front while it is on screen.
    act("move", 1, 0),
    named(0, "Bench Press"),
    named(1, "Squat"),
    named(2, "Chin Up"),
    shown("Bench Press"),
    // Move Chin Up to the front: Bench Press shifts to index 1 and stays on screen.
    act("move", 2, 0),
    named(0, "Chin Up"),
    named(1, "Bench Press"),
    named(2, "Squat"),
    shown("Bench Press"),
    lifter("log", 1),
    done(1, 0),
    agrees,
    ...rest([agrees]),
  ],
  once
);

const limit = receive(
  "sync-ex-limit",
  "13th exercise is not taken over ('Phone change not shown'), other changes are, logged sets still go out",
  { program: "twelve", unit: "kg" },
  [
    lifter("start"),
    lifter("log", 1),
    shows,
    act("offline"),
    act("addexercise", "bicepCurl", "dumbbell"),
    act("target", 1, 0, 6, 45),
    act("online"),
    phone("Phone change not shown"),
    set(1, 0, { done: false, reps: 6, weight: "45kg" }),
    exercises(12),
    lifter("open", 1),
    lifter("log", 1),
    shows,
    lifter("log", "all"),
    shows,
    ...finish,
  ],
  { records: 1, advanced: 1, weights: ["42.5kg", ...Array(11).fill("40kg")] }
);

const all = receive(
  "sync-ex-all",
  "Add, remove, move and a corrected set all at once in one sync of the phone",
  small,
  [
    lifter("start"),
    lifter("log", 2),
    shows,
    act("sync"),
    act("offline"),
    act("correct", 0, 0, 4, 55),
    act("delexercise", 2),
    act("addexercise", "legPress", "leverageMachine"),
    act("target", 2, 0, 10, 80),
    act("move", 1, 0),
    act("online"),
    // Checked before named() so broken builds that ignore order fail check 8.
    agrees,
    exercises(3),
    named(0, "Bench Press"),
    named(1, "Squat"),
    named(2, "Leg Press"),
    done(1, 0, { reps: 4, weight: "55kg" }),
    set(2, 0, { done: false, reps: 10, weight: "80kg" }),
    ...rest([agrees]),
  ],
  // Squat missed 5 reps on set 0 (no lp step); Bench Press completed 2x8 at 40kg.
  { records: 1, advanced: 1, weights: ["60kg", "42.5kg", "0kg"] }
);

const last = receive(
  "sync-ex-last",
  "The last exercise cannot be removed on the watch: 'Phone change not shown'",
  small,
  [
    act("start"),
    lifter("start"),
    agrees,
    act("offline"),
    act("delexercise", 2),
    act("delexercise", 1),
    act("online"),
    agrees,
    exercises(1),
    // Overruled so the judge does not expect the watch to obey the empty workout.
    act("overruled", "delexercise", 0),
    lifter("open", 0),
    wait(11000),
    key("back"),
    phone("Phone change not shown"),
    exercises(1),
    // Add an exercise back so the workout can finish with a logged set.
    act("offline"),
    act("addexercise", "legPress", "leverageMachine"),
    act("target", 0, 0, 8, 80),
    act("online"),
    agrees,
    exercises(1),
    named(0, "Leg Press"),
    ...rest([agrees]),
  ],
  { records: 1, advanced: 1, weights: unchanged }
);

export const exerciseScenarios: Scenario[] = [add, remove, removeLogged, move, limit, all, last];
