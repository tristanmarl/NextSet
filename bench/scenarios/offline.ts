import { progressed, save, small, start, sync, uploaded } from "./steps";
import type { Scenario } from "./types";

export const offline: Scenario = {
  name: "offline",
  about: "No connection from START until after Save",
  world: small,
  steps: [
    ...sync,
    ["do", "gone", "all"],
    ...start,
    ["log", "all"],
    ...save,
    ["until", "queue", 1],
    ["until", "idle"],
    ["do", "back"],
    ...uploaded,
  ],
  expect: { records: 1, advanced: 1, weights: progressed },
};
