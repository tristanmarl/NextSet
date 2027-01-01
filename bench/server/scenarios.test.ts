import { expect, test } from "bun:test";
import { scenarios } from "../scenarios";
import { programs } from "./programs";

test("scenarios have names of their own, a program and the weights they expect", () => {
  expect(new Set(scenarios.map((s) => s.name)).size).toBe(scenarios.length);
  for (const s of scenarios) {
    expect(programs[s.world.program]).toBeDefined();
    expect(s.expect.advanced === 0 || !!s.expect.weights).toBe(true);
    // A recording is the app without the live workout: none with it on, and none for the sweeps.
    expect(s.recording === false).toBe(!!(s.expect.sweep || s.expect.live));
    expect([1, 2].includes(s.prefs?.liveSync as number)).toBe(!!s.expect.live);
    expect(s.prefs?.liveSync === 2).toBe(!!s.expect.receive);
  }
});
