// The app ends at the n-th stored record, request or reply and then at every `every`-th one after
// it, so one workout is crashed several times. With n = 1 ... every this reaches every point of a
// workout; the later crashes of a run count from the restart, so their place shifts a little. Each
// iteration is a day of its own and has to end with its workout in Liftosaur once.
import type { Scenario, Step } from "./types";

const iteration = (what: string, n: number, every: number): Step[] => [
  ["crash", what, n, every],
  // After a crash in a sync the app holds it back until the lifter asks again, as this does.
  ["lifter", "sync"],
  ["lifter", "start"],
  ["lifter", "log", "all"],
  ["lifter", "save"],
  // After a crash in an upload the app holds the queue until the lifter retries.
  ["lifter", "upload"],
  ["until", "idle", 30000],
  ["dump"],
];

// `every` has to be more than what the app redoes after a restart, or it never gets on. A workout
// without a crash has about 95 stored records and 13 requests and replies.
const sweep = (what: string, every: number): Scenario => ({
  name: "sweep-" + what,
  about: `The app ends at every ${what} point once`,
  long: true,
  recording: false,
  world: { program: "sweep", unit: "kg" },
  steps: [...Array.from({ length: every }, (_, i) => iteration(what, i + 1, every)).flat(), ["crash"]],
  expect: { records: every, advanced: every, weights: ["60kg"], sweep: true },
});

export const sweeps: Scenario[] = [sweep("stored", 20), sweep("asked", 6), sweep("answered", 6)];
