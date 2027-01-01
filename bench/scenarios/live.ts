// The live workout, step 1 ("Send sets" in docs/LIVE_WORKOUT_PLAN.md). ["do", "shows"] looks at the
// open workout in Liftosaur while the watch's workout runs. A logged set vibrates, so nothing is
// sent for 3 s after it: a "wait" or "shows" gives the app that time.
import type { Expect } from "../server/judge";
import { progressed, small, sync, unchanged, uploaded } from "./steps";
import type { Scenario, Step } from "./types";

export const lifter = (...what: unknown[]): Step => ["lifter", ...what];
export const act = (...what: unknown[]): Step => ["do", ...what];
export const shows = act("shows");
// Long enough for a request after a logged set.
export const moment: Step = ["wait", 7000];
const finish: Step[] = [lifter("save"), ...uploaded];
const five = { program: "fiveDays", unit: "kg" } as const;
export const once: Expect = { records: 1, advanced: 1, weights: progressed };

export const live = (name: string, about: string, world: Scenario["world"], steps: Step[], expect: Expect): Scenario => ({
  name,
  about,
  world,
  prefs: { liveSync: 1 },
  recording: false,
  steps: [...sync, ...steps],
  expect: { ...expect, live: true },
});

const send = live(
  "live",
  "Every set is in the open workout within seconds",
  small,
  [lifter("start"), lifter("log", 1), shows, lifter("log", 1), shows, lifter("log", "all"), shows, ...finish],
  { ...once, requests: { "POST /workout/sets": 3 } }
);

const values = live(
  "live-values",
  "RPE, a prompted variable, AMRAP and one-sided reps",
  { program: "questions", unit: "kg" },
  [lifter("start"), lifter("log", 2), shows, lifter("log", 2), shows, lifter("log", "all"), shows, ...finish],
  { records: 1, advanced: 1, weights: ["60kg", "80kg", "40kg", "20kg"] }
);

const edits = live(
  "live-edits",
  "Corrected and deleted after and before Liftosaur has the set, and a set added",
  small,
  [
    lifter("start"),
    lifter("log", 2),
    shows,
    lifter("correct", 1),
    shows,
    lifter("delete"),
    shows,
    // At once: nothing is sent yet.
    lifter("log", 1),
    lifter("delete"),
    shows,
    lifter("log", 1),
    lifter("correct", 1),
    shows,
    lifter("open", 1),
    lifter("add"),
    lifter("log", "all"),
    shows,
    ...finish,
  ],
  once
);

const lost = live(
  "live-lost",
  "The replies to the start and to the first sets are lost",
  small,
  [
    act("fault", "POST /workout/start", "noreply"),
    act("fault", "POST /workout/sets", "noreply"),
    lifter("start"),
    lifter("log", 1),
    moment,
    lifter("log", 1),
    moment,
    lifter("log", 1),
    shows,
    lifter("log", "all"),
    ...finish,
  ],
  { ...once, requests: { "POST /workout/start": 2, "POST /workout/sets": 2 } }
);

const gone = live(
  "live-gone",
  "No phone for one set, for the middle of the workout, and at Save",
  small,
  [
    lifter("start"),
    lifter("log", 1),
    shows,
    act("gone", "all"),
    lifter("log", 1),
    moment,
    act("back"),
    lifter("log", 1),
    shows,
    act("gone", "all"),
    lifter("log", 2),
    moment,
    act("back"),
    lifter("log", 1),
    shows,
    act("gone", "all"),
    lifter("log", "all"),
    lifter("save"),
    ["until", "queue", 1],
    ["until", "idle", 30000],
    act("back"),
    ...uploaded,
  ],
  once
);

const older = live(
  "live-older",
  "An upload still waits at START: it goes first",
  five,
  [
    act("gone", "all"),
    lifter("start", 1),
    lifter("log", "all"),
    lifter("save"),
    ["until", "queue", 1],
    ["until", "idle", 30000],
    act("back"),
    // The next launch sends it, and START is pressed meanwhile.
    ["die"],
    ["until", "view", "Home"],
    lifter("start", 2),
    lifter("log", 1),
    shows,
    lifter("log", "all"),
    ...finish,
  ],
  { records: 2, advanced: 2, weights: ["62.5kg"], uploadsMeanwhile: true }
);

const discard = live(
  "live-discard",
  "Discard, then discard without a phone: sent after the next launch",
  small,
  [
    lifter("start", 1),
    lifter("log", 2),
    shows,
    lifter("discard"),
    act("shows", "none"),
    lifter("start", 2),
    lifter("log", 2),
    shows,
    act("gone", "all"),
    lifter("discard"),
    moment,
    act("back"),
    ["die"],
    ["until", "view", "Home"],
    act("shows", "none"),
  ],
  { records: 0, advanced: 0, weights: unchanged, missing: "all", requests: { "DELETE /workout/current": 3 } }
);

const join = live(
  "live-join",
  "Started on the phone, one set ticked there: the watch joins",
  small,
  [
    act("start"),
    act("tick", 0, 0),
    lifter("start"),
    lifter("log", 3),
    shows,
    lifter("log", "all"),
    shows,
    ...finish,
  ],
  { ...once, requests: { "GET /workout/current": 1 } }
);

const blocked = live(
  "live-blocked",
  "The phone has another day open: nothing goes into it, all goes at Save",
  five,
  [
    act("start"),
    lifter("start", 2),
    lifter("log", 1),
    moment,
    act("shows", "untouched"),
    act("discard"),
    lifter("log", "all"),
    ...finish,
  ],
  // Day 2 was done: the next one is day 3.
  { records: 1, advanced: 2, weights: ["60kg"], requests: { "POST /workout/start": 2 } }
);

const phone = live(
  "live-phone",
  "The phone corrects a set, adds one, types notes and swaps an exercise in the middle",
  small,
  [
    lifter("start"),
    lifter("log", 2),
    shows,
    act("correct", 0, 0, 4, 55),
    act("addset", 1),
    act("note", "from the phone"),
    lifter("log", 2),
    shows,
    // Bench press to the chest press machine after its first set.
    act("swap", 1, "chestPress", "leverageMachine"),
    lifter("log", 1),
    shows,
    lifter("log", "all"),
    ...finish,
  ],
  // The squat was 4 reps once, the bench press has an open set and is another exercise.
  { records: 1, advanced: 1, weights: unchanged }
);

const stale = live(
  "live-stale",
  "A phone that has not seen a set swaps the exercise: the set is open there and sent again",
  small,
  [
    lifter("start"),
    lifter("log", 1),
    shows,
    act("offline"),
    lifter("log", 1),
    shows,
    act("swap", 0, "legPress", "leverageMachine"),
    act("online"),
    lifter("log", "all"),
    ...finish,
  ],
  // With the squat swapped, Liftosaur's lp makes 25kg of the 60kg lifted, also with nothing stale.
  { records: 1, advanced: 1, weights: ["25kg", "42.5kg", "0kg"] }
);

// The n-th request of a workout is answered and the app ends before it sees the reply: the check of
// the next day, the history, the start, the first sets. Two workouts per run.
const crashed = (name: string, first: number): Scenario =>
  live(
    name,
    `The app ends on reply ${first} and on reply ${first + 1} of a live workout`,
    five,
    [1, 2].flatMap((day): Step[] => [
      ["crash", "answered", first + day - 1],
      lifter("start", day),
      lifter("log", 1),
      moment,
      lifter("log", "all"),
      lifter("save"),
      lifter("upload"),
      ["until", "idle", 30000],
    ]),
    { records: 2, advanced: 2, weights: ["62.5kg"] }
  );

export const liveScenarios: Scenario[] = [
  send, values, edits, lost, gone, older, discard, join, blocked, phone, stale,
  crashed("live-crash-open", 1),
  crashed("live-crash-sets", 3),
];
