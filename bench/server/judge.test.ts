// bun test bench/server/judge.test.ts
import { describe, expect, test } from "bun:test";
import { Faults } from "./faults";
import { judge, type Expect, type LiftSet, type LogEntry, type State } from "./judge";
import { parse } from "./lines";
import { record, type Request } from "./recording";
import type { Replay, Snapshot } from "./replay";

const lifted = (reps: number, weight = 60, done = true): LiftSet => ({
  done,
  reps: done ? reps : null,
  repsLeft: null,
  weight: done ? { value: weight, unit: "kg" } : null,
  sec: null,
  secLeft: null,
});

// Day 1 of 2: one exercise with a warmup and two sets.
const goodState = (): State => ({
  programId: "prog-a",
  start: { week: 1, day: 1 },
  next: { week: 1, day: 2 },
  plans: [{ week: 1, day: 1, entries: [{ entryId: "squat_barbell", name: "Squat", sets: 2, warmups: 1 }] }, { week: 1, day: 2, entries: [] }],
  open: false,
  records: [
    {
      id: 1000000,
      week: 1,
      day: 1,
      entries: [{ entryId: "squat_barbell", warmups: [lifted(5, 30)], sets: [lifted(5), lifted(5)] }],
    },
  ],
  phoneSets: [],
  weights: ["62.5kg"],
});

const headers = {
  authorization: "Bearer secret",
  host: "127.0.0.1:8787",
  "content-type": "application/json",
  "x-liftosaur-client": "nextset-watch/0.8.0",
  "x-liftosaur-device-id": "nextset-abcdefghijklmnopqrstuvwx",
};
const request = (method: string, path: string, body?: object): LogEntry => ({
  method,
  path: "/api/v1" + path,
  status: 200,
  headers,
  body: body && JSON.stringify(body),
});
// The session of goodLines: start 1000, end 2000.
const log: LogEntry[] = [
  request("GET", "/history?limit=3&cursor=2000001"),
  request("POST", "/workout/start", { programId: "prog-a", week: 1, dayInWeek: 1, startTime: 1000000 }),
  request("POST", "/workout/sets", { sets: [{ setId: "kqzmrt" }, { setId: "pwnbcd" }] }),
  request("POST", "/workout/finish", { startTime: 1000000, endTime: 2000000, intervals: [[1000000, 2000000]] }),
];
const line = (name: string, data: object = {}) => `@${name} ${JSON.stringify(data)}`;
const values = (slot: number, warmup: boolean) => ({
  entry: "e1",
  slot,
  warmup,
  reps: 5,
  repsLeft: null,
  weight: warmup ? "30kg" : "60kg",
  sec: null,
  secLeft: null,
});
const slots: [number, boolean][] = [[100, true], [0, false], [1, false]];

const goodLines = () => [
  line("launch", { run: "r", step: 0 }),
  ...slots.flatMap(([slot, warmup]) => [
    line("press", { key: "start", view: "Exercise" }),
    line("logged", { session: "s1", ...values(slot, warmup) }),
    line("commit", { domain: "active" }),
  ]),
  line("press", { key: "down", view: "FinishChoice" }),
  line("session", { where: "history", id: "s1", week: 1, day: 1, startTime: 1000, endTime: 2000, outcome: "completed" }),
  ...slots.map(([slot, warmup]) => line("set", { session: "s1", name: "Squat", done: true, ...values(slot, warmup) })),
  line("state", { view: "Summary" }),
  line("done"),
];

const good: Expect = { records: 1, advanced: 1, weights: ["62.5kg"] };
const recorded = record(log, parse(goodLines().join("\n")).events, "prog-a");

function failing(
  change: {
    lines?: (l: string[]) => string[];
    state?: (s: State) => void;
    expect?: Expect;
    log?: LogEntry[];
    unused?: string[];
    recording?: Request[] | false;
  } = {}
): string[] {
  const state = goodState();
  change.state?.(state);
  const lines = change.lines ? change.lines(goodLines()) : goodLines();
  const verdict = judge(lines.join("\n"), change.log ?? log, state, change.expect ?? good, change.unused, "recording" in change ? change.recording : recorded);
  expect(verdict.ok).toBe(verdict.checks.every((c) => c.ok));
  return verdict.checks.filter((c) => !c.ok).map((c) => c.id);
}

const sets = (s: State) => s.records[0].entries[0].sets;
const replace = (from: string, to: string) => (lines: string[]) => lines.map((l) => l.replace(from, to));
const without = (name: string) => (lines: string[]) => lines.filter((l) => !l.startsWith("@" + name));

test("a good run passes all six", () => {
  expect(failing()).toEqual([]);
});

test("Liftosaur's entry id works as well as NextSet's", () => {
  expect(failing({ lines: replace('"e1"', '"squat_barbell"') })).toEqual([]);
});

test("lift names the exercise even when entry is not in the plan", () => {
  const withLift = (l: string[]) =>
    l.map((x) =>
      x.startsWith("@logged") || x.startsWith("@set")
        ? x.replace('"entry":"e1"', '"entry":"e9","lift":"squat_barbell"')
        : x
    );
  expect(failing({ lines: withLift })).toEqual([]);
});

test("an empty output fails every check but 4, which needs none of it", () => {
  expect(failing({ lines: () => [] })).toEqual(["1", "2", "3", "5", "6", "7"]);
});

describe("1: every logged set is in Liftosaur once", () => {
  test("a set is missing", () => expect(failing({ state: (s) => (sets(s)[1] = lifted(0, 0, false)) })).toContain("1"));
  test("wrong reps", () => expect(failing({ state: (s) => (sets(s)[1] = lifted(4)) })).toContain("1"));
  test("wrong weight", () => expect(failing({ state: (s) => (sets(s)[1] = lifted(5, 62.5)) })).toContain("1"));
  test("the day twice", () =>
    expect(failing({ state: (s) => s.records.push({ ...s.records[0], id: 2000000 }) })).toContain("1"));
  test("an older value over the phone's correction", () =>
    expect(
      failing({
        state: (s) => s.phoneSets.push({ week: 1, day: 1, entryId: "squat_barbell", warmup: false, index: 1, gone: false, set: lifted(3) }),
      })
    ).toContain("1"));
  test("nothing logged", () => expect(failing({ lines: without("logged") })).toContain("1"));
});

describe("2: no set that nobody logged", () => {
  test("one too many", () => expect(failing({ state: (s) => sets(s).push(lifted(5)) })).toEqual(["2", "3"]));
  test("nothing logged", () => expect(failing({ lines: without("logged") })).toContain("2"));
});

describe("3: watch history and Liftosaur agree", () => {
  test("the history differs", () =>
    expect(failing({ lines: (l) => l.map((x) => (x.startsWith("@set") ? x.replace('"reps":5', '"reps":6') : x)) })).toEqual(["3"]));
  test("no history printed", () => expect(failing({ lines: without("set") })).toEqual(["3"]));
  test("only the active session printed", () =>
    expect(failing({ lines: replace('"where":"history"', '"where":"active"') })).toEqual(["3"]));
});

describe("4: the program and the workouts", () => {
  test("did not move on", () => expect(failing({ state: (s) => (s.next = { week: 1, day: 1 }) })).toEqual(["4"]));
  test("another number of workouts", () => expect(failing({ expect: { ...good, records: 2 } })).toEqual(["4"]));
  test("progressed twice", () => expect(failing({ state: (s) => (s.weights = ["65kg"]) })).toEqual(["4"]));
  test("not progressed", () => expect(failing({ state: (s) => (s.weights = ["60kg"]) })).toEqual(["4"]));
  test("no weights expected", () => expect(failing({ expect: { records: 1, advanced: 1 } })).toEqual(["4"]));
  test("left open", () => expect(failing({ state: (s) => (s.open = true) })).toEqual(["4"]));
  test("no plan", () => expect(failing({ state: (s) => (s.plans = []) })).toContain("4"));
});

describe("5: one commit per logging press", () => {
  test("none", () => expect(failing({ lines: without("commit") })).toEqual(["5"]));
  test("two", () =>
    expect(failing({ lines: (l) => l.flatMap((x) => (x.startsWith("@commit") ? [x, x] : [x])) })).toEqual(["5"]));
  test("no press", () => expect(failing({ lines: without("press") })).toEqual(["5"]));
});

describe("6: the app ran to the end", () => {
  test("crash", () => expect(failing({ lines: (l) => [...l, "Error: Symbol Not Found Error"] })).toEqual(["6"]));
  test("@fail", () => expect(failing({ lines: (l) => [...l, line("fail", { step: 3, why: "timeout" })] })).toEqual(["6"]));
  test("@timers", () => expect(failing({ lines: (l) => [...l, line("timers", { n: 4 })] })).toEqual(["6"]));
  test("no @done", () => expect(failing({ lines: without("done") })).toEqual(["6"]));
  test("no request", () => expect(failing({ log: [] })).toEqual(["6", "7"]));
  test("too few requests", () => {
    const expected = { ...good, requests: { "POST /workout/finish": 2 } };
    expect(failing({ expect: expected })).toEqual(["6"]);
    expect(failing({ expect: expected, log: [...log, { ...log[3], fault: "noreply" }], recording: false })).toEqual([]);
    const query = { ...good, requests: { "GET /history": 1 } };
    expect(failing({ expect: query })).toEqual([]);
  });
  test("a fault that never hit", () => {
    const faults = new Faults();
    faults.add("POST /workout/sets", "noreply", 2);
    faults.cut(1);
    faults.take("POST /workout/sets");
    faults.cut("all");
    faults.back();
    expect(faults.unused()).toEqual(['fault noreply "POST /workout/sets": 2 never used', "gone all met no request"]);
    expect(failing({ unused: faults.unused() })).toEqual(["6"]);
    expect(judge(goodLines().join("\n"), log, goodState(), good, faults.unused(), recorded).checks[5].text).toContain("never used");
  });
});

describe("corrections", () => {
  const after = (...more: string[]) => (lines: string[]) => [...lines.slice(0, 10), ...more, ...lines.slice(10)];
  const set = (name: string, slot: number, reps: number, extra: object = {}) =>
    line(name, { session: "s1", ...values(slot, false), reps, ...extra });
  const history = (reps: number) => (l: string[]) =>
    l.map((x) => (x.startsWith("@set") && x.includes('"slot":1,') ? x.replace('"reps":5', '"reps":' + reps) : x));
  const lift = (reps: number) => (s: State) => (sets(s)[1] = lifted(reps));
  const gone = (s: State) => (sets(s)[1] = lifted(0, 0, false));
  const notInHistory = (l: string[]) => l.filter((x) => !(x.startsWith("@set") && x.includes('"slot":1,')));
  const both = (...c: ((l: string[]) => string[])[]) => (l: string[]) => c.reduce((x, f) => f(x), l);

  test("a corrected set counts with its new values", () => {
    expect(failing({ lines: both(history(6), after(set("corrected", 1, 6))), state: lift(6), recording: false })).toEqual([]);
    expect(failing({ lines: after(set("corrected", 1, 6)), recording: false })).toEqual(["1"]);
  });
  test("a deleted set must be gone", () => {
    const deleted = after(set("deleted", 1, 5));
    expect(failing({ lines: both(notInHistory, deleted), state: gone, recording: false })).toEqual([]);
    expect(failing({ lines: deleted, recording: false })).toEqual(["2"]);
  });
  test("a set caught by a crash may be either way, the same on both sides", () => {
    for (const what of ["deleted", "logged"]) {
      const caught = after(set("trying", 1, 5, { what }));
      expect(failing({ lines: caught, recording: false })).toEqual([]);
      expect(failing({ lines: both(notInHistory, caught), state: gone, recording: false })).toEqual([]);
      expect(failing({ lines: caught, state: gone, recording: false })).toContain("3");
      expect(failing({ lines: both(notInHistory, caught), recording: false })).toEqual(["3"]);
    }
  });
});

describe("several dumps", () => {
  test("the last one counts for a session", () => {
    const earlier = [
      line("session", { where: "history", id: "s1", week: 1, day: 1, startTime: 1000, endTime: 2000 }),
      line("set", { session: "s1", name: "Squat", done: true, ...values(1, false), reps: 9 }),
      line("state", {}),
    ];
    expect(failing({ lines: (l) => [...earlier, ...l] })).toEqual([]);
    expect(failing({ lines: (l) => [...l, ...earlier] })).toContain("3");
  });
  test("a session only an earlier dump holds still counts", () =>
    expect(
      failing({ lines: (l) => [...l, line("session", { where: "history", id: "s2", week: 1, day: 2 }), line("state", {})] })
    ).toEqual([]));
});

describe("waiting uploads", () => {
  const waiting: Expect = { records: 0, advanced: 0, missing: "all", waiting: 1 };
  const queued = (l: string[]) => l.flatMap((x) => (x.startsWith("@state") ? [line("queue", { id: "s1" }), x] : [x]));
  const nothing = (s: State) => {
    s.records = [];
    s.next = s.start;
  };
  test("passes", () => expect(failing({ lines: queued, state: nothing, expect: waiting, recording: false })).toEqual([]));
  test("not waiting any more", () =>
    expect(failing({ state: nothing, expect: waiting, recording: false })).toEqual(["4"]));
  test("one left that should not be", () => expect(failing({ lines: queued })).toEqual(["4"]));
  test("the watch lost the workout", () =>
    expect(
      failing({ lines: (l) => queued(l).filter((x) => !x.startsWith("@set")), state: nothing, expect: waiting, recording: false })
    ).toEqual(["3"]));
});

describe("sweeps", () => {
  const sweep: Expect = { ...good, sweep: true };
  const crash = line("crash", { what: "stored", n: 1 });
  const unreached = line("unreached", { what: "stored", n: 99 });
  const run = (expected: Expect, ...more: string[]) => failing({ lines: (l) => [...more, ...l], expect: expected });
  test("passes", () => expect(run(sweep, crash, unreached)).toEqual([]));
  test("never past the last point", () => expect(run(sweep, crash)).toEqual(["6"]));
  test("never crashed", () => expect(run(sweep, unreached)).toEqual(["6"]));
  test("an unreached crash elsewhere", () => expect(run(good, unreached)).toEqual(["6"]));
});

test("a set timer over several reps is compared by its reps", () => {
  const timer = (s: State) => sets(s).forEach((set) => (set.sec = 2));
  expect(failing({ state: timer })).toEqual([]);
});

test("a hold is compared by its time", () => {
  const hold = (sec: number) => (s: State) => Object.assign(sets(s)[1], { reps: 1, sec });
  const lines = (l: string[]) =>
    l.map((x) => (x.includes('"slot":1,') ? x.replace('"reps":5', '"reps":null').replace('"sec":null', '"sec":2') : x));
  expect(failing({ lines, state: hold(2) })).toEqual([]);
  expect(failing({ lines, state: hold(3) })).toEqual(["1", "3"]);
});

test("a program of several weeks", () => {
  const weeks = (s: State) => {
    s.plans.push({ week: 2, day: 1, entries: [] });
    s.next = { week: 2, day: 1 };
  };
  expect(failing({ state: weeks, expect: { ...good, advanced: 2 } })).toEqual([]);
});

test("a discarded workout whose set is in Liftosaur", () =>
  expect(failing({ lines: (l) => [...l, line("discarded", { session: "s1" })], recording: false })).toEqual(["2"]));

describe("discard", () => {
  const expectNone: Expect = { records: 0, advanced: 0, missing: "all" };
  // A discarded workout has no @session, so its recording is another one: left out here.
  const recording = false;
  const discarded = (l: string[]) => l.filter((x) => !x.startsWith("@set") && !x.startsWith("@session"));
  const nothing = (s: State) => {
    s.records = [];
    s.next = s.start;
  };
  test("passes", () => expect(failing({ lines: discarded, state: nothing, expect: expectNone, recording })).toEqual([]));
  test("a record stayed", () =>
    expect(failing({ lines: discarded, state: (s) => (s.next = s.start), expect: expectNone, recording })).toEqual(["3", "4"]));
  test("no dump", () =>
    expect(failing({ lines: (l) => discarded(l).filter((x) => !x.startsWith("@state")), state: nothing, expect: expectNone, recording })).toEqual(["3"]));
});

describe("a live workout", () => {
  const live: Expect = { ...good, live: true };
  const request = (t: number, active = true) => line("request", { t, active });
  const buzz = (t: number) => line("buzz", { t });
  const press = (t: number) => line("press", { key: "start", view: "Exercise", t });
  const run = (more: string[], expected = live, looks: (string | null)[] = [], change: (s: State) => void = () => {}) => {
    const state = goodState();
    change(state);
    const verdict = judge([...goodLines(), ...more].join("\n"), log, state, expected, [], false, undefined, looks);
    return verdict.checks.filter((c) => !c.ok).map((c) => c.id);
  };

  test("a request 3 s after an alert passes", () => expect(run([buzz(10000), request(12900)])).toEqual([]));
  test("5: one right after an alert", () => expect(run([buzz(10000), request(12000)])).toEqual(["5"]));
  test("5: one right before an alert of the clock", () => expect(run([request(9000), buzz(10000)])).toEqual(["5"]));
  test("one before the alert of a press, which nobody knows of before", () =>
    expect(run([request(9000), press(10000), buzz(10010)])).toEqual([]));
  test("or before Add set (hold UP)", () =>
    expect(run([request(9000), line("press", { view: "Overview", key: "menu", t: 10000 }), buzz(10010)])).toEqual([]));
  test("after the workout, or with an older upload going, an alert does not count", () => {
    expect(run([buzz(10000), request(10100, false), request(20000)])).toEqual([]);
    expect(run([buzz(10000), request(12000)], { ...live, uploadsMeanwhile: true })).toEqual([]);
  });
  test("8: a look that did not fit", () =>
    expect(run([request(1)], live, [null, "set 1 is not in Liftosaur"])).toEqual(["8"]));
  test("8: nothing was sent during the workout", () => expect(run([request(1, false)])).toEqual(["8"]));
  test("8: the phone's notes", () => {
    const typed = (notes: string) => (s: State) => {
      s.phoneNote = "mine";
      s.records[0].notes = notes;
    };
    expect(run([request(1)], live, [], typed("mine"))).toEqual([]);
    expect(run([request(1)], live, [], typed("from the watch"))).toEqual(["8"]);
  });
  test("without a live workout there is no check 8", () =>
    expect(judge(goodLines().join("\n"), log, goodState(), good, [], recorded).checks).toHaveLength(7));
});

test("a set missing on purpose", () => {
  expect(
    failing({
      state: (s) => (s.records[0].entries[0].warmups = []),
      expect: { ...good, missing: [{ exercise: 0, set: 0, warmup: true }] },
    })
  ).toEqual([]);
});

describe("7: the requests are the recorded ones", () => {
  const change = (at: number, entry: Partial<LogEntry>) => log.map((l, i) => (i === at ? { ...l, ...entry } : l));
  const body = (at: number, change: (b: any) => void) => {
    const b = JSON.parse(log[at].body!);
    change(b);
    return { body: JSON.stringify(b) };
  };
  const text = (now: LogEntry[], lines = goodLines()) =>
    judge(lines.join("\n"), now, goodState(), good, [], recorded).checks[6].text;

  test("nothing random is left", () => {
    expect(recorded.map((r) => r.path)).toEqual(["/history?cursor=end+1&limit=3", "/workout/start", "/workout/sets", "/workout/finish"]);
    expect(recorded[1]).toEqual({
      method: "POST",
      path: "/workout/start",
      headers: { "content-type": "application/json", "x-liftosaur-client": "nextset-watch/*", "x-liftosaur-device-id": "*" },
      body: { dayInWeek: 1, programId: "program", startTime: "start", week: 1 },
      fault: null,
    });
    expect(recorded[2].body).toEqual({ sets: [{ setId: "set 1" }, { setId: "set 2" }] });
    expect(recorded[3].body).toEqual({ endTime: "end", intervals: [["start", "end"]], startTime: "start" });
  });
  test("another run with other ids, times and key order is the same", () => {
    const lines = replace('"startTime":1000,"endTime":2000', '"startTime":5000,"endTime":6000')(goodLines());
    const other = JSON.parse(
      JSON.stringify(log)
        .replaceAll("2000001", "6000001")
        .replaceAll("2000000", "6000000")
        .replaceAll("1000000", "5000000")
        .replace("kqzmrt", "aaaaaa")
        .replace("prog-a", "prog-b")
    ) as LogEntry[];
    other[1].body = JSON.stringify(Object.fromEntries(Object.entries(JSON.parse(other[1].body!)).reverse()));
    const state = { ...goodState(), programId: "prog-b" };
    state.records[0].id = 5000000;
    expect(judge(lines.join("\n"), other, state, good, [], recorded).checks[6].text).toBe("4 requests as recorded");
  });
  test("equal requests without a connection count once", () => {
    const gone = { ...log[0], fault: "nophone" };
    const events = parse(goodLines().join("\n")).events;
    expect(record([gone, gone, gone, log[0]], events, "prog-a")).toHaveLength(2);
    expect(record([log[0], log[0]], events, "prog-a")).toHaveLength(2);
  });
  test("another order", () =>
    expect(text([log[0], log[2], log[1], log[3]])).toBe('request 2, body.dayInWeek: recorded 1, now nothing'));
  test("one field more in a body", () =>
    expect(text(change(3, body(3, (b) => (b.notes = "x"))))).toBe('request 4, body.notes: recorded nothing, now "x"'));
  test("one request more", () =>
    expect(text([...log, log[3]])).toBe("request 5: POST /workout/finish was sent and is not in the recording"));
  test("one request less", () => expect(text(log.slice(0, 3))).toBe("request 4: POST /workout/finish was recorded and not sent"));
  test("another set id", () =>
    expect(text([...log.slice(0, 3), log[2], log[3]].map((l, i) => (i === 3 ? { ...l, ...body(2, (b) => (b.sets[1].setId = "zzzzzz")) } : l)))).toContain("request 4"));
  test("one set id for two sets", () =>
    expect(text(change(2, body(2, (b) => (b.sets[1].setId = "kqzmrt"))))).toBe(
      'request 3, body.sets[1].setId: recorded "set 2", now "set 1"'
    ));
  test("a time that is not the session's", () =>
    expect(text(change(1, body(1, (b) => (b.startTime = 1000001))))).toBe(
      'request 2, body.startTime: recorded "start", now 1000001'
    ));
  test("another header", () =>
    expect(text(change(1, { headers: { ...headers, "x-new": "1" } }))).toBe('request 2, headers.x-new: recorded nothing, now "1"'));
  test("a missing file", () => expect(failing({ recording: undefined })).toEqual(["7"]));
  test("an empty one", () => expect(failing({ recording: [] })).toEqual(["7"]));
  test("none on purpose", () => expect(failing({ recording: false })).toEqual([]));
});

describe("4 of a random run: as with nothing going wrong", () => {
  const snapshot = (): Snapshot => ({ text: "Squat / 2x5 / 62.5kg", next: { week: 1, day: 2 }, records: goodState().records });
  const failed = (change: (real: Snapshot) => void = () => {}, replay: Partial<Replay> = {}) => {
    const real = snapshot();
    change(real);
    const replayed = { workouts: 1, problems: [], real, fresh: snapshot(), ...replay };
    const verdict = judge(goodLines().join("\n"), log, goodState(), { replay: true }, ["unused"], false, replayed);
    return verdict.checks.filter((c) => !c.ok).map((c) => c.id);
  };

  test("identical passes, unused faults and all", () => expect(failed()).toEqual([]));
  test("progressed twice", () => expect(failed((r) => (r.text = "Squat / 2x5 / 65kg"))).toEqual(["4"]));
  test("one workout missing", () => expect(failed((r) => (r.records = []))).toEqual(["4"]));
  test("one set with other reps", () => expect(failed((r) => (r.records[0].entries[0].sets[1] = lifted(4)))).toEqual(["4"]));
  test("uploaded in another order", () => expect(failed((r) => (r.next = { week: 1, day: 1 }))).toEqual(["4"]));
  test("Liftosaur refused the replay", () => expect(failed(undefined, { problems: ["x"] })).toEqual(["4"]));
  test("nothing to replay", () => expect(failed(undefined, { workouts: 0 })).toEqual(["4"]));
  test("no replay", () =>
    expect(judge(goodLines().join("\n"), log, goodState(), { replay: true }, [], false).checks[3].ok).toBe(false));
  test("a discarded workout is excused, a lost one is not", () => {
    const second = [
      line("press", { key: "start", view: "Exercise" }),
      line("logged", { session: "s2", ...values(0, false) }),
      line("commit", { domain: "active" }),
    ];
    const run = (...more: string[]) => {
      const lines = goodLines();
      lines.splice(10, 0, ...more);
      const replayed = { workouts: 1, problems: [], real: snapshot(), fresh: snapshot() };
      return judge(lines.join("\n"), log, goodState(), { replay: true }, [], false, replayed).checks[0].ok;
    };
    expect(run(...second, line("discarded", { session: "s2" }))).toBe(true);
    expect(run(...second)).toBe(false);
  });
});

describe("receive: the watch takes over from the phone", () => {
  const ids = ["wu", "s1a", "s1b"];
  const withIds = (state: State) => {
    const [entry] = state.records[0].entries;
    entry.warmups[0].id = ids[0];
    entry.sets[0].id = ids[1];
    entry.sets[1].id = ids[2];
  };
  const op = (index: number, set: LiftSet, gone = false, step = 9) => ({
    week: 1, day: 1, entryId: "squat_barbell", warmup: false, index, id: ids[index + 1], step, gone, set,
  });
  // The phone acts at step 9, after the watch's three sets; then the watch takes it over.
  const change = (more: object = {}) =>
    line("phonechange", { session: "s1", view: "Exercise", sinceKey: 5000, timed: false, t: 90000, ...more });
  const lines = (history: (l: string[]) => string[] = (l) => l, more: object = {}) => (l: string[]) => {
    const marked = l.map((x) => (x.startsWith("@logged") ? x.replace('"slot":', '"sid":null,"slot":') : x));
    return history([...marked.slice(0, 10), line("step", { i: 9 }), change(more), ...marked.slice(10)]);
  };
  const slot1 = (x: string) => x.startsWith("@set") && x.includes('"slot":1,');
  const reps = (n: number) => (l: string[]) => l.map((x) => (slot1(x) ? x.replace('"reps":5', '"reps":' + n) : x));
  const noSet = (l: string[]) => l.filter((x) => !slot1(x));
  const expected: Expect = { ...good, receive: true };
  const run = (state: (s: State) => void, l = lines(), e = expected) =>
    failing({ lines: l, state: (s) => (withIds(s), state(s)), expect: e, recording: false });
  const corrected = (s: State) => {
    s.phoneSets = [op(1, lifted(3))];
    sets(s)[1] = { ...lifted(3), id: "s1b" };
  };
  const removed = (s: State) => {
    s.phoneSets = [op(1, lifted(5), true)];
    sets(s).pop();
  };

  test("a correction both sides have", () => expect(run(corrected, lines(reps(3)))).toEqual([]));
  test("a correction the watch's history missed", () => expect(run(corrected)).toEqual(["3"]));
  test("the watch's value over the correction", () =>
    expect(run((s) => (s.phoneSets = [op(1, lifted(3))]))).toEqual(["1"]));
  test("a removed set is gone on both", () => expect(run(removed, lines(noSet))).toEqual([]));
  test("a removed set still in the watch's history", () => expect(run(removed)).toEqual(["3"]));
  test("a removed set still in Liftosaur", () =>
    expect(run((s) => (s.phoneSets = [op(1, lifted(5), true)]))).toEqual(["1", "2"]));
  test("the watch logs it again: its word is the last", () =>
    expect(run((s) => (s.phoneSets = [op(1, lifted(5), true, 2)]), lines((l) => [line("step", { i: 2 }), ...l]))).toEqual([]));
  test("sets are told apart by id once they have moved", () => {
    // The first working set removed: the second is at position 0 in Liftosaur, slot 1 on the watch.
    const moved = (s: State) => {
      s.phoneSets = [op(0, lifted(5), true)];
      sets(s).shift();
    };
    const history = (l: string[]) =>
      l.filter((x) => !(x.startsWith("@set") && x.includes('"slot":0,')))
        .map((x) => (slot1(x) ? x.replace('"slot":1,', '"sid":"s1b","slot":0,') : x));
    const stamped = (l: string[]) => [...l, line("sid", { session: "s1", entry: "e1", slot: 1, warmup: false, sid: "s1b" })];
    expect(run(moved, (l) => stamped(lines(history)(l)))).toEqual([]);
  });
  test("a typed value counts for a set logged after it", () => {
    const typedSet = (s: State) => {
      s.phoneTyped = [{ week: 1, day: 1, entryId: "squat_barbell", warmup: false, index: 1, id: "s1b", step: 1, reps: 3, weight: null }];
      sets(s)[1] = { ...lifted(3), id: "s1b" };
    };
    const early = (l: string[]) => [line("step", { i: 1 }), ...lines(reps(3))(l)];
    expect(run(typedSet, early)).toEqual([]);
    expect(run((s) => (typedSet(s), (sets(s)[1] = { ...lifted(5), id: "s1b" })), (l) => [line("step", { i: 1 }), ...lines()(l)])).toEqual(["1"]);
  });
  test("nothing under the thumb", () => {
    for (const more of [{ view: "SetEdit" }, { view: "Question" }, { sinceKey: 300 }, { timed: true }]) {
      expect(run(corrected, lines(reps(3), more))).toEqual(["9"]);
    }
  });
  test("no change seen at all", () => {
    const none = (l: string[]) => lines()(l).filter((x) => !x.startsWith("@phonechange"));
    expect(run(() => {}, none)).toEqual(["9"]);
  });
  test("no merge near an alert", () => {
    const buzzed = (l: string[]) => [...lines(reps(3))(l), line("request", { t: 1, active: true }), line("buzz", { t: 91000 })];
    expect(run(corrected, buzzed, { ...expected, live: true })).toEqual(["5"]);
  });
  test("a random run with a phone: one workout per workout saved", () => {
    const saved: Expect = { receive: true, saved: true };
    expect(run(() => {}, lines(), saved)).toEqual([]);
    expect(run((s) => s.records.push({ ...s.records[0], id: 5, entries: [] }), lines(), saved)).toEqual(["4"]);
  });

  describe("exercises added, removed and moved", () => {
    const addedSet = {
      session: "s1",
      entry: "e4",
      lift: "curl_added",
      sid: "c1",
      slot: 0,
      warmup: false,
      reps: 10,
      repsLeft: null,
      weight: "20kg",
      sec: null,
      secLeft: null,
    };
    const withAddedLog = (l: string[]) => {
      const base = lines()(l);
      const at = base.findIndex((x) => x.includes('"FinishChoice"'));
      const logSeq = [
        line("press", { key: "start", view: "Exercise" }),
        line("logged", addedSet),
        line("commit", { domain: "active" }),
      ];
      const end = base.findIndex((x) => x.startsWith("@state"));
      return [
        ...base.slice(0, at),
        ...logSeq,
        ...base.slice(at, end),
        line("set", { ...addedSet, name: "Bicep Curl", done: true }),
        ...base.slice(end),
      ];
    };
    const addInLift = (reps: number) => (s: State) => {
      s.records[0].entries.push({ entryId: "curl_added", warmups: [], sets: [{ ...lifted(reps, 20), id: "c1" }] });
    };

    test("an added exercise logged on the watch counts in checks 1 to 3", () => {
      expect(run(addInLift(10), withAddedLog)).toEqual([]);
      expect(run(() => {}, withAddedLog)).toEqual(["1", "3"]);
      expect(run(addInLift(8), withAddedLog)).toEqual(["1", "3"]);
      expect(run(addInLift(10))).toEqual(["2", "3"]);
    });

    test("an added exercise ticked on the phone must be in the watch's history", () => {
      const phoneAdded = (s: State) => {
        addInLift(10)(s);
        s.phoneSets = [
          { week: 1, day: 1, entryId: "curl_added", warmup: false, index: 0, id: "c1", step: 9, gone: false, set: lifted(10, 20) },
        ];
      };
      const withHistory = (l: string[]) => {
        const base = lines()(l);
        const end = base.findIndex((x) => x.startsWith("@state"));
        return [...base.slice(0, end), line("set", { ...addedSet, name: "Bicep Curl", done: true }), ...base.slice(end)];
      };
      expect(run(phoneAdded, withHistory)).toEqual([]);
      expect(run(phoneAdded)).toEqual(["3"]);
    });

    test("an exercise removed on the phone without watch-logged sets must not be in Liftosaur or watch history", () => {
      const removed = (s: State) => {
        s.plans[0].entries.push({ entryId: "bench_barbell", name: "Bench Press", sets: 1, warmups: 0 });
        s.phoneRemoved = [{ week: 1, day: 1, entryId: "bench_barbell", step: 9 }];
      };
      expect(run(removed)).toEqual([]);
      expect(
        run((s) => {
          removed(s);
          s.records[0].entries.push({ entryId: "bench_barbell", warmups: [], sets: [lifted(0, 0, false)] });
        })
      ).toEqual(["2"]);
      const keptOpen = (l: string[]) => {
        const base = lines()(l);
        const end = base.findIndex((x) => x.startsWith("@state"));
        const openBench = line("set", {
          session: "s1",
          entry: "e2",
          lift: "bench_barbell",
          name: "Bench Press",
          slot: 0,
          warmup: false,
          done: false,
          reps: null,
          repsLeft: null,
          weight: null,
          sec: null,
          secLeft: null,
        });
        return [...base.slice(0, end), openBench, ...base.slice(end)];
      };
      expect(run(removed, keptOpen)).toEqual(["3"]);
    });

    test("an exercise removed after sets were logged on the watch must stay in watch history", () => {
      const removedLogged = (s: State) => {
        s.phoneRemoved = [{ week: 1, day: 1, entryId: "squat_barbell", step: 9 }];
        s.records[0].entries = [{ entryId: "curl_added", warmups: [], sets: [{ ...lifted(10, 20), id: "c1" }] }];
        s.phoneSets = [
          { week: 1, day: 1, entryId: "curl_added", warmup: false, index: 0, id: "c1", step: 9, gone: false, set: lifted(10, 20) },
        ];
      };
      const withCurl = (l: string[]) => {
        const base = lines()(l);
        const end = base.findIndex((x) => x.startsWith("@state"));
        return [...base.slice(0, end), line("set", { ...addedSet, name: "Bicep Curl", done: true }), ...base.slice(end)];
      };
      const missingSquat: Expect = {
        ...expected,
        missing: [
          { exercise: 0, set: 0, warmup: true },
          { exercise: 0, set: 0 },
          { exercise: 0, set: 1 },
        ],
      };
      expect(run(removedLogged, withCurl, missingSquat)).toEqual([]);
      const droppedSquat = (l: string[]) => withCurl(l).filter((x) => !(x.startsWith("@set") && x.includes('"entry":"e1"')));
      expect(run(removedLogged, droppedSquat, missingSquat)).toEqual(["3"]);
    });

    test("9: a list change that opens FinishChoice fails check 9", () => {
      expect(run(() => {}, lines(undefined, { view: "FinishChoice" }))).toEqual(["9"]);
    });
  });
});
