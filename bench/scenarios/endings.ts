// The endings of a live workout: finished or deleted on the phone, the check after the finish and
// joining at the upload. Every first "log 2" is the squat's warmup and first set.
import { live, moment, once, shows, lifter, act } from "./live";
import { progressed, small, unchanged, uploaded } from "./steps";
import type { Step } from "./types";

const missing = (text: string): Step => ["until", "note", text, 60000];

const finished = live(
  "live-finished",
  "Finished on the phone while the watch rests, with an unsent set: Save, no second record, the set named",
  small,
  [
    lifter("start"),
    lifter("log", 2),
    shows,
    act("gone", "all"),
    lifter("log", 1),
    moment,
    act("finish"),
    act("back"),
    // The send is tried again after 30 s, then the finish choice opens with Save selected.
    ["until", "view", "FinishChoice", 60000],
    ["key", "start"],
    ["until", "view", "Summary"],
    ...uploaded,
    missing("1 set missing in Liftosaur"),
  ],
  {
    records: 1,
    advanced: 1,
    weights: unchanged,
    missing: [{ exercise: 0, set: 1 }, { exercise: 1, set: 0 }, { exercise: 1, set: 1 }, { exercise: 2, set: 0 }, { exercise: 2, set: 1 }],
  }
);

const deleted = live(
  "live-deleted",
  "Deleted on the phone: the finish choice opens with Discard selected",
  small,
  [
    lifter("start"),
    lifter("log", 2),
    shows,
    act("discard"),
    lifter("log", 1),
    ["until", "view", "FinishChoice", 30000],
    ["key", "start"],
    ["until", "view", "Confirm"],
    ["key", "down"],
    ["key", "start"],
    ["until", "view", "Home"],
    act("shows", "none"),
  ],
  { records: 0, advanced: 0, weights: unchanged, missing: "all" }
);

const late = live(
  "live-late",
  "A phone that has not seen most sets taps Finish after Save on the watch: the next launch says so",
  small,
  [
    lifter("start"),
    lifter("log", 2),
    shows,
    act("sync"),
    act("offline"),
    lifter("log", "all"),
    lifter("save"),
    ...uploaded,
    act("finish"),
    act("online"),
    ["die"],
    ["until", "view", "Home"],
    missing("5 sets missing in Liftosaur"),
  ],
  {
    records: 1,
    advanced: 1,
    weights: progressed,
    missing: [{ exercise: 0, set: 1 }, { exercise: 1, set: 0 }, { exercise: 1, set: 1 }, { exercise: 2, set: 0 }, { exercise: 2, set: 1 }],
  }
);

const joinSave = live(
  "live-join-save",
  "Started on the phone, the watch without a connection until Save: the upload joins",
  small,
  [
    act("start"),
    act("tick", 0, 0),
    act("gone", "all"),
    lifter("start"),
    // Long enough for the link to try.
    moment,
    lifter("log", "all"),
    lifter("save"),
    ["until", "queue", 1],
    ["until", "idle", 30000],
    act("back"),
    ...uploaded,
  ],
  { ...once, weights: progressed, requests: { "GET /workout/current": 1 } }
);

export const endingScenarios = [finished, deleted, late, joinSave];
