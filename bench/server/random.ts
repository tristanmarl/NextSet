// Pure: a seed makes a program, the steps and the faults of a run ("Random runs" in
// bench/README.md). The same seed gives the same run.
import { sync } from "../scenarios/steps";
import type { Scenario, Step } from "../scenarios/types";
import type { Unit } from "./programs";

export type RandomScenario = Scenario & {
  world: { program: "random"; unit: Unit; text: string };
  // Indices of the steps that can be left out.
  optional: number[];
};

// mulberry32
function generator(seed: number) {
  let a = seed >>> 0;
  const next = () => {
    a = (a + 0x6d2b79f5) >>> 0;
    let t = Math.imul(a ^ (a >>> 15), 1 | a);
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
  const int = (from: number, to: number) => from + Math.floor(next() * (to - from + 1));
  const pick = <T>(list: T[]): T => list[int(0, list.length - 1)];
  const chance = (p: number) => next() < p;
  // An element out of the list.
  const draw = <T>(list: T[]): T => list.splice(int(0, list.length - 1), 1)[0];
  return { int, pick, chance, draw };
}
type Random = ReturnType<typeof generator>;

// Equipment and no weight in the plan: the watch asks.
export const NOWEIGHT = "Triceps Dip, Leverage Machine";

const names = () => ({
  weighted: [
    "Squat", "Bench Press", "Deadlift", "Overhead Press", "Bent Over Row", "Lat Pulldown", "Leg Press",
    "Triceps Pushdown", "Lying Leg Curl", "Standing Calf Raise", "Incline Bench Press", "Front Squat",
    "Romanian Deadlift", "Hip Thrust", "Seated Row", "Shrug", "Good Morning", "Hack Squat",
  ],
  bodyweight: ["Chin Up", "Pull Up", "Push Up", "Sit Up", "Crunch"],
  hold: ["Plank", "Glute Bridge"],
  oneSided: ["Bulgarian Split Squat"],
  noWeight: [NOWEIGHT],
});

// One line of a program, with a name no other line has yet.
function exercise(r: Random, pool: ReturnType<typeof names>, unit: Unit): string {
  const kind = r.pick([
    ...Array(10).fill("weighted"), "bodyweight", "bodyweight", "hold", "hold", "oneSided", "noWeight",
  ] as (keyof ReturnType<typeof names>)[]);
  const list = pool[kind].length ? pool[kind] : pool.weighted;
  const real = pool[kind].length ? kind : "weighted";
  const name = r.draw(list);
  const sets = r.int(1, 4);
  const reps = r.int(5, 8);
  const weight =
    unit === "kg"
      ? r.pick([20, 40, 60, 80, 100, 41.25, 62.5]) + "kg"
      : r.pick([45, 95, 135, 185, 225, 97.5, 22.5]) + "lb";
  const step = unit === "kg" ? "2.5kg" : "5lb";
  if (real === "bodyweight") {
    return `${name} / ${sets}x${reps} / ${r.chance(0.5) ? "0" + unit : ""} / warmup: none`.replace(" /  /", " /");
  }
  if (real === "noWeight") {
    return `${name} / ${sets}x${reps} / warmup: none`;
  }
  if (real === "hold") {
    return `${name} / ${sets}x1 / ${name === "Plank" ? "0" + unit : weight} 2s|0s / warmup: none`;
  }
  if (real === "oneSided") {
    return `${name} / ${sets}x${reps} / ${weight}${r.chance(0.3) ? " 2s|0s" : ""} / warmup: none`.replace(
      new RegExp(`x${reps}( .* 2s)`),
      "x1$1"
    );
  }
  const scheme = r.pick([
    `${sets}x${reps}`,
    `${sets}x${reps}`,
    `${sets}x${reps}, 1x${reps}+`,
    `${sets}x${reps} @8+`,
  ]);
  const emom = r.chance(0.08);
  const parts = [`${scheme}`, weight + (emom ? " 2s|0s" : "")];
  const warmup = r.pick(["none", "none", "1x5 50%", "1x5 50%, 1x3 75%"]);
  parts.push("warmup: " + warmup);
  const progress = r.pick([
    "",
    `lp(${step})`,
    `dp(${step}, 5, 8)`,
    `custom() {~ if (completedReps >= reps) { weights += ${step} } ~}`,
    "custom(target+: 5) {~ state.target = state.target ~}",
  ]);
  if (progress) {
    parts.push("progress: " + progress);
  }
  return `${name} / ${parts.join(" / ")}`;
}

// One exercise on a second day too, with the same progression: then what Liftosaur makes of the
// program depends on the order of the uploads.
function repeat(r: Random, days: string[][]): void {
  const lines = days.flatMap((day, d) => day.filter((line) => line.includes("progress:")).map((line) => ({ line, d })));
  if (!lines.length) {
    return;
  }
  const { line, d } = r.pick(lines);
  const other = days[r.pick([0, 1, 2, 3].filter((i) => i !== d))];
  const copy = line.replace(" / superset: A", "");
  // In the place of one that is in no rotation, if the day is full.
  if (other.length < 4) {
    other.push(copy);
  } else {
    const free = other.findIndex((l) => !l.includes("superset"));
    other[free] = copy;
  }
}

// Four days, so that every workout of a run gets its own, in two weeks alike.
function program(r: Random, unit: Unit): { text: string; exercises: number[] } {
  const pool = names();
  const days = [1, 2, 3, 4].map(() => {
    const lines = Array.from({ length: r.pick([1, 2, 2, 3, 3, 4]) }, () => exercise(r, pool, unit));
    // Two weighted neighbours in rotation.
    if (lines.length > 1 && r.chance(0.25)) {
      for (const i of [0, 1]) {
        lines[i] += " / superset: A";
      }
    }
    return lines;
  });
  if (r.chance(0.33)) {
    repeat(r, days);
  }
  const week = days.map((lines, i) => `## Day ${i + 1}\n${lines.join("\n")}`).join("\n\n");
  return { text: `# Week 1\n${week}\n\n# Week 2\n${week}`, exercises: days.map((d) => d.length) };
}

// What may happen between two things the lifter does.
function noise(r: Random): Step[] {
  const what = r.int(1, 100);
  if (what <= 30) {
    const request = r.pick([
      "GET /workout/next", "GET /history", "POST /workout/start", "POST /workout/sets", "POST /workout/finish",
    ]);
    // Only what NextSet retries by itself (LiftosaurLogic.retryable) or counts as done.
    const kinds = ["lost", "noreply", "nophone", "429", "500", "slow 3000"];
    if (request === "POST /workout/sets" || request === "POST /workout/finish") {
      kinds.push("toobig", "nomemory");
    }
    return [["do", "fault", request, r.pick(kinds), r.pick([1, 1, 2])]];
  }
  if (what <= 40) {
    return [["do", "gone", r.pick([1, 3, "all"])]];
  }
  if (what <= 48) {
    return [["do", "back"]];
  }
  if (what <= 70) {
    return [["crash", r.pick(["stored", "asked", "answered"]), r.int(1, 15)]];
  }
  if (what <= 80) {
    return [["die"]];
  }
  if (what <= 83) {
    return [["quit"]];
  }
  if (what <= 91) {
    return [["maybe", "sync"]];
  }
  return [["do", "sync"]];
}

// What the phone's user does to the open workout. Only what leaves no doubt about the result: no
// un-tick (a set the watch logged is sent again within 60 s), no removed set or exercise that is
// done, never the last exercise, stay below 12 exercises, nothing that changes what the watch has
// not logged yet in a way only it can see (targets, typed values).
const extraExercises: [string, string][] = [
  ["legPress", "leverageMachine"],
  ["chestPress", "leverageMachine"],
  ["bicepCurl", "dumbbell"],
  ["squat", "barbell"],
];

function phoneChange(r: Random): unknown[] {
  const what = r.pick([
    "tick", "tick", "correct", "correct", "addset", "addwarmup", "delset",
    "addopenexercise", "delopenexercise", "move",
  ]);
  const e = r.int(0, 2);
  const s = r.int(0, 2);
  if (what === "correct") {
    return [what, e, s, r.int(3, 10), 5 * r.int(2, 30)];
  }
  if (what === "addopenexercise") {
    return [what, ...r.pick(extraExercises)];
  }
  if (what === "delopenexercise") {
    return [what, e];
  }
  if (what === "move") {
    return [what, e, (e + r.int(1, 2)) % 3];
  }
  return what === "addset" || what === "addwarmup" ? [what, e] : [what === "delset" ? "delopen" : what, e, s];
}

// The run of the seed with the watch taking over what the phone changes: its steps without crashes
// and restarts (a crash in a live step ends the live workout), with phone changes between them, and
// no added set (one not logged yet is never sent, so the two sides could not be compared). The
// phone changes come from a generator of their own: the seed's other runs stay as they are.
function withPhone(base: RandomScenario, seed: number): RandomScenario {
  const r = generator(seed ^ 0x5eed);
  const both: Step[] = [["do", "back"], ["do", "agrees"]];
  const head = base.steps.slice(0, sync.length);
  const end = base.steps.slice(-4);
  const between = base.steps
    .slice(sync.length, -4)
    .filter(([name, what]) => !["crash", "die", "quit"].includes(name) && !(name === "maybe" && what === "add"));
  const steps: Step[] = [];
  const optional: number[] = [];
  const push = (step: Step, can: boolean) => {
    if (can) {
      optional.push(head.length + steps.length);
    }
    steps.push(step);
  };
  for (const step of between) {
    // Before the save: the watch has everything by then.
    if (step[0] === "maybe" && step[1] === "save") {
      both.forEach((s) => push(s, true));
    }
    push(step, true);
    if (step[0] === "maybe" && step[1] === "log" && r.chance(0.4)) {
      // Both sides agree before and after, else whose change counts would be open.
      both.forEach((s) => push(s, true));
      push(["do", "maybe", ...phoneChange(r)], true);
      both.forEach((s) => push(s, true));
    }
  }
  both.forEach((s) => push(s, true));
  return {
    ...base,
    name: base.name + "-sync",
    prefs: { liveSync: 2 },
    steps: [...head, ...steps, ...end],
    optional,
    expect: { live: true, receive: true, saved: true },
  };
}

export function randomScenario(seed: number, phone = false): RandomScenario {
  const r = generator(seed);
  const unit: Unit = r.chance(0.3) ? "lb" : "kg";
  const { text, exercises } = program(r, unit);
  const count = r.pick([1, 1, 1, 1, 2, 2, 2, 3, 3, 4]);
  const free = [1, 2, 3, 4];
  const lifter: Step[] = [];
  const maybe = (...what: unknown[]) => lifter.push(["maybe", ...what]);
  for (let i = 0; i < count; i++) {
    const day = r.draw(free);
    const last = i === count - 1;
    maybe("start", day);
    maybe("log", r.int(1, 3));
    for (let n = r.int(0, 3); n > 0; n--) {
      const action = r.pick(["log", "open", "weight", "correct", "delete", "add"]);
      if (action === "log") {
        maybe("log", r.int(1, 3));
      } else if (action === "open") {
        maybe("open", r.int(0, exercises[day - 1] - 1));
      } else if (action === "weight") {
        maybe("weight", r.pick([-2, -1, 1, 2]));
      } else if (action === "correct") {
        maybe("correct", r.pick([-1, 1]), ...(r.chance(0.5) ? [r.pick([-1, 1, 2])] : []));
      } else {
        maybe(action);
      }
    }
    // The last workout is logged and saved, so that every run has something to check.
    if (last || r.chance(0.6)) {
      maybe("log", "all");
    }
    maybe(!last && r.chance(0.15) ? "discard" : "save");
  }
  const between = lifter.flatMap((step) => [...(r.chance(0.25) ? noise(r) : []), step]);
  const end: Step[] = [["do", "back"], ["crash"], ["maybe", "save"], ["lifter", "upload"]];
  const scenario: RandomScenario = {
    name: "random-" + seed,
    about: "A random run",
    recording: false,
    world: { program: "random", unit, text },
    steps: [...sync, ...between, ...end],
    optional: between.map((_, i) => sync.length + i),
    expect: { replay: true },
  };
  return phone ? withPhone(scenario, seed) : scenario;
}
