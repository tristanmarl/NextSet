// One failed request of an upload each, and what source/LiftosaurLogic.mc makes of it.
import { progressed, sync, unchanged, uploaded } from "./steps";
import type { Expect } from "../server/judge";
import type { Scenario, Step } from "./types";

// Err in source/ErrorCodes.mc.
const UNAUTHORIZED = 41;
const TOO_LARGE = 55;

const fault = (name: string, request: string, what: string, after: Step[], expect: Expect): Scenario => ({
  name,
  about: `${what} on ${request}`,
  world: { program: "small", unit: "kg" },
  steps: [...sync, ["lifter", "start"], ["lifter", "log", "all"], ["do", "fault", request, what], ["lifter", "save"], ...after],
  expect,
});

const done: Expect = { records: 1, advanced: 1, weights: progressed };
const waiting = (open: boolean): Expect => ({ records: 0, advanced: 0, weights: unchanged, missing: "all", waiting: 1, open });
const until = (error: number): Step[] => [["until", "error", error, 30000], ["until", "idle", 30000]];

export const faultScenarios: Scenario[] = [
  // Retried by itself. After the sync the next GET of /workout/next is the upload's preview.
  fault("preview-429", "GET /workout/next", "429", uploaded, done),
  fault("preview-500", "GET /workout/next", "500", uploaded, done),
  fault("sets-500", "POST /workout/sets", "500", uploaded, {
    ...done,
    requests: { "POST /workout/sets": 2, "POST /workout/start": 2 },
  }),
  // A cut reply counts as none: the start is sent again and answers with the open workout.
  fault("start-cut", "POST /workout/start", "cut", uploaded, { ...done, requests: { "POST /workout/start": 2 } }),
  // Too large counts as done for the two writes whose reply is not needed.
  fault("sets-toobig", "POST /workout/sets", "toobig", uploaded, done),
  fault("finish-nomemory", "POST /workout/finish", "nomemory", uploaded, done),
  // The start reply holds the set ids: the workout stays open in Liftosaur, the upload waits.
  fault("start-toobig", "POST /workout/start", "toobig", until(TOO_LARGE), waiting(true)),
  fault("start-401", "POST /workout/start", "401", until(UNAUTHORIZED), waiting(false)),
];
