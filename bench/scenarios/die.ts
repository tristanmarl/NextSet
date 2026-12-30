import { progressed, save, small, start, sync, uploaded } from "./steps";
import type { Scenario } from "./types";

export const dieUpload: Scenario = {
  name: "die-upload",
  about: "The app dies after /workout/start was answered",
  world: small,
  steps: [
    ...sync,
    ...start,
    ["log", "all"],
    // Holds the reply to the sets, so the app is still in the upload when it dies.
    ["do", "fault", "POST /workout/sets", "slow 20000"],
    ...save,
    ["wait", 8000],
    ["die"],
    ["until", "view", "Home"],
    ...uploaded,
  ],
  expect: { records: 1, advanced: 1, weights: progressed, requests: { "POST /workout/sets": 2 } },
};
