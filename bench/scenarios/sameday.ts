import { progressed, save, small, start, sync } from "./steps";
import type { Scenario } from "./types";

// Err.WORKOUT_UPLOAD_SAME_DAY in source/ErrorCodes.mc.
const SAME_DAY = 59;

// The day has three exercises with two sets each.
const ticks = [0, 1, 2].flatMap((e) => [0, 1].map((s) => ["do", "tick", e, s] as ["do", ...unknown[]]));

export const sameday: Scenario = {
  name: "sameday",
  about: "The phone finishes the same day while the watch is offline",
  world: small,
  steps: [
    ...sync,
    ["do", "gone", "all"],
    ...start,
    ["log", "all"],
    ["do", "start"],
    ...ticks,
    ["do", "finish"],
    ...save,
    // The upload has to run into "gone" first.
    ["until", "queue", 1],
    ["until", "idle"],
    ["do", "back"],
    ["until", "error", SAME_DAY, 30000],
    ["until", "idle"],
  ],
  // The upload waits for the lifter, and the phone ticked no warmup.
  expect: { records: 1, advanced: 1, weights: progressed, waiting: 1, missing: [{ exercise: 0, set: 0, warmup: true }] },
};
