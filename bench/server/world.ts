// One fresh world: Liftosaur's request handler with its in-memory database, and a phone that runs
// the app's own reducer and sync. The watch is whoever calls the API.
import "./globals";
import { SyncTestUtils_initTheApp, SyncTestUtils_mockDispatch } from "liftosaur/test/utils/syncTestUtils";
import { freeUsersTableNames } from "liftosaur/lambda/dao/freeUserDao";
import { UserDao, userTableNames } from "liftosaur/lambda/dao/userDao";
import { Thunk_sync2 } from "liftosaur/src/ducks/thunks";
import {
  Progress_addExercise,
  Progress_changeExercise,
  Progress_reindexEntries,
} from "liftosaur/src/models/progress";
import { Progress_updateRpeInExercise } from "liftosaur/src/models/progress";
import { EquipmentUnits_follow } from "liftosaur/src/models/equipmentUnits";
import { Reps_addSet } from "liftosaur/src/models/set";
import { WarmupScheme_addSet } from "liftosaur/src/models/warmupScheme";
import { Weight_build, Weight_roundConvertTo } from "liftosaur/src/models/weight";
import { lb } from "liftosaur/node_modules/lens-shmens";
import { programs, type Unit } from "./programs";
import type { LiftSet, PhoneRemoved, PhoneSet, PhoneTyped, PlanDay, State } from "./judge";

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
  const phoneRemoved: PhoneRemoved[] = [];
  const pendingRemoved: PhoneRemoved[] = [];
  const setOnline = (value: boolean) => {
    online = value;
    app.mockFetch.hasConnection = value;
  };
  const sync = async () => {
    if (online) {
      await reducer.run([Thunk_sync2({ force: true })]);
      if (pendingRemoved.length) {
        phoneRemoved.push(...pendingRemoved.splice(0));
      }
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
  // By set id, which stays when sets move. The last word on a set counts.
  const phoneSets = new Map<string, PhoneSet>();
  const phoneTyped: PhoneTyped[] = [];
  // The workout notes the phone's user typed last.
  let phoneNote: string | undefined;
  // The robot's step of the running action, and whether what it does counts for the judge.
  let step: number | undefined;
  let counts = true;
  // Warmups are addressed from 100, as the watch numbers them.
  const listOf = (entry: any, s: number): [any[], number] =>
    s >= 100 ? [entry.warmupSets, s - 100] : [entry.sets, s];
  function note(e: number, s: number, gone: boolean): void {
    const p = progress();
    if (p == null || !counts) {
      return; // The sync after the tap found the workout finished.
    }
    const entry = p.entries[e];
    const [list, index] = listOf(entry, s);
    const set = list[index];
    // The last word goes last, so that the order says which one it is.
    phoneSets.delete(set.id);
    phoneSets.set(set.id, {
      week: p.week,
      day: p.dayInWeek,
      entryId: entry.id,
      warmup: s >= 100,
      index,
      id: set.id,
      step,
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

  const setAt = (e: number, s: number): any => {
    const entry = need(progress()?.entries[e], "exercise");
    const [list, index] = listOf(entry, s);
    return need(list[index], "set");
  };
  const setLens = (e: number, s: number) =>
    L().p("entries").i(e).p(s >= 100 ? "warmupSets" : "sets").i(s >= 100 ? s - 100 : s);
  const tick = (e: number, s: number) =>
    run({
      type: "CompleteSetAction",
      entryIndex: e,
      setIndex: s >= 100 ? s - 100 : s,
      mode: s >= 100 ? "warmup" : "workout",
      isPlayground: false,
      forceUpdateEntryIndex: false,
      isExternal: false,
    });
  const weightOf = (n: number) => ({ value: n, unit: options.unit });
  const typed = (e: number, s: number, reps: number | null, weight: number | null) =>
    update(
      setLens(e, s).recordModify((x: any) => ({
        ...x,
        ...(reps == null ? {} : { completedReps: reps }),
        ...(weight == null ? {} : { completedWeight: weightOf(weight) }),
      })),
      "input-weight"
    );
  // A removed set: a phone that is behind does not know what the watch logged in it, so its user
  // cannot have meant to remove that (the watch sends it again).
  const removes = (e: number, s: number) => {
    if (online) {
      note(e, s, true);
    }
  };
  const remove = (list: any[], index: number) =>
    list.filter((_, i) => i !== index).map((y, i) => ({ ...y, index: i }));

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
      if (!setAt(e, s).isCompleted) {
        await tick(e, s);
      }
      // Some taps only open a dialog on the phone, for example for a set without a weight.
      if (progress() != null && !setAt(e, s).isCompleted) {
        throw new Error("The phone did not tick the set");
      }
      note(e, s, false);
    },
    untick: async (e, s) => {
      if (setAt(e, s).isCompleted) {
        await tick(e, s);
      }
      note(e, s, true);
    },
    // Into an open set the same taps only type.
    correct: async (e, s, reps, weight) => {
      if (!setAt(e, s).isCompleted) {
        return actions.type(e, s, reps, weight);
      }
      await typed(e, s, reps, weight);
      note(e, s, false);
    },
    type: async (e, s, reps, weight) => {
      const set = setAt(e, s);
      await typed(e, s, reps, weight);
      const p = progress();
      if (p != null && counts) {
        phoneTyped.push({ id: set.id, week: p.week, day: p.dayInWeek, entryId: p.entries[e].id,
          warmup: s >= 100, index: s % 100, step, reps, weight: weight == null ? null : weightOf(weight) });
      }
    },
    rpe: async (e, s, rpe) => {
      if (!setAt(e, s).isCompleted) {
        throw new Error("The set is not ticked");
      }
      await update(
        L().recordModify((p: any) => ({
          ...Progress_updateRpeInExercise({ ...p, amrapModal: { entryIndex: e, setIndex: s } }, rpe),
          amrapModal: undefined,
        })),
        "rpe"
      );
      note(e, s, false);
    },
    // "Edit Target" and Save, as the phone's bottom sheet stores it.
    target: async (e, s, reps, weight) => {
      setAt(e, s);
      const entry = progress().entries[e];
      const built = weight == null ? undefined : Weight_build(weight, options.unit);
      await update(
        setLens(e, s).recordModify((x: any) => ({
          ...x,
          ...(reps == null ? {} : { reps }),
          ...(built
            ? { originalWeight: built, weight: Weight_roundConvertTo(built, settings(), options.unit, entry.exercise) }
            : {}),
        })),
        "save-target"
      );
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
    addwarmup: async (e) => {
      const { exercise } = need(progress()?.entries[e], "exercise");
      await update(
        L().p("entries").i(e).p("warmupSets").recordModify((x: any) => WarmupScheme_addSet(x, exercise, settings())),
        "add-warmupset"
      );
    },
    delset: async (e, s) => {
      setAt(e, s);
      removes(e, s);
      await update(
        L()
          .p("entries")
          .i(e)
          .p(s >= 100 ? "warmupSets" : "sets")
          .recordModify((x: any[]) => remove(x, s % 100)),
        "delete-set"
      );
    },
    // A random run only removes a set nobody has done.
    delopen: async (e, s) => {
      if (setAt(e, s).isCompleted) {
        throw new Error("The set is done");
      }
      await actions.delset(e, s);
    },
    addexercise: async (exercise, equipment) => {
      const count = need(progress(), "workout").entries.length;
      await dispatched((d) =>
        Progress_addExercise(d, settings(), [], 0, { id: exercise, equipment } as any, count)
      );
    },
    // A random run stays below the watch's 12-exercise limit and the simulator's reply size.
    addopenexercise: async (exercise, equipment) => {
      const entries = need(progress(), "workout").entries;
      const total = entries.reduce((n: number, entry: any) => n + entry.sets.length + entry.warmupSets.length, 0);
      if (entries.length >= 11 || total >= 30) {
        throw new Error("Too many exercises or sets");
      }
      await actions.addexercise(exercise, equipment);
    },
    delexercise: async (e) => {
      const p = need(progress(), "workout");
      const entry = need(p.entries[e], "exercise");
      entry.warmupSets.forEach((_: unknown, w: number) => removes(e, 100 + w));
      entry.sets.forEach((_: unknown, s: number) => removes(e, s));
      if (counts) {
        pendingRemoved.push({ week: p.week, day: p.dayInWeek, entryId: entry.id, step });
      }
      await update(
        L()
          .p("entries")
          .recordModify((x: any[]) => remove(x, e)),
        "delete-exercise"
      );
    },
    // A random run only removes an exercise nobody has done a set of, and never the last one.
    delopenexercise: async (e) => {
      const entries = need(progress(), "workout").entries;
      const entry = need(entries[e], "exercise");
      if (entries.length <= 1) {
        throw new Error("Cannot remove the last exercise");
      }
      if (entry.sets.some((s: any) => s.isCompleted) || entry.warmupSets.some((s: any) => s.isCompleted)) {
        throw new Error("The exercise has a done set");
      }
      await actions.delexercise(e);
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

  // A change of the phone the watch is to lose against: its own change is newer and not sent yet.
  actions.overruled = async (name, ...args) => {
    counts = false;
    try {
      await actions[name](...args);
    } finally {
      counts = true;
    }
  };

  // Two writes at the same moment: the phone's sync has read the server's copy and stores it only
  // after the watch's next set write, so that one is answered 200 and is gone again.
  const db: any = di.dynamo;
  let held: { release: () => void; done: Promise<void> } | undefined;
  actions.collide = async (name, ...args) => {
    const was = online;
    setOnline(false);
    await actions[name](...args);
    setOnline(was);
    const put = db.put.bind(db);
    let release!: () => void;
    let parked!: () => void;
    const gate = new Promise<void>((resolve) => (release = resolve));
    const reached = new Promise<boolean>((resolve) => (parked = () => resolve(true)));
    db.put = async (args: any) => {
      if (args.tableName === userTableNames.prod.users) {
        db.put = put;
        parked();
        await gate;
      }
      return put(args);
    };
    const done = sync();
    if (!(await Promise.race([reached, done.then(() => false)]))) {
      db.put = put;
      throw new Error("The phone's sync stored nothing: no collision");
    }
    held = { release, done };
  };
  async function request(method: string, path: string, headers: Record<string, string>, body?: string) {
    const collision = method === "POST" && path.startsWith("/api/v1/workout/sets") ? held : undefined;
    const reply = await handle(method, path, headers, body);
    if (collision) {
      held = undefined;
      collision.release();
      await collision.done;
    }
    return reply;
  }

  // Every action is on an up-to-date phone unless it is offline, and ends with the phone's sync.
  async function phone(name: string, args: unknown[] = [], at?: number): Promise<void> {
    const action = actions[name];
    if (action == null) {
      throw new Error("Unknown phone action: " + name);
    }
    step = at;
    // The collision's sync is the held one.
    if (name === "collide") {
      await sync();
      await action(...args);
      return;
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
      phoneTyped,
      phoneRemoved,
      phoneNote,
    };
  }

  // For the contract tests: a phone that acts without syncing first is one that may be behind, and
  // "edit" does what has no phone action above (the lens starts at the open workout).
  const tap = (name: string, ...args: unknown[]) => actions[name](...args);
  const edit = (change: (lens: any) => any) => update(change(L()), "edit");

  return {
    key, programId, handle: request, api, must, phone, tap, edit, sync, phoneState: progress, state, di, userId,
    collision: () => held != null,
    phoneSets: () => [...phoneSets.values()],
  };
}

function liftSet(set: any): LiftSet {
  return {
    id: set.id,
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
