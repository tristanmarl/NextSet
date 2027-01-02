// Pure: compares what the app says (the line protocol of bench/README.md) with what Liftosaur has.
// Checks 1 to 7 (8: live scenarios, 9: the watch takes over from the phone) of "What the judge checks after every run" in docs/LIVE_WORKOUT_PLAN.md.
import { parse, sessionsDumped, type Event } from "./lines";
import { compareRecording, record, type LogEntry, type Request } from "./recording";
import type { Replay, Snapshot } from "./replay";

export type { LogEntry };

export type Weight = { value: number; unit: string };
export type LiftSet = {
  id?: string;
  done: boolean;
  reps: number | null;
  repsLeft: number | null;
  weight: Weight | null;
  sec: number | null;
  secLeft: number | null;
  rpe?: number | null;
};
export type PlanDay = {
  week: number;
  day: number;
  entries: { entryId: string; name: string; sets: number; warmups: number }[];
};
type SetId = { week: number; day: number; entryId: string; warmup: boolean; index: number };
// A set the phone's user ticked or corrected, or (gone) un-ticked or removed. "step": the robot's
// step during which it happened.
export type PhoneSet = SetId & { id?: string; step?: number; gone: boolean; set: LiftSet };
// Values typed into an open set.
export type PhoneTyped = SetId & { id: string; step?: number; reps: number | null; weight: Weight | null };
// An exercise removed on the phone (and synced to Liftosaur).
export type PhoneRemoved = { week: number; day: number; entryId: string; step?: number };
export type State = {
  programId: string;
  start: { week: number; day: number };
  next: { week: number; day: number };
  plans: PlanDay[];
  open: boolean;
  records: {
    id: number;
    week: number;
    day: number;
    notes?: string;
    entries: { entryId: string; warmups: LiftSet[]; sets: LiftSet[] }[];
  }[];
  phoneSets: PhoneSet[];
  phoneTyped?: PhoneTyped[];
  phoneRemoved?: PhoneRemoved[];
  phoneNote?: string;
  // First working set of each exercise of the start day, as the program says it now.
  weights: (string | null)[];
};
export type Expect = {
  records?: number;
  advanced?: number;
  // Instead of records, advanced and weights: as if the saved workouts had been sent with nothing
  // going wrong. Unused faults and unreached crashes do not count then.
  replay?: true;
  open?: boolean;
  // A live workout: check 8, and in check 5 no request during the workout near an alert.
  live?: true;
  // The watch takes over what the phone changes (setting "liveSync" 2): checks 1 to 3 hold the last
  // word on a set, the watch's or the phone's, against both sides, and check 9 says when it may come.
  receive?: true;
  // Instead of records and advanced, for random runs with a phone: one workout in Liftosaur per
  // workout the watch saved. What the program makes of the phone's changes nobody can tell before.
  saved?: true;
  // An older upload may still be going during the workout: it is not live work and may meet an alert.
  uploadsMeanwhile?: true;
  // State.weights afterwards: shows a progression that ran twice or not at all.
  weights?: (string | null)[];
  // Uploads still waiting at the end, 0 unless said otherwise.
  waiting?: number;
  // A crash sweep: some crashes must happen and at least one must not be reached.
  sweep?: true;
  // At least so many requests, by "METHOD /path" without /api/v1 and query.
  requests?: Record<string, number>;
  // Sets that are not in Liftosaur on purpose, by the exercise's position in the day's plan.
  missing?: "all" | { exercise: number; set: number; warmup?: boolean }[];
};
export type Check = { id: string; ok: boolean; text: string };
export type Verdict = { ok: boolean; checks: Check[] };

type Values = Omit<LiftSet, "done">;
type WatchSet = SetId & { sid?: string; session: string; values: Values };

// The real world against the one of the replay.
function against(replay: Replay | undefined): string[] {
  if (!replay || replay.workouts === 0) {
    return ["no saved workout to replay: nothing to check"];
  }
  const { real, fresh } = replay;
  const problems = [...replay.problems];
  if (real.records.length !== fresh.records.length) {
    problems.push(`${real.records.length} workouts in Liftosaur, ${fresh.records.length} with nothing going wrong`);
  }
  const done = (set: LiftSet) =>
    set.done
      ? [set.reps, set.repsLeft, set.weight?.value || 0, set.weight?.value ? set.weight.unit : "", set.sec, set.secLeft, set.rpe ?? null].join()
      : "open";
  const sets = (record: Snapshot["records"][number]) =>
    JSON.stringify([record.week, record.day, record.entries.map((e) => [e.entryId, e.warmups.map(done), e.sets.map(done)])]);
  for (const record of real.records) {
    const other = fresh.records.find((r) => r.id === record.id);
    if (!other) {
      problems.push(`the workout ${record.week}/${record.day} is not one the watch saved`);
    } else if (sets(record) !== sets(other)) {
      problems.push(`workout ${record.week}/${record.day}: ${sets(record)}, not ${sets(other)}`.slice(0, 300));
    }
  }
  if (real.next.week !== fresh.next.week || real.next.day !== fresh.next.day) {
    problems.push(`the next day is ${real.next.week}/${real.next.day}, not ${fresh.next.week}/${fresh.next.day}`);
  }
  if (real.text !== fresh.text) {
    const lines = fresh.text.split("\n");
    const i = real.text.split("\n").findIndex((line, n) => line !== lines[n]);
    problems.push(`the program differs: ${real.text.split("\n")[i]}, not ${lines[i]}`);
  }
  return problems;
}

// "60kg" -> 60 kg. NextSet stores assistance as a negative weight, Liftosaur as a positive one.
function weight(text: unknown): Weight | null {
  const match = typeof text === "string" ? text.match(/^(-?[\d.]+)(kg|lb)$/) : null;
  return match ? { value: Math.abs(Number(match[1])), unit: match[2] } : null;
}

const values = (d: any): Values => ({
  reps: d.reps ?? null,
  repsLeft: d.repsLeft ?? null,
  weight: weight(d.weight),
  sec: d.sec ?? null,
  secLeft: d.secLeft ?? null,
});

function sameWeight(a: Weight | null, b: Weight | null): boolean {
  const value = a?.value ?? 0;
  return value === (b?.value ?? 0) && (value === 0 || a!.unit === b!.unit);
}

// A hold has a time and no reps. A set timer over several reps (EMOM) is a set of reps: Liftosaur
// keeps the timer's target there, which the watch does not log.
function sameValues(watch: Values, lift: Values): boolean {
  const both = (a: number | null, b: number | null) => a == null || b == null || a === b;
  if (watch.reps == null) {
    return watch.sec === lift.sec && both(watch.secLeft, lift.secLeft);
  }
  return watch.reps === lift.reps && both(watch.repsLeft, lift.repsLeft) && sameWeight(watch.weight, lift.weight);
}

const text = (v: Values) =>
  (v.sec != null ? v.sec + "s" : v.reps + " x") + " " + (v.weight ? v.weight.value + v.weight.unit : "-");
const day = (s: { week: number; day: number }) => `${s.week}/${s.day}`;
const key = (s: SetId) => `${day(s)}|${s.entryId}|${s.warmup ? "warmup" : "set"} ${s.index + 1}`;

export function judge(
  output: string,
  log: LogEntry[],
  state: State,
  expect: Expect,
  unusedFaults: string[] = [],
  // false: the scenario has none on purpose. undefined: the file is missing.
  recording?: Request[] | false,
  replayed?: Replay,
  // One per "shows" step: what was wrong, or null.
  looks: (string | null)[] = []
): Verdict {
  const { events, errors } = parse(output);
  const of = (name: string) => events.filter((e) => e.name === name).map((e) => e.data);

  const sessions = new Map<string, { week: number; day: number; startMs?: number }>();
  for (const s of of("session")) {
    // Seconds or milliseconds.
    const startMs = s.startTime == null ? undefined : s.startTime < 1e11 ? s.startTime * 1000 : s.startTime;
    sessions.set(String(s.id), { week: s.week, day: s.day, startMs });
  }
  // A discarded workout is never dumped: it is the day that was next when the run began.
  const sessionDay = (id: string) => sessions.get(id) ?? state.start;

  // The app names an exercise by Liftosaur's id (d.lift, when the live record knew it), else by
  // its own id ("e2": second of the day's plan) or by Liftosaur's in d.entry.
  function watchSet(d: any, name?: string): WatchSet {
    const where = sessionDay(String(d.session));
    const plan = state.plans.find((p) => p.week === where.week && p.day === where.day);
    const exercises = plan?.entries.filter((e) => e.sets > 0) ?? [];
    const position = /^e(\d+)$/.exec(String(d.entry));
    const named = exercises.filter((e) => e.name === name);
    const entryId =
      typeof d.lift === "string" && d.lift.length > 0
        ? d.lift
        : (
            exercises.find((e) => e.entryId === d.entry) ??
            (position ? exercises[Number(position[1]) - 1] : named.length === 1 ? named[0] : undefined)
          )?.entryId ?? "unknown " + d.entry;
    const warmup = d.warmup === true || d.warmup === 1;
    return {
      session: String(d.session),
      week: where.week,
      day: where.day,
      entryId,
      warmup,
      index: warmup && d.slot >= 100 ? d.slot - 100 : d.slot,
      ...(d.sid == null ? {} : { sid: String(d.sid) }),
      values: values(d),
    };
  }

  // What the watch says it did, in order: the last word on a set counts. "trying": the app ended
  // inside that press, so the set may be either way.
  const logged = new Map<string, WatchSet>();
  const trying = new Set<string>();
  for (const { name, data } of events) {
    if (name !== "logged" && name !== "corrected" && name !== "deleted" && name !== "trying") {
      continue;
    }
    const set = watchSet(data);
    const id = set.session + "|" + key(set);
    if (name === "trying") {
      trying.add(id);
      continue;
    }
    trying.delete(id);
    if (name === "deleted") {
      logged.delete(id);
    } else {
      logged.set(id, set);
    }
  }
  const dumped = [...sessionsDumped(events).values()];
  // The uploads waiting in the last dump.
  let queued = 0;
  let waiting = 0;
  for (const { name } of events) {
    if (name === "queue") {
      queued++;
    } else if (name === "state") {
      waiting = queued;
      queued = 0;
    }
  }
  const saved = dumped
    .filter((d) => d.session.where === "history")
    .flatMap((d) => d.sets.filter((set) => set.done).map((set) => watchSet(set, set.name)));

  const excused = new Set<string>();
  const missing = expect.missing;
  if (Array.isArray(missing)) {
    for (const plan of state.plans) {
      for (const m of missing) {
        const entry = plan.entries[m.exercise];
        if (entry) {
          excused.add(key({ week: plan.week, day: plan.day, entryId: entry.entryId, warmup: !!m.warmup, index: m.set }));
        }
      }
    }
  }
  const phone = new Map(state.phoneSets.map((p) => [key(p), p]));
  // The sets of a workout thrown away must not be in Liftosaur.
  const discarded = new Set(of("discarded").map((d) => String(d.session)));
  const kept = [...logged].filter(([, set]) => !discarded.has(set.session));
  const skipped = (s: SetId) => missing === "all" || excused.has(key(s)) || !!phone.get(key(s))?.gone;

  // The completed sets of one record.
  const lifted = state.records.map((record) => {
    const result = new Map<string, Values>();
    for (const e of record.entries) {
      for (const [warmup, list] of [[true, e.warmups], [false, e.sets]] as const) {
        list.forEach((set, index) => {
          if (set.done) {
            const at = { week: record.week, day: record.day, entryId: e.entryId, warmup, index };
            result.set(key(at), set);
          }
        });
      }
    }
    return { record, sets: result };
  });
  // A session's records: the one with its start time, and any of its day that no session started
  // (the phone's, so that a day recorded twice shows).
  const own = new Set([...sessions.values()].map((s) => s.startMs));
  const recordsOf = (s: WatchSet) =>
    lifted.filter(
      ({ record }) =>
        record.week === s.week &&
        record.day === s.day &&
        (record.id === sessions.get(s.session)?.startMs || !own.has(record.id))
    );

  function compare(set: WatchSet, problems: string[]): void {
    const found = recordsOf(set).filter((r) => r.sets.has(key(set)));
    if (found.length !== 1) {
      problems.push(`${key(set)} is in Liftosaur ${found.length} times`);
      return;
    }
    const corrected = phone.get(key(set));
    const wanted = corrected && !corrected.gone ? corrected.set : set.values;
    const got = found[0].sets.get(key(set))!;
    if (!sameValues(wanted, got)) {
      problems.push(`${key(set)}: ${text(wanted)} expected, Liftosaur has ${text(got)}`);
    }
  }

  const checks: Check[] = [];
  const add = (id: string, problems: string[], fine: string) =>
    checks.push({
      id,
      ok: problems.length === 0,
      text: problems.length === 0 ? fine : problems.slice(0, 6).join("; ") + (problems.length > 6 ? "; ..." : ""),
    });
  const nothingLogged = logged.size + trying.size === 0 ? ["no set was logged: nothing to check"] : [];
  const taken = expect.receive ? takenOver() : undefined;

  // With "receive" a set has one last word, the watch's or the phone's. Sets are told apart by
  // Liftosaur's id, which stays when they move, else by position.
  function takenOver() {
    const idKey = (s: SetId, id: string) => `${day(s)}|${s.entryId}|#${id}`;
    // The id of a position: the first one said, before anything moved.
    const alias = new Map<string, string>();
    const say = (s: SetId, id: unknown) => {
      if (id != null && !alias.has(key(s))) {
        alias.set(key(s), idKey(s, String(id)));
      }
    };
    for (const { name, data } of events) {
      if (name === "sid" || name === "logged" || name === "corrected" || name === "set") {
        say(watchSet(data, data.name), data.sid);
      }
    }
    for (const p of [...state.phoneSets, ...(state.phoneTyped ?? [])]) {
      say(p, p.id);
    }
    const canon = (s: SetId & { sid?: string }) => (s.sid != null ? idKey(s, s.sid) : (alias.get(key(s)) ?? key(s)));
    const phoneKey = (p: SetId & { id?: string }) => (p.id != null ? idKey(p, p.id) : key(p));

    // Where in the output the phone acted: at the robot's step.
    const stepAt = (step?: number) => {
      if (step == null) {
        return -1;
      }
      const at = events.findIndex((e) => e.name === "step" && e.data.i === step);
      return at < 0 ? events.length : at;
    };
    const discards = events.flatMap((e, at) =>
      e.name === "discarded" ? [{ at, day: day(sessionDay(String(e.data.session))) }] : []
    );
    const thrownAway = (p: { week: number; day: number; step?: number }) =>
      discards.some((d) => d.day === day(p) && stepAt(p.step) < d.at);

    // null: the set is not to be done.
    const wanted = new Map<string, { set: SetId; values: Values | null }>();
    const timeline = [
      ...events.map((event, at) => ({ at, event, phone: undefined as PhoneSet | undefined })),
      ...state.phoneSets.filter((p) => !thrownAway(p)).map((p) => ({ at: stepAt(p.step) + 0.5, event: undefined, phone: p })),
    ].sort((a, b) => a.at - b.at);
    for (const { at, event, phone } of timeline) {
      if (phone) {
        wanted.set(phoneKey(phone), { set: phone, values: phone.gone ? null : phone.set });
        continue;
      }
      const { name, data } = event!;
      if ((name !== "logged" && name !== "corrected" && name !== "deleted") || discarded.has(String(data.session))) {
        continue;
      }
      const set = watchSet(data);
      const id = canon(set);
      let now: Values | null = name === "deleted" ? null : set.values;
      if (name === "logged") {
        // The watch leaves out what the lifter did not change: the typed value counts.
        const typed = (state.phoneTyped ?? []).filter((t) => phoneKey(t) === id && stepAt(t.step) < at).at(-1);
        now = { ...now!, ...(typed?.reps != null ? { reps: typed.reps } : {}), ...(typed?.weight ? { weight: typed.weight } : {}) };
      }
      wanted.set(id, { set, values: now });
    }
    const caught = new Set([...trying].map((id) => id.slice(id.indexOf("|") + 1)));

    // Every done set of Liftosaur once, under both its names.
    const done = state.records.flatMap((record) =>
      record.entries.flatMap((e) =>
        ([[true, e.warmups], [false, e.sets]] as const).flatMap(([warmup, list]) =>
          list.flatMap((set, index) => {
            const at = { week: record.week, day: record.day, entryId: e.entryId, warmup, index };
            const names = [key(at), ...(set.id != null ? [idKey(at, set.id)] : [])];
            return set.done ? [{ record, names, pos: key(at), values: set as Values }] : [];
          })
        )
      )
    );
    const found = (s: WatchSet | SetId, name: string) => {
      const records = "session" in s ? recordsOf(s as WatchSet).map((r) => r.record) : state.records;
      return done.filter((d) => records.includes(d.record) && d.names.includes(name));
    };
    const once = (s: WatchSet | SetId, name: string, want: Values, problems: string[]) => {
      const there = found(s, name);
      if (there.length !== 1) {
        problems.push(`${name} is in Liftosaur ${there.length} times`);
      } else if (!sameValues(want, there[0].values)) {
        problems.push(`${name}: ${text(want)} expected, Liftosaur has ${text(there[0].values)}`);
      }
    };

    const first: string[] = wanted.size === 0 ? ["no set was logged: nothing to check"] : [];
    for (const [id, { set, values: want }] of wanted) {
      if (caught.has(key(set)) || missing === "all" || excused.has(key(set))) {
        continue;
      }
      if (want) {
        once(set, id, want, first);
      } else if (found(set, id).length) {
        first.push(`${id} was taken back, Liftosaur has it`);
      }
    }
    const second: string[] = [];
    for (const d of done) {
      if (!d.names.some((n) => wanted.get(n)?.values || caught.has(n))) {
        second.push(`${d.names.at(-1)} is in Liftosaur, nobody logged it`);
      }
    }
    if (done.length === 0 && expect.records !== 0) {
      second.push("Liftosaur has no set at all");
    }
    // Watch history and Liftosaur, both ways: no word of the phone excuses a difference here.
    const third: string[] = [];
    const historySets = dumped
      .filter((d) => d.session.where === "history")
      .flatMap((d) => d.sets.map((set) => ({ done: !!set.done, set: watchSet(set, set.name) })));
    const held = historySets.filter((s) => s.done).map((s) => s.set);
    if (held.length === 0 && expect.records !== 0) {
      third.push("the watch printed no history");
    }
    for (const set of held) {
      if (missing !== "all" && !excused.has(key(set))) {
        once(set, canon(set), set.values, third);
      }
    }
    const onWatch = new Set(held.map(canon));
    const days = new Set(held.map(day));
    for (const d of done) {
      if (days.has(day(d.record)) && !d.names.some((n) => onWatch.has(n)) && missing !== "all" && !excused.has(d.pos)) {
        third.push(`${d.names.at(-1)} is in Liftosaur, not in the watch's history`);
      }
    }
    // An exercise removed on the phone: without working sets logged on the watch it must be gone
    // from both sides (even open sets); with them its logged sets stay in the watch's history.
    const watchHasWorking = (r: PhoneRemoved) =>
      kept.some(([, s]) => !s.warmup && s.week === r.week && s.day === r.day && s.entryId === r.entryId) ||
      [...trying].some((id) => {
        const [session, d, entryId, kind] = id.split("|");
        return !discarded.has(session) && d === day(r) && entryId === r.entryId && !kind.startsWith("warmup");
      });
    for (const r of (state.phoneRemoved ?? []).filter((x) => !thrownAway(x))) {
      if (!watchHasWorking(r)) {
        if (state.records.some((rec) => rec.week === r.week && rec.day === r.day && rec.entries.some((e) => e.entryId === r.entryId))) {
          second.push(`${day(r)}|${r.entryId} was removed on the phone, Liftosaur still has it`);
        }
        if (historySets.some(({ set }) => set.week === r.week && set.day === r.day && set.entryId === r.entryId)) {
          third.push(`${day(r)}|${r.entryId} was removed on the phone, watch history still has it`);
        }
      } else if (missing !== "all" && expect.records !== 0) {
        for (const [id, set] of kept) {
          if (
            !set.warmup &&
            !trying.has(id) &&
            set.week === r.week &&
            set.day === r.day &&
            set.entryId === r.entryId &&
            !onWatch.has(canon(set))
          ) {
            third.push(`${canon(set)} was logged on the watch, not in the watch's history`);
          }
        }
      }
    }
    return { first, second, third, count: done.length, wanted: wanted.size };
  }

  const first: string[] = [...nothingLogged];
  for (const [id, set] of kept) {
    // A set caught by a crash is checked by what the watch kept of it (check 3).
    if (!trying.has(id) && !skipped(set)) {
      compare(set, first);
    }
  }
  if (taken) {
    add("1", taken.first, `${taken.wanted} sets are in Liftosaur as the last one to touch them left them`);
  } else {
    add("1", first, `${logged.size} logged sets are in Liftosaur once, or missing on purpose`);
  }

  const second: string[] = [...nothingLogged];
  const known = new Set(kept.map(([, set]) => key(set)));
  for (const id of trying) {
    const [session, ...rest] = id.split("|");
    if (!discarded.has(session)) {
      known.add(rest.join("|"));
    }
  }
  state.phoneSets.filter((p) => !p.gone).forEach((p) => known.add(key(p)));
  let count = 0;
  for (const { sets } of lifted) {
    for (const k of sets.keys()) {
      count++;
      if (!known.has(k)) {
        second.push(`${k} is in Liftosaur, nobody logged it`);
      }
    }
  }
  if (count === 0 && expect.records !== 0) {
    second.push("Liftosaur has no set at all");
  }
  add("2", taken ? taken.second : second, `${count} sets in Liftosaur, all logged by somebody`);

  const third: string[] = [...nothingLogged];
  if (expect.records === 0) {
    // Nothing is to be in Liftosaur. The watch keeps a workout only while its upload waits.
    if (of("state").length === 0) {
      third.push("the app printed no dump");
    }
    if (count > 0) {
      third.push(`${count} sets in Liftosaur, it should have none`);
    }
    if (expect.waiting ? saved.length === 0 : saved.length > 0) {
      third.push(`${saved.length} sets in the watch's history, ${expect.waiting ? "the waiting upload's are missing" : "it should have none"}`);
    }
  } else if (saved.length === 0) {
    third.push("the watch printed no history");
  } else {
    for (const set of saved) {
      if (!skipped(set)) {
        compare(set, third);
      }
    }
    const onWatch = new Set(saved.map(key));
    const days = new Set(saved.map(day));
    for (const { record, sets } of lifted) {
      for (const k of days.has(day(record)) ? sets.keys() : []) {
        if (!onWatch.has(k) && !phone.has(k)) {
          third.push(`${k} is in Liftosaur, not in the watch's history`);
        }
      }
    }
  }
  add("3", taken ? taken.third : third, `watch history (${saved.length} sets) and Liftosaur agree`);

  const fourth: string[] = [];
  const perWeek = state.plans.length;
  if (expect.replay) {
    fourth.push(...against(replayed));
  } else if (expect.saved) {
    const workouts = dumped.filter((d) => d.session.where === "history" && d.sets.some((s) => s.done)).length;
    if (state.records.length !== workouts) {
      fourth.push(`${state.records.length} workouts in Liftosaur, the watch saved ${workouts}`);
    }
  } else if (perWeek === 0) {
    fourth.push("no plan: nothing to check");
  } else {
    // Modulo the program: after its last day it starts again.
    const at = (d: { week: number; day: number }) => state.plans.findIndex((p) => p.week === d.week && p.day === d.day);
    const moved = (at(state.next) - at(state.start) + perWeek) % perWeek;
    if (moved !== expect.advanced! % perWeek) {
      fourth.push(`the program moved from day ${day(state.start)} to ${day(state.next)}, expected ${expect.advanced} days`);
    }
  }
  if (expect.weights == null) {
    if (!expect.replay && !expect.saved && expect.advanced! > 0) {
      fourth.push("the scenario expects no weights: nothing to check");
    }
  } else if (JSON.stringify(state.weights) !== JSON.stringify(expect.weights)) {
    fourth.push(`the program's weights are ${state.weights.join(", ")}, expected ${expect.weights.join(", ")}`);
  }
  if (!expect.replay && !expect.saved && state.records.length !== expect.records) {
    fourth.push(`${state.records.length} workouts in Liftosaur, expected ${expect.records}`);
  }
  if (waiting !== (expect.waiting ?? 0)) {
    fourth.push(`${waiting} uploads waiting at the end, expected ${expect.waiting ?? 0}`);
  }
  if (state.open && !expect.open) {
    fourth.push("a workout is left open");
  }
  add(
    "4",
    fourth,
    expect.replay
      ? `${state.records.length} workouts, as with nothing going wrong`
      : expect.saved
        ? `${state.records.length} workouts, as many as the watch saved`
        : `${state.records.length} workouts, program moved on by ${expect.advanced}`
  );

  // @logged and its START press come in either order.
  const fifth: string[] = [];
  let presses = 0;
  events.forEach((event, i) => {
    if (event.name !== "logged") {
      return;
    }
    const startPress = (e?: Event) => e?.name === "press" && e.data.key === "start";
    const press = startPress(events[i - 1]) ? i - 1 : startPress(events[i + 1]) ? i + 1 : -1;
    if (press < 0) {
      fifth.push(`a set was logged without a START press next to it (${event.data.entry} slot ${event.data.slot})`);
      return;
    }
    presses++;
    let commits = 0;
    // The commit of a phone change (commitMerged) is not the press's.
    let merged = false;
    for (let j = Math.min(i, press) + 1; j < events.length; j++) {
      const next = events[j];
      if (j !== press && (next.name === "press" || next.name === "again" || next.name === "launch")) {
        break;
      }
      // A later alert (the rest is over): what is stored after it is the app's own doing.
      if (next.name === "buzz" && next.data.t - events[press].data.t > 2000) {
        break;
      }
      if (next.name === "mergecommit") {
        merged = true;
      } else if (next.name === "commit" && next.data.domain === "active") {
        commits += merged ? 0 : 1;
        merged = false;
      }
    }
    if (commits !== 1) {
      fifth.push(`${commits} commits after the press that logged ${event.data.entry} slot ${event.data.slot}`);
    }
  });
  if (presses === 0 && fifth.length === 0) {
    fifth.push("no press logged a set: nothing to check");
  }
  // Rule R5: no request within 3 s of a vibration (2.9: timers fire a little late). A press that
  // logs vibrates at once and nobody knows of it before: only what comes after it counts then.
  const requests = of("request").filter((r) => r.active);
  // The same for taking over a phone change, which saves.
  const changes = of("phonechange");
  if (expect.live && !expect.uploadsMeanwhile) {
    const work = [...requests.map((r) => ["a request", r.t]), ...changes.map((c) => ["a phone change taken over", c.t])];
    for (const { t: buzz } of of("buzz")) {
      const pressed = of("press").some((p) => (p.key === "start" || p.key === "menu") && buzz - p.t >= 0 && buzz - p.t <= 500);
      for (const [what, t] of work) {
        if (t - buzz < 2900 && buzz - t < (pressed ? 0 : 2900)) {
          fifth.push(`${what} ${Math.abs(t - buzz)} ms ${t < buzz ? "before" : "after"} an alert`);
        }
      }
    }
  }
  add("5", fifth, `${presses} logging presses, one commit each`);

  const sixth = [...errors];
  for (const f of of("fail")) {
    sixth.push(`failed at step ${f.step}: ${f.why} (view ${f.view})`);
  }
  if (of("timers").length > 0) {
    sixth.push("more than three timers");
  }
  if (of("done").length === 0) {
    sixth.push("the run did not reach @done");
  }
  if (log.length === 0) {
    sixth.push("the app sent no request");
  }
  const unreached = of("unreached");
  const random = expect.replay || expect.saved;
  if (!random) {
    sixth.push(...unusedFaults);
  }
  if (random) {
    // A random run may set up what never happens.
  } else if (!expect.sweep) {
    sixth.push(...unreached.map((c) => `the crash ${c.what} ${c.n} was not reached`));
  } else {
    if (of("crash").length === 0) {
      sixth.push("the sweep never crashed");
    }
    if (unreached.length === 0) {
      sixth.push("every crash was reached: the sweep did not get past the last point");
    }
  }
  for (const [request, atLeast] of Object.entries(expect.requests ?? {})) {
    const sent = log.filter((l) => `${l.method} ${l.path.replace("/api/v1", "").split("?")[0]}` === request).length;
    if (sent < atLeast) {
      sixth.push(`${request} was sent ${sent} times, expected ${atLeast}`);
    }
  }
  add("6", sixth, "no crash, no failed step, done");

  if (recording === false) {
    add("7", [], "this scenario has no recording on purpose");
  } else if (!recording?.length) {
    add("7", ["there is no recording of this scenario: nothing to check"], "");
  } else {
    const found = compareRecording(recording, record(log, events, state.programId));
    add("7", found ? [found] : [], `${recording.length} requests as recorded`);
  }

  if (expect.live) {
    const eighth = looks.flatMap((problem, i) => (problem ? [`look ${i + 1}: ${problem}`] : []));
    if (requests.length === 0) {
      eighth.push("no request during a workout: nothing was sent live");
    }
    if (state.phoneNote != null && !state.records.some((r) => r.notes === state.phoneNote)) {
      const notes = state.records.map((r) => JSON.stringify(r.notes ?? "")).join(", ");
      eighth.push(`the phone's notes are gone, Liftosaur has ${notes || "no workout"}`);
    }
    add("8", eighth, `${requests.length} requests during a workout, ${looks.length} looks at it as expected`);
  }

  // Rule R4: nothing changes under the thumb. The app waits 2 s after a key, measured a little
  // later by the robot.
  if (expect.receive) {
    const ninth = changes.flatMap((c) => {
      const under = c.view !== "Overview" && c.view !== "Exercise"
        ? `over the screen ${c.view}`
        : c.timed
          ? "during a timed set"
          : c.sinceKey < 1900
            ? `${c.sinceKey} ms after a key`
            : null;
      return under ? [`a phone change was taken over ${under}`] : [];
    });
    if (changes.length === 0 && !expect.saved) {
      ninth.push("the watch took over no phone change: nothing to check");
    }
    add("9", ninth, `${changes.length} phone changes taken over, none under the thumb`);
  }

  return { ok: checks.every((c) => c.ok), checks };
}
