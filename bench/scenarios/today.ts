// What the app does today, with programs from server/programs.ts.
import { sync, uploaded } from "./steps";
import type { Scenario, Step } from "./types";

const lifter = (...what: unknown[]): Step => ["lifter", ...what];
const world = (program: string, unit: "kg" | "lb" = "kg") => ({ program, unit });
const begin: Step[] = [...sync, lifter("start")];
const finish: Step[] = [lifter("save"), ...uploaded];

// One workout, every set as planned.
const all = (name: string, about: string, of: Scenario["world"], weights: (string | null)[]): Scenario => ({
  name,
  about,
  world: of,
  steps: [...begin, lifter("log", "all"), ...finish],
  expect: { records: 1, advanced: 1, weights },
});

export const pounds = all("pounds", "An account in lb, with fractions", world("pounds", "lb"), ["140lb", "100lb", "20lb"]);
// Liftosaur hands the weights out in lb already, rounded to the lb plates.
export const kilos = all("pounds-kg", "A program in kg in an account in lb", world("kilos", "lb"), ["137.5lb", "92.5lb"]);
export const timed = all("timed", "A hold, a one-sided one, a weighted one and EMOM", world("timed"), ["0kg", "20kg", "40kg", "40kg"]);
export const questions = all("questions", "RPE, a prompted variable, AMRAP and one-sided reps", world("questions"), ["60kg", "80kg", "40kg", "20kg"]);
export const superset = all("superset", "Two exercises in rotation", world("superset"), ["62.5kg", "42.5kg"]);

export const noweight: Scenario = {
  name: "noweight",
  about: "Equipment and no weight in the plan: the lifter enters 10kg",
  world: world("noweight"),
  steps: [...begin, lifter("open", 0), lifter("weight", 4), lifter("log", "all"), ...finish],
  expect: { records: 1, advanced: 1, weights: [null] },
};

export const partial: Scenario = {
  name: "partial",
  about: "Only the first exercise, then save",
  world: world("small"),
  steps: [...begin, lifter("log", 3), ...finish],
  expect: { records: 1, advanced: 1, weights: ["62.5kg", "40kg", "0kg"] },
};

export const edits: Scenario = {
  name: "edits",
  about: "Weight changed, a set corrected, deleted, left open and added",
  world: world("small"),
  steps: [
    ...begin,
    // Squat: the warmup, then 65kg, one rep more afterwards.
    lifter("log", 1),
    lifter("weight", 2),
    lifter("log", 1),
    lifter("correct", 1),
    lifter("log", 1),
    // Bench press: set 1 deleted and logged again, set 2 deleted and left open.
    lifter("open", 1),
    lifter("log", 1),
    lifter("delete"),
    lifter("log", 2),
    lifter("open", 1),
    lifter("delete"),
    // Chin up: one set more.
    lifter("open", 2),
    lifter("add"),
    lifter("log", 3),
    ...finish,
  ],
  expect: { records: 1, advanced: 1, weights: ["67.5kg", "40kg", "0kg"] },
};

export const sixty: Scenario = {
  name: "sixty",
  about: "60 sets with warmups, one more added on the watch",
  known: "Garmin's simulator answers replies over 16 KB with -402, this day has 27 KB; a real watch is not checked yet",
  world: world("sixty"),
  steps: [...begin, lifter("add"), lifter("log", "all"), ...finish],
  expect: {
    records: 1,
    advanced: 1,
    // Cable and machine weights do not step by 2.5kg.
    weights: ["62.5kg", "62.5kg", "62.5kg", "62.5kg", "62.5kg", "60kg", "62.5kg", "60kg", "62.5kg", "50kg"],
  },
};

// The day is given: the watch's next day does not move on without a connection, and the same day
// within 3 hours counts as recorded already.
const offlineDay = (day: number, ...before: Step[]): Step[] => [
  lifter("start", day),
  ...before,
  lifter("log", "all"),
  lifter("save"),
  ["quit"],
  ["until", "view", "Home"],
];

export const queue4: Scenario = {
  name: "queue4",
  about: "Four workouts without a connection, a fifth is refused, then all are uploaded",
  world: world("fiveDays"),
  steps: [
    ...sync,
    ["do", "gone", "all"],
    ...[1, 2, 3, 4].flatMap((day) => offlineDay(day)),
    ["key", "start"],
    // Err.UPLOAD_QUEUE_FULL
    ["until", "error", 45],
    ["do", "back"],
    ["key", "menu"],
    ["item", "retry_upload"],
    ["until", "queue", 0, 60000],
    ["until", "idle", 30000],
  ],
  expect: { records: 4, advanced: 4, weights: ["62.5kg"], requests: { "POST /workout/finish": 4 } },
};

// Six more sets for each of the first three exercises and two for the fourth: 60 working sets.
const twenty: Step[] = [6, 6, 6, 2].flatMap((count, i) => [
  ...(i ? [["key", "down"] as Step] : []),
  ...Array.from({ length: count }, () => lifter("add")),
]);

export const largest: Scenario = {
  name: "largest",
  about: "Four of the largest workouts waiting on an fr255s, one with 20 sets added",
  known: "Garmin's simulator answers replies over 16 KB with -402, this day has 27 KB; a real watch is not checked yet",
  device: "fr255s",
  long: true,
  world: world("largest"),
  steps: [
    ["until", "view", "Home"],
    ["until", "idle", 90000],
    ["key", "menu"],
    ["item", "sync"],
    ["until", "idle", 90000],
    ["until", "view", "Home"],
    ["do", "gone", "all"],
    ...offlineDay(1, ...twenty),
    ...[2, 3, 4].flatMap((day) => offlineDay(day)),
    ["do", "back"],
    ["key", "menu"],
    ["item", "retry_upload"],
    ["until", "queue", 0, 300000],
    ["until", "idle", 90000],
  ],
  expect: { records: 4, advanced: 4, weights: Array(10).fill("40kg"), requests: { "POST /workout/finish": 4 } },
};
