// The watch's saved workouts, sent once more into a fresh world over a perfect connection, to hold
// the real world against ("expect.replay" in bench/README.md). Comparing is the judge's part.
import type { State } from "./judge";
import { parse, sessionsDumped } from "./lines";
import type { LogEntry } from "./recording";
import type { World } from "./world";

export type Snapshot = { text: string; next: State["next"]; records: State["records"] };
export type Replay = { workouts: number; problems: string[]; real: Snapshot; fresh: Snapshot };

const loaded = (weight: unknown) => typeof weight === "string" && parseFloat(weight) !== 0;

// What NextSet sends for a set it logged (UploadLogic.mappedCompleted), from the set of the live
// workout and the values of the watch.
export function completion(plan: any, set: any, userVars?: object) {
  const timed = set.sec != null;
  const completed: any = timed
    ? { reps: plan.reps ?? plan.minReps, weight: loaded(plan.weight) ? plan.weight : "0kg", setTimer: set.sec }
    : { reps: set.reps, weight: set.weight ?? plan.weight ?? "0kg" };
  if (plan.isUnilateral) {
    if (timed) {
      completed.setTimerLeft = set.secLeft ?? set.sec;
    } else {
      completed.repsLeft = set.repsLeft ?? set.reps;
    }
  }
  if (plan.logRpe) {
    completed.rpe = set.rpe ?? plan.rpe ?? 8;
  }
  if (userVars) {
    completed.userVars = userVars;
  }
  return completed;
}

// The prompted variables the watch sent, by workout (its start time) and exercise.
function variables(log: LogEntry[]): Map<string, object> {
  const found = new Map<string, object>();
  let start = 0;
  for (const { path, body } of log) {
    if (!body) {
      continue;
    }
    const sent = JSON.parse(body);
    if (path.endsWith("/workout/start")) {
      start = sent.startTime;
    } else if (path.endsWith("/workout/sets")) {
      for (const set of sent.sets) {
        if (set.completed?.userVars) {
          found.set(start + "|" + set.entryId, set.completed.userVars);
        }
      }
    }
  }
  return found;
}

export async function snapshot(world: World): Promise<Snapshot> {
  const state = await world.state();
  const text = (await world.must("GET", "/programs/" + world.programId)).text;
  return { text, next: state.next, records: state.records };
}

export async function replay(output: string, log: LogEntry[], real: World, fresh: World): Promise<Replay> {
  const problems: string[] = [];
  const userVars = variables(log);
  const workouts = [...sessionsDumped(parse(output).events).values()]
    .filter((d) => d.session.where === "history" && d.sets.some((s) => s.done))
    .sort((a, b) => a.session.endTime - b.session.endTime);
  for (const { session, sets } of workouts) {
    const startTime = session.startTime * 1000;
    const endTime = session.endTime * 1000;
    const day = { programId: fresh.programId, week: session.week, dayInWeek: session.day };
    const started = await fresh.api("POST", "/workout/start", { ...day, startTime });
    if (started.status !== 200) {
      problems.push(`start of ${session.week}/${session.day}: ${started.code}`);
      continue;
    }
    const writes: object[] = [];
    let appended = 0;
    for (const set of sets.filter((s) => s.done)) {
      // "e2" is the second exercise of the day.
      const position = /^e(\d+)$/.exec(set.entry);
      const entry = started.workout.entries.find((e: any, i: number) =>
        position ? i === Number(position[1]) - 1 : e.entryId === set.entry
      );
      const warmup = !!set.warmup;
      const index = warmup ? set.slot - 100 : set.slot;
      const list = warmup ? entry?.warmupSets : entry?.sets;
      const plan = list?.[index] ?? (warmup ? undefined : list?.at(-1));
      if (!plan) {
        problems.push(`${session.week}/${session.day} has no place for ${set.entry} slot ${set.slot}`);
        continue;
      }
      // Liftosaur's entry id is the one of the real world: same program, same ids.
      const completed = completion(plan, set, warmup ? undefined : userVars.get(startTime + "|" + entry.entryId));
      const added = !list[index];
      const setId = added ? "repla" + "abcdefghijklmnopqrstuvwxyz"[appended++] : plan.setId;
      writes.push({ entryId: entry.entryId, setId, completed, ...(added ? { append: true } : {}) });
    }
    const written = await fresh.api("POST", "/workout/sets", { sets: writes });
    const finished = await fresh.api("POST", "/workout/finish", { startTime, endTime, intervals: [[startTime, endTime]] });
    if (written.status !== 200 || finished.status !== 200) {
      problems.push(`${session.week}/${session.day}: ${written.code ?? finished.code}`);
    }
  }
  return { workouts: workouts.length, problems, real: await snapshot(real), fresh: await snapshot(fresh) };
}
