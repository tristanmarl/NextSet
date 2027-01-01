// The control requests of bench/README.md and Liftosaur's /api/v1, on 127.0.0.1 only.
// One world at a time.
import { existsSync, readFileSync } from "fs";
import path from "path";
import { scenarios } from "../scenarios";
import type { Scenario } from "../scenarios/types";
import { applyFault, Faults } from "./faults";
import { judge } from "./judge";
import { compareAll, compareOpen } from "./live";
import { randomScenario } from "./random";
import { parse } from "./lines";
import { record } from "./recording";
import { replay } from "./replay";
import { createWorld, type World } from "./world";

// The repo's bench folder, set by build.ts.
declare const BENCH_DIR: string;
const recordings = process.env.BENCH_RECORDINGS || path.join(BENCH_DIR, "recordings");

type Run = {
  id: string;
  scenario: Scenario;
  world: World;
  faults: Faults;
  log: any[];
  done: Map<string, Promise<unknown>>;
  // What was wrong at each "shows" step, null when nothing was.
  looks: (string | null)[];
};
let run: Run | undefined;

const json = (value: unknown, status = 200) => Response.json(value, { status });
const failed = (error: string, status = 400) => json({ ok: false, error }, status);

// "random-17" is made from its seed. "random-17-live" is the same run with the live workout on,
// "random-17-sync" one with the watch taking over what the phone changes in it.
function find(name: string, without: number[]) {
  const seed = /^random-(\d+)(-live|-sync)?$/.exec(name);
  if (!seed) {
    return { scenario: scenarios.find((s) => s.name === name) };
  }
  const { steps, optional, ...random } = randomScenario(Number(seed[1]), seed[2] === "-sync");
  const left = new Set(without.filter((i) => optional.includes(i)));
  const live = seed[2] === "-live" ? { name, prefs: { liveSync: 1 } } : {};
  return { scenario: { ...random, ...live, steps: steps.filter((_, i) => !left.has(i)) }, optional };
}

async function newRun(name: string, without: number[] = []): Promise<Response> {
  const { scenario, optional } = find(name, without);
  if (!scenario) {
    return failed("Unknown scenario: " + name, 404);
  }
  run = {
    id: crypto.randomUUID().slice(0, 8),
    scenario,
    world: await createWorld(scenario.world),
    faults: new Faults(),
    log: [],
    done: new Map(),
    looks: [],
  };
  return json({ run: run.id, device: scenario.device ?? null, optional });
}

// How long the open workout may take to show what the watch has: "within seconds", with the app's
// 2 s and the 3 s around an alert. The robot gives a step 20 s.
const LOOK_MS = Number(process.env.BENCH_LOOK_MS || 12000);

async function look(current: Run, what: any): Promise<void> {
  const until = Date.now() + LOOK_MS;
  let problem: string | null;
  for (;;) {
    const { workout } = await current.world.api("GET", "/workout/current");
    problem = compareOpen(workout, what, current.world.phoneSets());
    if (!problem || Date.now() >= until) {
      break;
    }
    await Bun.sleep(250);
  }
  current.looks.push(problem);
}

// "again": the watch has not got there yet, the robot asks once more with its sets as they are then.
// "last": it gave up, check 8 reports what differs.
async function agrees(current: Run, what: any, last: boolean): Promise<unknown> {
  const { workout } = await current.world.api("GET", "/workout/current");
  const problem = compareAll(workout, what);
  if (problem && !last) {
    return { ok: true, again: problem };
  }
  current.looks.push(problem);
  return { ok: true };
}

async function act(current: Run, [name, ...args]: any[], step: number): Promise<unknown> {
  try {
    if (name === "fault") {
      current.faults.add(args[0], args[1], args[2]);
    } else if (name === "gone") {
      current.faults.cut(args[0]);
    } else if (name === "shows") {
      // Never an error: the run goes on, check 8 reports it.
      await look(current, args[0]);
    } else if (name === "back") {
      current.faults.back();
    } else if (name === "agrees") {
      return await agrees(current, args[0], args[1] === "last");
    } else if (name === "maybe") {
      // A random run does not know whether the phone has such a set.
      await current.world.phone(args[0], args.slice(1), step).catch(() => {});
    } else {
      await current.world.phone(name, args, step);
    }
    return { ok: true };
  } catch (error) {
    // The watch has not opened the workout yet: there is nothing on the phone to act on. The robot
    // asks again, and gives up after its 20 s.
    const message = String((error as Error).message ?? error);
    if (message === "The phone has no exercise" && !(await isOpen(current))) {
      return { ok: true, again: message };
    }
    return { ok: false, error: message };
  }
}

async function isOpen(current: Run): Promise<boolean> {
  try {
    const { workout } = await current.world.api("GET", "/workout/current");
    return workout != null;
  } catch {
    return false;
  }
}

function recorded(scenario: Scenario) {
  const file = path.join(recordings, scenario.name + ".json");
  if (scenario.recording === false) {
    return false;
  }
  return existsSync(file) ? JSON.parse(readFileSync(file, "utf8")) : undefined;
}

async function api(current: Run, request: Request, url: URL): Promise<Response> {
  const body = (await request.text()) || undefined;
  const path = url.pathname + url.search;
  const headers = Object.fromEntries(request.headers);
  const fault = current.faults.take(`${request.method} ${path.slice("/api/v1".length)}`);
  const entry: any = { time: Date.now(), method: request.method, path, body, fault: fault?.what };
  // Never the key: the log can be read.
  const { authorization, ...shown } = headers;
  entry.headers = shown;
  current.log.push(entry);
  const reply = await applyFault(fault, () => current.world.handle(request.method, path, headers, body));
  entry.status = reply.status;
  entry.size = reply.body.length;
  if (reply.delayMs) {
    await Bun.sleep(reply.delayMs);
  }
  return new Response(reply.body, { status: reply.status, headers: { "Content-Type": "application/json" } });
}

async function serve(request: Request): Promise<Response> {
  const url = new URL(request.url);
  const route = `${request.method} ${url.pathname}`;
  if (route === "GET /_bench/scenarios") {
    return json(scenarios.map((s) => ({ name: s.name, long: !!s.long })));
  }
  if (route === "POST /_bench/scenario") {
    const { name, without } = (await request.json()) as any;
    return newRun(name, without);
  }
  const current = run;
  if (!current) {
    return failed("No scenario is set up", 409);
  }
  if (url.pathname.startsWith("/api/v1/")) {
    return api(current, request, url);
  }
  switch (route) {
    case "GET /_bench/script":
      return json({
        run: current.id,
        key: current.world.key,
        prefs: current.scenario.prefs ?? {},
        steps: [...current.scenario.steps, ["dump"]],
      });
    case "POST /_bench/do": {
      const { run: id, step, do: action } = (await request.json()) as any;
      if (id !== current.id) {
        return failed("Another run", 409);
      }
      let reply = current.done.get(String(step));
      if (!reply) {
        reply = act(current, action, step);
        current.done.set(String(step), reply);
      }
      const result: any = await reply;
      if (result.again) {
        current.done.delete(String(step));
      }
      return json(result);
    }
    case "POST /_bench/judge": {
      const output = await request.text();
      const state = await current.world.state();
      const { expect } = current.scenario;
      // Into a world of its own: judging the same output twice gives the same.
      const replayed = expect.replay
        ? await replay(output, current.log, current.world, await createWorld(current.scenario.world))
        : undefined;
      return json(
        judge(output, current.log, state, expect, current.world.collision() ? [...current.faults.unused(), "the collision met no set write"] : current.faults.unused(), recorded(current.scenario), replayed, current.looks)
      );
    }
    case "POST /_bench/recording":
      return json(record(current.log, parse(await request.text()).events, current.world.programId));
    case "GET /_bench/log":
      return json(current.log);
    default:
      return failed("Unknown request: " + route, 404);
  }
}

const server = Bun.serve({
  hostname: "127.0.0.1",
  port: Number(process.env.BENCH_PORT || 8787),
  idleTimeout: 255,
  fetch: (request) =>
    serve(request).catch((error) => {
      console.error(error);
      return failed(String(error.message ?? error), 500);
    }),
});
console.log("bench ready on " + server.port);
