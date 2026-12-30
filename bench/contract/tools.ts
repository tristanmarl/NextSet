import { createWorld, type World } from "../server/world";

export function check(ok: unknown, what: string): void {
  if (!ok) {
    throw new Error(what);
  }
}

export function same(actual: unknown, expected: unknown, what: string): void {
  check(JSON.stringify(actual) === JSON.stringify(expected), `${what}: ${JSON.stringify(actual)}, not ${JSON.stringify(expected)}`);
}

// Program "small", day 1: squat (1 warmup, 2 sets at 60kg), bench press (2 sets at 40kg), chin up.
export const world = () => createWorld({ program: "small", unit: "kg" });

// A watch that has started day 1, ten minutes ago.
export async function watch(w: World, programId = w.programId, startTime = Date.now() - 600_000) {
  const day = { programId, week: 1, dayInWeek: 1 };
  const reply = await w.api("POST", "/workout/start", { ...day, startTime });
  check(reply.status === 200, "start: " + reply.body.slice(0, 200));
  const entries: any[] = reply.workout.entries;
  const id = (e: number, s: number): string => entries[e].sets[s].setId;
  const current = async (): Promise<any> => (await w.api("GET", "/workout/current")).workout;
  const post = (sets: object[]) => w.api("POST", "/workout/sets", { sets });
  // All working sets of an exercise as planned (or with "completed").
  const log = async (e: number, completed?: object) => {
    for (const set of entries[e].sets) {
      const reply = await post([{ setId: set.setId, completed: completed ?? { reps: set.reps, weight: set.weight ?? "0kg" } }]);
      check(reply.status === 200, "set: " + reply.body.slice(0, 200));
    }
  };
  const finish = (body: object = {}) => w.api("POST", "/workout/finish", { startTime, endTime: startTime + 500_000, ...body });
  return { day, startTime, entries, id, current, post, log, finish };
}

// What the program says day 1 weighs now.
export async function weights(w: World): Promise<string[]> {
  const reply = await w.api("GET", `/workout/next?programId=${w.programId}&week=1&dayInWeek=1`);
  return reply.workout.entries.map((e: any) => e.sets[0].weight);
}

export async function program(w: World, name: string, day: string): Promise<string> {
  return (await w.must("POST", "/programs", { name, text: "# Week 1\n## Day 1\n" + day })).id;
}

export const ids = (workout: any, e: number): string[] => workout.entries[e].sets.map((s: any) => s.setId);
export const done = (workout: any, e: number): boolean[] => workout.entries[e].sets.map((s: any) => s.completed != null);
export const records = async (w: World) => (await w.state()).records;
// Completed working sets per exercise of the newest record.
export async function recorded(w: World): Promise<number[]> {
  const [record] = await records(w);
  return record.entries.map((e) => e.sets.filter((s) => s.done).length);
}
