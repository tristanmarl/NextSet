import { small, start, sync, unchanged } from "./steps";
import type { Scenario } from "./types";

export const discard: Scenario = {
  name: "discard",
  about: "Three sets, then discard: no record, nothing open",
  world: small,
  steps: [
    ...sync,
    ...start,
    // The first exercise: one warmup and two sets, then the Overview again.
    ["log", 3],
    ["until", "view", "Overview"],
    ["key", "back"],
    ["until", "view", "FinishChoice"],
    ["key", "down", 2],
    ["key", "start"],
    ["until", "view", "Confirm"],
    ["key", "down"],
    ["key", "start"],
    ["until", "view", "Home"],
    ["until", "idle"],
  ],
  expect: { records: 0, advanced: 0, weights: unchanged, missing: "all" },
};
