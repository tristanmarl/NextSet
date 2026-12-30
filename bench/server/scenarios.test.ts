import { expect, test } from "bun:test";
import { scenarios } from "../scenarios";
import { programs } from "./programs";

test("scenarios have names of their own, a program and the weights they expect", () => {
  expect(new Set(scenarios.map((s) => s.name)).size).toBe(scenarios.length);
  for (const s of scenarios) {
    expect(programs[s.world.program]).toBeDefined();
    expect(s.expect.advanced === 0 || !!s.expect.weights).toBe(true);
    // Only the sweeps go without a recording.
    expect(s.recording === false).toBe(!!s.expect.sweep);
  }
});
