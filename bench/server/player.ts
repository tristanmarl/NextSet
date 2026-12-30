// A made-up NextSet that plays a random run over the control requests: what the app does with the
// lifter's steps, roughly, and the upload's requests with a plain retry. No crashes. It shows that
// the runs and the judge hold together without the simulator.
import { NOWEIGHT } from "./random";
import { completion } from "./replay";

type Set = { slot: number; warmup: boolean; plan: any; reps: number; load: number | null; done: any };
type Exercise = { entry: string; entryId: string; name: string; sets: Set[] };
type Session = { id: string; week: number; day: number; startTime: number; endTime?: number; exercises: Exercise[]; selected: number };

const line = (name: string, data: object = {}) => `@${name} ${JSON.stringify(data)}`;
const retryable = (code: number) => code === 429 || code >= 500 || code === -300 || code === -104;
const timed = (plan: any) => plan.setTimer != null && (plan.reps ?? 1) <= 1;

export async function play(base: string, name: string): Promise<{ ok: boolean; checks: any[] }> {
  const control = async (method: string, route: string, body?: unknown): Promise<any> => {
    const text = typeof body === "string" ? body : body && JSON.stringify(body);
    const reply: any = await (await fetch(base + "/_bench" + route, { method, body: text })).json();
    if (reply.ok === false && reply.error) {
      throw new Error(`${route}: ${reply.error}`);
    }
    return reply;
  };
  await control("POST", "/scenario", { name });
  const script = await control("GET", "/script");

  // One attempt; code 200 and data, or the HTTP status or Connect IQ code.
  async function once(method: string, route: string, body?: unknown): Promise<{ code: number; data?: any }> {
    const reply = await fetch(base + "/api/v1" + route, {
      method,
      headers: {
        Authorization: "Bearer " + script.key,
        "X-Liftosaur-Client": "nextset-watch/smoke",
        ...(body ? { "Content-Type": "application/json", "X-Liftosaur-Device-Id": "smoke" } : {}),
      },
      body: body ? JSON.stringify(body) : undefined,
    });
    const parsed: any = await reply.json();
    const code = parsed._benchCode ?? reply.status;
    return { code, data: parsed.data, ...(code === 404 ? { data: parsed.error } : {}) };
  }
  async function request(method: string, route: string, body?: unknown) {
    let reply = await once(method, route, body);
    for (let attempt = 0; attempt < 20 && retryable(reply.code); attempt++) {
      reply = await once(method, route, body);
    }
    return reply;
  }

  const out: string[] = [line("launch", { run: script.run, step: 0 })];
  let programId = "";
  let week = 0;
  let plan = new Map<number, any[]>();
  let active: Session | null = null;
  const history: Session[] = [];
  const queue: Session[] = [];
  let made = 0;
  let appended = 0;
  const base0 = Math.floor(Date.now() / 1000) - 3000;

  async function sync() {
    const next = await request("GET", "/workout/next");
    if (next.code !== 200) {
      return;
    }
    const found = new Map<number, any[]>();
    const workout = next.data.workout;
    for (let day = 1; ; day++) {
      const reply = await request("GET", `/workout/next?programId=${workout.programId}&week=${workout.dayData.week}&dayInWeek=${day}`);
      if (reply.code === 404) {
        break;
      }
      if (reply.code !== 200) {
        return;
      }
      found.set(day, reply.data.workout.entries);
    }
    programId = workout.programId;
    week = workout.dayData.week;
    plan = found;
  }

  function start(day: number) {
    const entries = plan.get(day);
    if (active || !entries || queue.length >= 4) {
      return;
    }
    const exercises = entries.map((e: any, i: number) => {
      const set = (p: any, index: number, warmup: boolean): Set => {
        const load = p.weight ? parseFloat(p.weight) : 0;
        const asked = e.sets.every((s: any) => s.weight == null) && NOWEIGHT.startsWith(e.name);
        return { slot: warmup ? 100 + index : index, warmup, plan: p, reps: p.reps ?? p.minReps ?? 1, load: !timed(p) && (load || asked) ? load : null, done: null };
      };
      const sets = [...e.warmupSets.map((p: any, n: number) => set(p, n, true)), ...e.sets.map((p: any, n: number) => set(p, n, false))];
      return { entry: "e" + (i + 1), entryId: e.entryId, name: e.name, sets };
    });
    made++;
    active = { id: "s" + made, week, day, startTime: base0 + made * 200, exercises, selected: 0 };
  }

  const unit = () => [...plan.values()].flat().some((e: any) => e.sets.some((s: any) => String(s.weight).endsWith("lb"))) ? "lb" : "kg";
  const values = (s: Set) => ({ entry: "", slot: s.slot, warmup: s.warmup, ...s.done });
  const current = () => active?.exercises[active.selected];
  const open = (e: Exercise) => e.sets.find((s) => !s.done);
  const lastLogged = () => [...(current()?.sets ?? [])].reverse().find((s) => !s.warmup && s.done);
  const told = (what: string, exercise: Exercise, set: Set) => {
    out.push(line("press", { key: "start", view: "Exercise" }));
    out.push(line(what, { ...values(set), session: active!.id, entry: exercise.entry }));
    out.push(line("commit", { domain: "active" }));
  };

  function log(): boolean {
    if (!active) {
      return false;
    }
    let exercise = current()!;
    if (!open(exercise)) {
      const next = active.exercises.findIndex((e) => open(e));
      if (next < 0) {
        return false;
      }
      active.selected = next;
      exercise = current()!;
    }
    const set = open(exercise)!;
    const hold = timed(set.plan);
    const uni = !!set.plan.isUnilateral;
    set.done = {
      reps: hold ? null : set.reps,
      repsLeft: !hold && uni ? set.reps : null,
      weight: set.load == null ? null : set.load + unit(),
      sec: hold ? 2 : null,
      secLeft: hold && uni ? 2 : null,
      rpe: set.plan.logRpe ? (set.plan.rpe ?? 8) : null,
    };
    told("logged", exercise, set);
    return true;
  }

  // The weight of a set and of the open working sets after it.
  function weigh(exercise: Exercise, set: Set, steps: number) {
    if (set.load == null) {
      return;
    }
    set.load = Math.max(0, set.load + steps * (unit() === "kg" ? 2.5 : 5));
    for (const other of exercise.sets) {
      if (!set.warmup && !other.warmup && !other.done && other.slot > set.slot) {
        other.load = set.load;
      }
    }
  }

  function lifter(what: string, a?: any, b?: any) {
    const exercise = current();
    if (what === "start") {
      start(a);
    } else if (what === "log") {
      for (let n = 0; (a === "all" || n < a) && log(); n++) {}
    } else if (what === "save" && active?.exercises.some((e) => e.sets.some((s) => s.done))) {
      active!.endTime = active!.startTime + 100;
      history.push(active!);
      history.splice(0, history.length - 4);
      queue.push(active!);
      active = null;
    } else if (what === "discard") {
      if (active) {
        out.push(line("discarded", { session: active.id }));
      }
      active = null;
    } else if (!active || !exercise) {
      return;
    } else if (what === "open" && a < active.exercises.length) {
      active.selected = a;
    } else if (what === "weight" && open(exercise)) {
      weigh(exercise, open(exercise)!, a);
    } else if (what === "correct" && lastLogged() && lastLogged()!.done.sec == null) {
      const set = lastLogged()!;
      set.reps = Math.max(1, set.reps + a);
      weigh(exercise, set, b ?? 0);
      set.done = { ...set.done, reps: set.reps, repsLeft: set.plan.isUnilateral ? set.reps : null, weight: set.load == null ? null : set.load + unit() };
      told("corrected", exercise, set);
    } else if (what === "delete" && lastLogged()) {
      const set = lastLogged()!;
      told("deleted", exercise, set);
      set.done = null;
    } else if (what === "add") {
      const working = exercise.sets.filter((s) => !s.warmup);
      const total = active.exercises.flatMap((e) => e.sets).filter((s) => !s.warmup).length;
      if (working.length < 10 && total < 60) {
        exercise.sets.push({ ...working.at(-1)!, slot: working.length, done: null });
      }
    }
  }

  // The requests of an upload (source/LiftosaurSync.mc). False: it waits.
  async function upload(session: Session): Promise<boolean> {
    const startTime = session.startTime * 1000;
    const endTime = session.endTime! * 1000;
    const day = { programId, week: session.week, dayInWeek: session.day };
    const preview = await request("GET", `/workout/next?programId=${programId}&week=${session.week}&dayInWeek=${session.day}`);
    const recorded = await request("GET", `/history?limit=3&cursor=${endTime + 1}`);
    if (preview.code !== 200 || recorded.code !== 200) {
      return false;
    }
    const started = await request("POST", "/workout/start", { ...day, startTime });
    if (started.code !== 200) {
      return false;
    }
    const writes: object[] = [];
    for (const exercise of session.exercises) {
      const entry = started.data.workout.entries.find((e: any) => e.entryId === exercise.entryId);
      const userVars = entry.promptedVars?.length
        ? Object.fromEntries(entry.promptedVars.map((v: any) => [v.name, v.value]))
        : undefined;
      for (const set of exercise.sets.filter((s) => s.done)) {
        const list = set.warmup ? entry.warmupSets : entry.sets;
        const index = set.warmup ? set.slot - 100 : set.slot;
        const planned = list[index];
        const completed = completion(planned ?? list.at(-1), set.done, set.warmup ? undefined : userVars);
        const setId = planned?.setId ?? "added" + "abcdefghijklmnopqrstuvwxyz"[appended++ % 26];
        writes.push({ entryId: entry.entryId, setId, completed, ...(planned ? {} : { append: true }) });
      }
    }
    // Too large a reply still means it was done.
    const done = (code: number) => code === 200 || code === -402 || code === -403;
    const written = await request("POST", "/workout/sets", { sets: writes });
    if (!done(written.code)) {
      return false;
    }
    const finished = await request("POST", "/workout/finish", { startTime, endTime, intervals: [[startTime, endTime]] });
    return done(finished.code);
  }
  async function send() {
    while (queue.length && (await upload(queue[0]))) {
      queue.shift();
    }
  }

  for (const [i, step] of script.steps.entries()) {
    out.push(line("step", { i, step }));
    const [kind, ...args] = step;
    if (kind === "item" || (kind === "maybe" && args[0] === "sync")) {
      await sync();
    } else if (args[0] === "upload") {
      await send();
    } else if (kind === "maybe" || kind === "lifter") {
      lifter(args[0], args[1], args[2]);
      if (args[0] === "save") {
        await send();
      }
    } else if (kind === "do") {
      await control("POST", "/do", { run: script.run, step: i, do: args });
      if (args[0] === "back") {
        await send();
      }
    }
  }

  const dump = (session: Session, where: string) => {
    out.push(line("session", { where, id: session.id, programId, week: session.week, day: session.day, startTime: session.startTime, endTime: session.endTime ?? null }));
    for (const exercise of session.exercises) {
      for (const set of exercise.sets) {
        out.push(line("set", { ...values(set), session: session.id, entry: exercise.entry, name: exercise.name, done: !!set.done }));
      }
    }
  };
  if (active) {
    dump(active, "active");
  }
  history.forEach((s) => dump(s, "history"));
  queue.forEach((s) => out.push(line("queue", { id: s.id })));
  out.push(line("state", { view: "Home" }), line("done"));
  return control("POST", "/judge", out.join("\n"));
}
