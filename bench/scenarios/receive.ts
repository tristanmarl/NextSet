// The live workout, step 2 ("Take over sets" in docs/LIVE_WORKOUT_PLAN.md, setting "Send and
// receive"). The watch looks at Liftosaur with a sent set, every 20 s while a rest is on screen and
// when the Overview opens: a phone change is made where one of these follows. ["until", "set", ...]
// waits for the watch to show it. Exercises and sets are counted from 0, warmups from 100.
import type { Expect } from "../server/judge";
import { act, lifter, live, once, shows } from "./live";
import { progressed, small, unchanged, uploaded } from "./steps";
import type { Scenario, Step } from "./types";

export const finish: Step[] = [lifter("save"), ...uploaded];
export const set = (exercise: number, slot: number, want: object): Step => ["until", "set", exercise, slot, want];
export const done = (exercise: number, slot: number, want: object = {}) => set(exercise, slot, { done: true, ...want });
export const count = (what: "sets" | "warmups", exercise: number, n: number): Step => ["until", what, exercise, n];
export const named = (exercise: number, name: string): Step => ["until", "exercise", exercise, name];
export const key = (name: string): Step => ["key", name];
export const wait = (ms: number): Step => ["wait", ms];
// Both sides have the same sets with the same values.
export const agrees = act("agrees");
export const rest = (all: Step[]): Step[] => [lifter("log", "all"), ...all, ...finish];

export function receive(name: string, about: string, world: Scenario["world"], steps: Step[], expect: Expect): Scenario {
  const scenario = live(name, about, world, steps, expect);
  return { ...scenario, prefs: { liveSync: 2 }, expect: { ...scenario.expect, receive: true } };
}

const join = receive(
  "sync-join",
  "Ticked on the phone before START and during rests, on the shown exercise and another (journeys 2, 6)",
  small,
  [
    act("start"),
    act("tick", 0, 100),
    act("tick", 0, 0),
    lifter("start"),
    done(0, 100, { phone: true }),
    done(0, 0, { phone: true, reps: 5, weight: "60kg" }),
    // A tick on the phone starts no rest.
    ["until", "rest", false],
    lifter("log", 1),
    act("tick", 1, 0),
    act("tick", 1, 1),
    done(1, 0, { phone: true }),
    done(1, 1, { phone: true }),
    lifter("open", 1),
    ...rest([shows]),
  ],
  once
);

const correct = receive(
  "sync-correct",
  "Corrected on the phone: the shown exercise, a warmup of another, RPE, and one the watch changed later (journey 10)",
  small,
  [
    lifter("start"),
    lifter("log", 2),
    shows,
    act("correct", 0, 0, 4, 55),
    done(0, 0, { reps: 4, weight: "55kg" }),
    lifter("open", 1),
    lifter("log", 1),
    shows,
    act("correct", 0, 100, 5, 25),
    done(0, 100, { weight: "25kg" }),
    act("rpe", 1, 0, 8),
    done(1, 0, { rpe10: 80 }),
    // Changed on both, the watch's change not sent yet: the watch's counts.
    act("gone", "all"),
    lifter("correct", 1),
    wait(5000),
    act("overruled", "correct", 1, 0, 6, 35),
    act("back"),
    agrees,
    done(1, 0, { reps: 9, weight: "40kg" }),
    ...rest([agrees]),
  ],
  { records: 1, advanced: 1, weights: ["60kg", "42.5kg", "0kg"] }
);

const undo = receive(
  "sync-undo",
  "Un-ticked and removed on the phone: a set ticked there, sets the watch logged after 60 s, and one before (journeys 11, 23)",
  small,
  [
    lifter("start"),
    lifter("log", 3),
    lifter("open", 1),
    lifter("log", 1),
    act("tick", 2, 0),
    done(2, 0, { phone: true }),
    act("untick", 2, 0),
    set(2, 0, { done: false }),
    // Within 60 s an un-tick of the watch's set looks like a lost write: it is sent again.
    act("overruled", "untick", 1, 0),
    agrees,
    wait(65000),
    act("untick", 0, 1),
    set(0, 1, { done: false, reps: 5, weight: "60kg" }),
    act("delset", 1, 0),
    count("sets", 1, 1),
    // One START logs the opened set again.
    lifter("open", 0),
    lifter("log", 1),
    done(0, 1, { reps: 5, weight: "60kg" }),
    ...rest([agrees]),
  ],
  once
);

const target = receive(
  "sync-target",
  "A new target on the phone, against a weight changed on that set and a carried one (journeys 12, 14)",
  small,
  [
    lifter("start"),
    lifter("log", 1),
    lifter("weight", 2),
    set(0, 0, { weight: "65kg" }),
    set(0, 1, { weight: "65kg" }),
    act("target", 0, 0, 6, 57.5),
    // The lifter's weight stays, the reps follow.
    set(0, 0, { done: false, reps: 6, weight: "65kg" }),
    act("target", 0, 1, 6, 55),
    set(0, 1, { done: false, reps: 6, weight: "55kg" }),
    act("target", 1, 0, 10, 45),
    set(1, 0, { done: false, reps: 10, weight: "45kg" }),
    ...rest([agrees]),
  ],
  // lp goes by the weights lifted.
  { records: 1, advanced: 1, weights: ["70kg", "42.5kg", "0kg"] }
);

const typed = receive(
  "sync-typed",
  "Typed into open sets: a weight, reps, both, a weight the plates cannot make (journey 13)",
  small,
  [
    lifter("start"),
    lifter("log", 1),
    act("type", 0, 0, null, 55),
    set(0, 0, { done: false, weight: "55kg" }),
    // Reps and a weight the plates cannot make show only after START.
    act("type", 0, 1, null, 55.3),
    act("type", 1, 0, 6, null),
    act("type", 1, 1, 7, 45),
    set(1, 1, { done: false, weight: "45kg" }),
    lifter("log", 1),
    done(0, 0, { weight: "55kg" }),
    lifter("log", 1),
    done(0, 1, { weight: "55.3kg" }),
    lifter("open", 1),
    lifter("log", 1),
    done(1, 0, { reps: 6 }),
    lifter("log", 1),
    done(1, 1, { reps: 7, weight: "45kg" }),
    ...rest([agrees]),
  ],
  // The squat was lifted lighter, the bench press once with 7 reps.
  { records: 1, advanced: 1, weights: ["57.5kg", "40kg", "0kg"] }
);

const swap = receive(
  "sync-swap",
  "Swapped on the phone: another exercise before its first set, the shown one after two sets (journeys 15, 16)",
  small,
  [
    lifter("start"),
    lifter("log", 2),
    act("swap", 1, "chestPress", "leverageMachine"),
    named(1, "Chest Press"),
    act("swap", 0, "legPress", "leverageMachine"),
    named(0, "Leg Press"),
    done(0, 0, { reps: 5, weight: "60kg" }),
    ...rest([agrees]),
  ],
  once
);

const addRemove = receive(
  "sync-add",
  "Sets and warmups added and removed on the phone, on the shown exercise and others (journeys 19, 23)",
  small,
  [
    lifter("start"),
    lifter("log", 1),
    act("addset", 0),
    count("sets", 0, 3),
    act("addset", 1),
    count("sets", 1, 3),
    act("addwarmup", 1),
    count("warmups", 1, 1),
    act("delset", 2, 1),
    count("sets", 2, 1),
    act("delset", 0, 2),
    count("sets", 0, 2),
    act("delset", 1, 100),
    count("warmups", 1, 0),
    act("addwarmup", 0),
    count("warmups", 0, 2),
    ...rest([agrees]),
  ],
  once
);

const editor = receive(
  "sync-editor",
  "A change while the set editor is open, and one in the last seconds of a rest: both come later",
  { program: "quick", unit: "kg" },
  [
    lifter("start"),
    lifter("log", 2),
    act("target", 1, 0, 10, 45),
    // The reply of the logged set comes 3 s after it, under the editor.
    key("menu"),
    ["until", "view", "SetEdit"],
    wait(8000),
    set(1, 0, { reps: 8, weight: "40kg" }),
    key("back"),
    set(1, 0, { reps: 10, weight: "45kg" }),
    // A rest of 20 s: the warning at 10 s, the end at 20, and a look of the watch around the end.
    lifter("log", 1),
    wait(9000),
    act("target", 1, 1, 10, 45),
    set(1, 1, { reps: 10, weight: "45kg" }),
    // A reply that arrives just before a rest ends: the change in it waits until the alert is over.
    lifter("open", 1),
    lifter("log", 1),
    wait(5000),
    act("target", 2, 0, 8, null),
    act("fault", "GET /workout/current", "slow 5000"),
    key("back"),
    key("back"),
    ["until", "view", "Overview"],
    set(2, 0, { reps: 8 }),
    // The rest still ends, with its alert, before the next set is logged.
    wait(6000),
    ...rest([agrees]),
  ],
  { records: 1, advanced: 1, weights: progressed }
);

const question = receive(
  "sync-question",
  "A change while a question is open comes after the answer",
  { program: "questions", unit: "kg" },
  [
    lifter("start"),
    lifter("open", 1),
    lifter("log", 1),
    // The squat asks for its RPE; the reply to the deadlift set comes meanwhile. The change comes
    // right before the question, so that no look without it can be taken over.
    lifter("open", 0),
    act("target", 2, 0, 5, 45),
    lifter("log", 1, "ask"),
    ["until", "view", "Question"],
    wait(8000),
    set(2, 0, { weight: "40kg" }),
    // Answered: in the rest that runs the watch learns of the target.
    key("start"),
    set(2, 0, { weight: "45kg" }),
    ...rest([agrees]),
  ],
  { records: 1, advanced: 1, weights: ["60kg", "80kg", "40kg", "20kg"] }
);

const timed = receive(
  "sync-timed",
  "A change during a timed set comes after it",
  { program: "timedHolds", unit: "kg" },
  [
    lifter("start"),
    lifter("open", 3),
    lifter("log", 1),
    lifter("open", 0),
    act("target", 3, 1, 6, 45),
    key("start"),
    wait(8000),
    set(3, 1, { weight: "40kg" }),
    lifter("log", 1),
    set(3, 1, { reps: 6, weight: "45kg" }),
    ...rest([agrees]),
  ],
  { records: 1, advanced: 1, weights: ["0kg", "20kg", "40kg", "40kg"] }
);

const press = receive(
  "sync-press",
  "START while a reply with three changes is being merged: the set stays, the changes come",
  small,
  [
    lifter("start"),
    lifter("log", 2),
    shows,
    act("correct", 0, 0, 4, 55),
    act("addset", 0),
    act("target", 1, 0, 10, 45),
    ["until", "reply", 45000],
    lifter("log", 1),
    done(0, 1),
    done(0, 0, { reps: 4, weight: "55kg" }),
    count("sets", 0, 3),
    set(1, 0, { weight: "45kg" }),
    ...rest([agrees]),
  ],
  { records: 1, advanced: 1, weights: ["60kg", "42.5kg", "0kg"] }
);

const old = receive(
  "sync-old",
  "A phone that is behind swaps and removes what the watch logged, and a write lost to the phone's sync",
  small,
  [
    lifter("start"),
    lifter("log", 2),
    shows,
    act("offline"),
    lifter("log", 1),
    lifter("open", 1),
    lifter("log", 1),
    shows,
    // The squat set is open there again and sent once more; the bench press set is gone there and
    // stays on the watch.
    act("swap", 0, "legPress", "leverageMachine"),
    act("delset", 1, 0),
    act("online"),
    named(0, "Leg Press"),
    done(0, 1, { reps: 5, weight: "60kg" }),
    done(1, 0),
    // The phone stores what it had read before the watch's next set.
    act("collide", "tick", 2, 0),
    lifter("log", 1),
    done(2, 0, { phone: true }),
    // Long enough for a look that shows the set open, and the send after it.
    wait(30000),
    ...rest([]),
  ],
  { records: 1, advanced: 1, weights: progressed, missing: [{ exercise: 1, set: 0 }] }
);

const dies = receive(
  "sync-dies",
  "The watch is gone for a while and the phone goes on: back, it takes over the ticks (journey 8)",
  small,
  [
    lifter("start"),
    lifter("log", 2),
    shows,
    act("gone", "all"),
    lifter("log", 1),
    wait(5000),
    act("tick", 1, 0),
    act("tick", 1, 1),
    ["die"],
    ["until", "view", "Home"],
    act("back"),
    lifter("start"),
    done(1, 0, { phone: true }),
    done(1, 1, { phone: true }),
    ...rest([agrees]),
  ],
  once
);

// After a crash in a live step the workout goes on without the link: one kill per run.
const killed = receive(
  "sync-killed",
  "The app is killed right after it saved a phone correction",
  small,
  [
    lifter("start"),
    lifter("log", 2),
    shows,
    ["crash", "merged", 1],
    act("correct", 0, 0, 4, 55),
    done(0, 0, { reps: 4, weight: "55kg" }),
    lifter("start"),
    ...rest([]),
  ],
  { records: 1, advanced: 1, weights: ["60kg", "42.5kg", "0kg"] }
);

export const receiveScenarios = [
  join, correct, undo, target, typed, swap, addRemove, editor, question, timed, press, old, dies, killed,
];
