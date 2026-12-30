// Step lists several scenarios share. The key sequences follow source/ui.
import type { Step } from "./types";

export const small = { program: "small", unit: "kg" } as const;
// Day 1 of "small" (squat, bench press, chin up): before, and after it progressed once.
export const unchanged = ["60kg", "40kg", "0kg"];
export const progressed = ["62.5kg", "42.5kg", "0kg"];

// Through the Home menu: on a first launch the app may have started a sync by itself.
export const sync: Step[] = [
  ["until", "view", "Home"],
  ["until", "idle", 30000],
  ["key", "menu"],
  ["until", "view", "Menu"],
  ["item", "sync"],
  ["until", "idle", 30000],
  ["until", "view", "Home"],
];

export const start: Step[] = [
  ["key", "start"],
  ["until", "view", "Overview"],
];

// On Resume / Save / Discard. The robot's START waits until the screen takes it.
export const save: Step[] = [
  ["until", "view", "FinishChoice"],
  ["key", "down"],
  ["key", "start"],
  ["until", "view", "Summary"],
];

// The bench build waits much shorter than the store app before it tries again.
export const uploaded: Step[] = [
  ["until", "queue", 0, 30000],
  ["until", "idle", 30000],
];
