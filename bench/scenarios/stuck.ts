// Uploads that wait for the lifter.
import { sync } from "./steps";
import type { Scenario, Step } from "./types";

// Err in source/ErrorCodes.mc.
const UPLOAD_BLOCKED = 48;
const UPLOAD_MAPPING = 50;

const waits = (name: string, about: string, before: Step, error: number, open: boolean): Scenario => ({
  name,
  about,
  world: { program: "small", unit: "kg" },
  steps: [
    ...sync,
    ["lifter", "start"],
    ["lifter", "log", "all"],
    before,
    ["lifter", "save"],
    ["until", "error", error, 30000],
    ["until", "idle", 30000],
  ],
  expect: { records: 0, advanced: 0, weights: ["60kg", "40kg", "0kg"], missing: "all", waiting: 1, open },
});

export const programChanged = waits(
  "program-changed",
  "The phone renames the day before the upload",
  ["do", "program", "renamed"],
  UPLOAD_MAPPING,
  false
);
export const blocked = waits("blocked", "The phone has a workout open at upload", ["do", "start"], UPLOAD_BLOCKED, true);
