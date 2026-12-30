// A watch that does everything right, over HTTP, against a server it starts itself:
//   bun bench/server/smoke.ts              also three random runs
//   bun bench/server/smoke.ts random 100   only random runs, seed 1 to 100
import { mkdtempSync, rmSync, writeFileSync } from "fs";
import { tmpdir } from "os";
import path from "path";
import { play } from "./player";

const port = process.env.BENCH_PORT || "8790";
const base = "http://127.0.0.1:" + port;
// This watch is not the app: it is compared with its own first run, not with bench/recordings.
const recordings = mkdtempSync(path.join(tmpdir(), "bench-smoke-"));
const server = Bun.spawn(["bun", path.join(import.meta.dir, "http.ts")], {
  env: { ...process.env, BENCH_PORT: port, BENCH_RECORDINGS: recordings },
  stdout: "pipe",
  stderr: "inherit",
});

async function ready(): Promise<void> {
  let output = "";
  for await (const chunk of server.stdout) {
    output += new TextDecoder().decode(chunk);
    if (output.includes("bench ready")) {
      return;
    }
  }
  throw new Error("The server did not start");
}

const control = async (method: string, route: string, body?: unknown): Promise<any> => {
  const text = typeof body === "string" ? body : body && JSON.stringify(body);
  return (await fetch(base + "/_bench" + route, { method, body: text })).json();
};

const line = (name: string, data: object = {}) => `@${name} ${JSON.stringify(data)}`;

// The requests of an upload (source/LiftosaurSync.mc), then the output the app would print.
async function workout(leaveOut: boolean, keep = false): Promise<any> {
  await control("POST", "/scenario", { name: "full" });
  const script = await control("GET", "/script");
  const api = async (method: string, route: string, body?: unknown): Promise<any> => {
    const reply = await fetch(base + "/api/v1" + route, {
      method,
      headers: {
        Authorization: "Bearer " + script.key,
        ...(body
          ? { "Content-Type": "application/json", "X-Liftosaur-Client": "nextset-watch/smoke", "X-Liftosaur-Device-Id": "smoke" }
          : {}),
      },
      body: body ? JSON.stringify(body) : undefined,
    });
    const parsed: any = await reply.json();
    if (!reply.ok) {
      throw new Error(`${method} ${route}: ${JSON.stringify(parsed)}`);
    }
    return parsed.data;
  };
  const next = (await api("GET", "/workout/next")).workout;
  const day = { programId: next.programId, week: next.dayData.week, dayInWeek: next.dayData.dayInWeek };
  // NextSet keeps whole seconds.
  const now = Math.floor(Date.now() / 1000) * 1000;
  const startTime = now - 600_000;
  const endTime = now;
  await api("GET", `/history?limit=3&cursor=${endTime + 1}`);
  const open = (await api("POST", "/workout/start", { ...day, startTime })).workout;

  const writes: object[] = [];
  const pressed: string[] = [];
  const history: string[] = [];
  open.entries.forEach((entry: any, e: number) => {
    const rows = [
      ...entry.warmupSets.map((set: any, i: number) => ({ set, slot: 100 + i, warmup: true })),
      ...entry.sets.map((set: any, i: number) => ({ set, slot: i, warmup: false })),
    ];
    for (const { set, slot, warmup } of rows) {
      const bodyweight = set.weight == null;
      writes.push({
        entryId: entry.entryId,
        setId: set.setId,
        completed: { reps: set.reps, weight: set.weight ?? "0kg" },
      });
      const values = {
        session: "s1",
        entry: "e" + (e + 1),
        slot,
        warmup,
        reps: set.reps,
        repsLeft: null,
        weight: bodyweight ? null : set.weight,
        sec: null,
        secLeft: null,
      };
      pressed.push(line("press", { key: "start", view: "Exercise" }), line("logged", values), line("commit", { domain: "active" }));
      history.push(line("set", { ...values, name: entry.name, done: true }));
    }
  });
  if (leaveOut) {
    writes.pop();
  }
  await api("POST", "/workout/sets", { sets: writes });
  await api("POST", "/workout/finish", { startTime, endTime, intervals: [[startTime, endTime]] });

  const output = [
    line("launch", { run: script.run, step: 0 }),
    ...pressed,
    line("session", { where: "history", id: "s1", ...day, day: day.dayInWeek, startTime: startTime / 1000, endTime: endTime / 1000 }),
    ...history,
    line("state", { view: "Summary" }),
    line("done"),
  ].join("\n");
  if (keep) {
    writeFileSync(path.join(recordings, "full.json"), JSON.stringify(await control("POST", "/recording", output)));
  }
  return control("POST", "/judge", output);
}

// The faults and the phone actions, over the control requests.
async function controls(): Promise<void> {
  await control("POST", "/scenario", { name: "full" });
  const script = await control("GET", "/script");
  const next = () => fetch(base + "/api/v1/workout/next", { headers: { Authorization: "Bearer " + script.key } });
  let step = 0;
  const act = async (...action: unknown[]) => {
    const reply = await control("POST", "/do", { run: script.run, step: step++, do: action });
    if (!reply.ok) {
      throw new Error(JSON.stringify(action) + ": " + reply.error);
    }
  };
  const expected: [string, number, string][] = [
    ["lost", 200, '{"_benchCode":-300}'],
    ["noreply", 200, '{"_benchCode":-300}'],
    ["nophone", 200, '{"_benchCode":-104}'],
    ["toobig", 200, '{"_benchCode":-402}'],
    ["nomemory", 200, '{"_benchCode":-403}'],
    ["cut", 200, '{"data":'],
    ["401", 401, '{"error":'],
    ["500", 500, '{"error":'],
    ["slow 100", 200, '{"data":'],
  ];
  for (const [what, status, start] of expected) {
    await act("fault", "GET /workout/next", what);
    const reply = await next();
    const body = await reply.text();
    if (reply.status !== status || !body.startsWith(start)) {
      throw new Error(`fault ${what}: ${reply.status} ${body.slice(0, 60)}`);
    }
  }
  await act("gone", "all");
  const gone = await (await next()).text();
  await act("back");
  const back = await (await next()).text();
  if (!gone.includes("-104") || !back.startsWith('{"data"')) {
    throw new Error("gone and back do not work");
  }
  for (const action of [
    ["offline"], ["online"], ["start"], ["sync"], ["tick", 0, 0], ["untick", 0, 0], ["type", 0, 0, 4, 55],
    ["correct", 0, 1, 4, null], ["swap", 0, "legPress", "leverageMachine"], ["addset", 0], ["delset", 0, 2],
    ["addexercise", "bicepCurl", "dumbbell"], ["delexercise", 3], ["move", 0, 2], ["finish"], ["program", "small"],
    ["start"], ["discard"],
  ]) {
    await act(...action);
  }
  // The same run and step again is answered, not done again.
  const again = await control("POST", "/do", { run: script.run, step: step - 1, do: ["discard"] });
  if (!again.ok) {
    throw new Error("A repeated step was done twice");
  }
}

async function randomRuns(count: number): Promise<boolean> {
  const started = Date.now();
  let passed = 0;
  for (let seed = 1; seed <= count; seed++) {
    try {
      const verdict = await play(base, "random-" + seed);
      if (verdict.ok) {
        passed++;
      } else {
        console.log(`FAIL random-${seed}: ` + JSON.stringify(verdict.checks.filter((c) => !c.ok)).slice(0, 600));
      }
    } catch (error) {
      console.log(`FAIL random-${seed}: ` + String((error as Error).message ?? error).slice(0, 600));
    }
  }
  const seconds = ((Date.now() - started) / 1000).toFixed(1);
  console.log(`${passed === count ? "ok  " : "FAIL"} ${passed} of ${count} random runs pass (${seconds} s)`);
  return passed === count;
}

async function fixed(): Promise<boolean> {
  await workout(false, true);
  const good = await workout(false);
  console.log(good.ok ? "ok   a perfect watch passes" : "FAIL a perfect watch: " + JSON.stringify(good.checks, null, 1));
  const bad = await workout(true);
  const caught = !bad.ok && ["1", "7"].every((id) => bad.checks.find((c: any) => c.id === id)?.ok === false);
  console.log(caught ? "ok   one set left out: checks 1 and 7 fail" : "FAIL one set left out: " + JSON.stringify(bad.checks, null, 1));
  await controls();
  console.log("ok   faults and phone actions");
  return good.ok && caught;
}

let failed = false;
try {
  await ready();
  if (process.argv[2] === "random") {
    failed = !(await randomRuns(Number(process.argv[3] || 100)));
  } else {
    const passed = await fixed();
    failed = !(await randomRuns(3)) || !passed;
  }
} catch (error) {
  console.log("FAIL " + ((error as Error).message ?? error));
  failed = true;
} finally {
  server.kill();
  await server.exited;
  rmSync(recordings, { recursive: true });
}
process.exit(failed ? 1 : 0);
