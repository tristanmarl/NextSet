import { expect, test } from "bun:test";
import { randomScenario } from "./random";

test("a seed gives the same run every time, other seeds other runs", () => {
  expect(randomScenario(17)).toEqual(randomScenario(17));
  expect(new Set(Array.from({ length: 50 }, (_, i) => JSON.stringify(randomScenario(i).steps))).size).toBeGreaterThan(45);
});

test("only the steps between start and end can be left out, and they are all harmless to leave out", () => {
  for (let seed = 1; seed <= 2000; seed++) {
    const { steps, optional, world } = randomScenario(seed);
    for (const i of optional) {
      expect(["maybe", "do", "crash", "die", "quit"]).toContain(steps[i][0]);
    }
    // The end: connection back, no more crashes, save, upload.
    expect(steps.slice(-4).map((s) => s.join())).toEqual(["do,back", "crash", "maybe,save", "lifter,upload"]);
    expect(optional.at(-1)).toBe(steps.length - 5);
    // No day twice.
    const days = steps.filter((s) => s[1] === "start").map((s) => s[2]);
    expect(new Set(days).size).toBe(days.length);
    for (const s of steps.filter((s) => s[1] === "fault" && ["toobig", "nomemory"].includes(s[3] as string))) {
      expect(["POST /workout/sets", "POST /workout/finish"]).toContain(s[2] as string);
    }
    expect(world.text).toContain("# Week 2");
  }
});
