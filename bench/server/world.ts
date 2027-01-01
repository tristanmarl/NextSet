// One fresh world: Liftosaur's request handler with its in-memory database, and a phone that runs
// the app's own reducer and sync. The watch is whoever calls the API.
import "./globals";
import { SyncTestUtils_initTheApp, SyncTestUtils_mockDispatch } from "liftosaur/test/utils/syncTestUtils";
import { freeUsersTableNames } from "liftosaur/lambda/dao/freeUserDao";
import { UserDao } from "liftosaur/lambda/dao/userDao";
import { Thunk_sync2 } from "liftosaur/src/ducks/thunks";
import {
  Progress_addExercise,
  Progress_changeExercise,
  Progress_reindexEntries,
} from "liftosaur/src/models/progress";
import { EquipmentUnits_follow } from "liftosaur/src/models/equipmentUnits";
import { Reps_addSet } from "liftosaur/src/models/set";
import { lb } from "liftosaur/node_modules/lens-shmens";
import { programs, type Unit } from "./programs";
import type { LiftSet, PhoneSet, PlanDay, State } from "./judge";

export type ApiReply = { status: number; body: string; data: any; code?: string; workout?: any };

// "text": a program that is not one of programs.ts.
export async function createWorld(options: { program: string; unit: Unit; text?: string }) {
  const app = await SyncTestUtils_initTheApp("ios_phone");
  const reducer: any = app.mockReducer;
  const di: any = app.di;
  const userId: string = reducer.state.storage.tempUserId;
  const L = () => (lb as any)();

  // The API needs a premium account; the key of it is made up for this world.
  const premium = "bench-" + crypto.randomUUID();
  await di.dynamo.put({
    tableName: freeUsersTableNames.prod.freeUsers,
    item: { id: userId, key: premium, isClaimed: true, expires: Date.now() + 9e9 },
  });
  await reducer.run([
    { type: "UpdateState", lensRecording: [L().p("storage").p("subscription").p("key").record(premium)], desc: "key" },
  ]);
  await reducer.run([Thunk_sync2({ force: true })]);
  const key: string = (await (app.env as any).service.createApiKey("bench")).key;

  // A request to /api/v1 as the watch sends it.
  async function handle(method: string, path: string, headers: Record<string, string>, body?: string) {
    const url = new URL(path, "http://bench");
    const reply: any = await (app.mockFetch as any).handler(
      {
        body,
        headers,
        multiValueHeaders: {},
        httpMethod: method,
        isBase64Encoded: false,
        path: url.pathname,
        pathParameters: {},
        queryStringParameters: Object.fromEntries(url.searchParams),
        multiValueQueryStringParameters: {},
        stageVariables: {},
        requestContext: {},
        resource: "",
      },
      { getRemainingTimeInMillis: () => 10000 }
    );
    return { status: reply.statusCode as number, body: String(reply.body) };
  }

  async function api(method: string, path: string, body?: unknown): Promise<ApiReply> {
    const headers = {
      Authorization: "Bearer " + key,
      "Content-Type": "application/json",
      "X-Liftosaur-Client": "bench/1",
      "X-Liftosaur-Device-Id": "bench-watch",
    };
    const reply = await handle(method, "/api/v1" + path, headers, body === undefined ? undefined : JSON.stringify(body));
    const parsed = JSON.parse(reply.body || "{}");
    return { ...reply, data: parsed.data, code: parsed.error?.code, workout: parsed.data?.workout };
  }

  async function must(method: string, path: string, body?: unknown): Promise<any> {
    const reply = await api(method, path, body);
    if (reply.status >= 300) {
      throw new Error(`${method} ${path}: ${reply.status} ${reply.body.slice(0, 300)}`);
    }
    return reply.data;
  }

  let online = true;
  const setOnline = (value: boolean) => {
    online = value;
    app.mockFetch.hasConnection = value;
  };
  const sync = async () => {
    if (online) {
      await reducer.run([Thunk_sync2({ force: true })]);
    }
  };
  const run = async (action: any) => {
    await reducer.run([action]);
  };
  const dispatched = (cb: (dispatch: any) => void) => run(SyncTestUtils_mockDispatch(cb));
  const update = (recording: any, desc: string) => run({ type: "UpdateProgress", lensRecordings: [recording], desc });
  const settings = () => reducer.state.storage.settings;
  const progress = () => reducer.state.storage.progress?.[0];
  const sets = (e: number) => L().p("entries").i(e).p("sets");

  // Program and unit, made on the phone and through the API as a user would.
  // There and back: a first change does not reach the server, whose version of the value counts
  // as equal. The app then moves the gym's plates to the new unit (MockReducer leaves that out).
  for (const unit of [options.unit, options.unit === "kg" ? "lb" : "kg", options.unit]) {
    await reducer.run([{ type: "UpdateSettings", lensRecording: L().p("units").record(unit), desc: "unit" }]);
    const gyms = EquipmentUnits_follow(reducer.state.storage.settings.gyms, unit);
    await reducer.run([{ type: "UpdateSettings", lensRecording: L().p("gyms").record(gyms), desc: "plates" }]);
    await sync();
  }
  const text = options.text ?? programs[options.program]?.(options.unit);
  if (text == null) {
    throw new Error("Unknown program: " + options.program);
  }
  const programId: string = (await must("POST", "/programs", { name: "Bench " + options.program, text })).id;
  await sync();
  await reducer.run([
    { type: "UpdateState", lensRecording: [L().p("storage").p("currentProgramId").record(programId)], desc: "program" },
  ]);
  await sync();

  const nextDay = async () => {
    const next = (await must("GET", "/workout/next")).workout;
    return { programId: next.programId as string, week: next.dayData.week as number, day: next.dayData.dayInWeek as number };
  };
  const start = await nextDay();
  if (start.programId !== programId) {
    throw new Error("The bench program is not the current one");
  }
  // The days of the whole program, week by week.
  const plans: PlanDay[] = [];
  for (let week = 1; ; week++) {
    const before = plans.length;
    for (let day = 1; ; day++) {
      const reply = await api("GET", `/workout/next?programId=${programId}&week=${week}&dayInWeek=${day}`);
      if (reply.status !== 200) {
        break;
      }
      plans.push({
        week,
        day,
        entries: reply.workout.entries.map((e: any) => ({
          entryId: e.entryId,
          name: e.name,
          sets: e.sets.length,
          warmups: e.warmupSets.length,
        })),
      });
    }
    if (plans.length === before) {
      break;
    }
  }

  // What the phone's user did to sets: the judge has to know, the server does not say who it was.
  const phoneSets = new Map<string, PhoneSet>();
  // The workout notes the phone's user typed last.
  let phoneNote: string | undefined;
  function note(e: number, s: number, gone: boolean): void {
    const p = progress();
    if (p == null) {
      return; // The sync after the tap found the workout finished.
    }
    const entry = p.entries[e];
    const set = entry.sets[s];
    phoneSets.set(`${p.week}/${p.dayInWeek}|${entry.id}|${s}`, {
      week: p.week,
      day: p.dayInWeek,
      entryId: entry.id,
      warmup: false,
      index: s,
      gone,
      set: liftSet(set),
    });
  }

  function need<T>(value: T | null | undefined, what: string): T {
    if (value == null) {
      throw new Error("The phone has no " + what);
    }
    return value;
  }

  const tick = (e: number, s: number) =>
    run({ type: "CompleteSetAction", entryIndex: e, setIndex: s, mode: "workout", isPlayground: false, forceUpdateEntryIndex: false, isExternal: false });
  const weightOf = (n: number) => ({ value: n, unit: options.unit });
  const typed = (e: number, s: number, reps: number | null, weight: number | null) =>
    update(
      sets(e)
        .i(s)
        .recordModify((x: any) => ({
          ...x,
          ...(reps == null ? {} : { completedReps: reps }),
          ...(weight == null ? {} : { completedWeight: weightOf(weight) }),
        })),
      "input-weight"
    );

  const actions: Record<string, (...args: any[]) => Promise<unknown>> = {
    start: async () => {
      if (progress() == null) {
        await run({ type: "StartProgramDayAction" });
      }
    },
    sync: async () => {},
    offline: async () => setOnline(false),
    online: async () => setOnline(true),
    tick: async (e, s) => {
      if (!need(progress()?.entries[e]?.sets[s], "set").isCompleted) {
        await tick(e, s);
      }
      // Some taps only open a dialog on the phone, for example for a set without a weight.
      if (progress() != null && !progress().entries[e].sets[s].isCompleted) {
        throw new Error("The phone did not tick the set");
      }
      note(e, s, false);
    },
    untick: async (e, s) => {
      if (need(progress()?.entries[e]?.sets[s], "set").isCompleted) {
        await tick(e, s);
      }
      note(e, s, true);
    },
    correct: async (e, s, reps, weight) => {
      need(progress()?.entries[e]?.sets[s], "set");
      await typed(e, s, reps, weight);
      note(e, s, false);
    },
    type: async (e, s, reps, weight) => {
      need(progress()?.entries[e]?.sets[s], "set");
      await typed(e, s, reps, weight);
    },
    swap: async (e, exercise, equipment) => {
      need(progress()?.entries[e], "exercise");
      await dispatched((d) =>
        Progress_changeExercise(d, settings(), [], undefined, 0, { id: exercise, equipment } as any, e, true)
      );
    },
    addset: async (e) => {
      need(progress()?.entries[e], "exercise");
      await update(sets(e).recordModify((x: any) => Reps_addSet(x, false)), "add-set");
    },
    delset: async (e, s) => {
      need(progress()?.entries[e]?.sets[s], "set");
      note(e, s, true);
      await update(
        sets(e).recordModify((x: any[]) => x.filter((_, i) => i !== s).map((y, i) => ({ ...y, index: i }))),
        "delete-set"
      );
    },
    addexercise: async (exercise, equipment) => {
      const count = need(progress(), "workout").entries.length;
      await dispatched((d) =>
        Progress_addExercise(d, settings(), [], 0, { id: exercise, equipment } as any, count)
      );
    },
    delexercise: async (e) => {
      need(progress()?.entries[e], "exercise").sets.forEach((_: unknown, s: number) => note(e, s, true));
      await update(
        L()
          .p("entries")
          .recordModify((x: any[]) => x.filter((_, i) => i !== e).map((y, i) => ({ ...y, index: i }))),
        "delete-exercise"
      );
    },
    move: async (e, to) => {
      need(progress()?.entries[e], "exercise");
      await update(
        L().recordModify((p: any) => {
          const entries = [...p.entries];
          entries.splice(to, 0, ...entries.splice(e, 1));
          return Progress_reindexEntries(p, entries);
        }),
        "reorder"
      );
    },
    note: async (text) => {
      need(progress(), "workout");
      await update(L().p("notes").record(text), "notes");
      phoneNote = text;
    },
    finish: async () => {
      const p = need(progress(), "workout");
      await run({ type: "FinishProgramDayAction", id: p.id, startTime: p.startTime, healthSync: false });
    },
    discard: async () => {
      await run({ type: "DeleteProgress", id: need(progress(), "workout").id });
    },
    program: async (name) => {
      const next = need(programs[name], "program " + name)(options.unit);
      await must("PUT", "/programs/" + programId, { text: next });
    },
  };

  // Every action is on an up-to-date phone unless it is offline, and ends with the phone's sync.
  async function phone(name: string, args: unknown[] = []): Promise<void> {
    const action = actions[name];
    if (action == null) {
      throw new Error("Unknown phone action: " + name);
    }
    await sync();
    await action(...args);
    await sync();
  }

  // Liftosaur's state as the judge needs it, read from the server, not from the phone.
  async function state(): Promise<State> {
    const ids: number[] = (await must("GET", "/history?limit=200")).records.map((r: any) => r.id);
    const records = ids.length === 0 ? [] : await new UserDao(di).getHistoryByUserId(userId, { ids });
    const current = await must("GET", "/workout/current");
    const next = await nextDay();
    const planned = (await must("GET", `/workout/next?programId=${programId}&week=${start.week}&dayInWeek=${start.day}`)).workout;
    return {
      programId,
      weights: planned.entries.map((e: any) => e.sets[0]?.weight ?? null),
      start: { week: start.week, day: start.day },
      next: { week: next.week, day: next.day },
      plans,
      open: current.workout != null,
      records: records.map((r: any) => ({
        id: r.id,
        week: r.week,
        day: r.dayInWeek,
        notes: r.notes,
        entries: r.entries.map((e: any) => ({
          entryId: e.id,
          warmups: e.warmupSets.map(liftSet),
          sets: e.sets.map(liftSet),
        })),
      })),
      phoneSets: [...phoneSets.values()],
      phoneNote,
    };
  }

  // For the contract tests: a phone that acts without syncing first is one that may be behind, and
  // "edit" does what has no phone action above (the lens starts at the open workout).
  const tap = (name: string, ...args: unknown[]) => actions[name](...args);
  const edit = (change: (lens: any) => any) => update(change(L()), "edit");

  return {
    key, programId, handle, api, must, phone, tap, edit, sync, phoneState: progress, state, di, userId,
    phoneSets: () => [...phoneSets.values()],
  };
}

function liftSet(set: any): LiftSet {
  return {
    done: !!set.isCompleted,
    reps: set.completedReps ?? null,
    repsLeft: set.completedRepsLeft ?? null,
    weight: set.completedWeight ?? null,
    sec: set.completedSetTimer ?? null,
    secLeft: set.completedSetTimerLeft ?? null,
    rpe: set.completedRpe ?? null,
  };
}

export type World = Awaited<ReturnType<typeof createWorld>>;
