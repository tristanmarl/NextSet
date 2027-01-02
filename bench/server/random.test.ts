import { createHash } from "crypto";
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

test("the phone run of a seed: the same workouts, no crashes, phone changes between agreements", () => {
  let changes = 0;
  for (let seed = 1; seed <= 500; seed++) {
    const base = randomScenario(seed);
    const sync = randomScenario(seed, true);
    expect(sync.world).toEqual(base.world);
    expect(sync.steps.filter((s) => ["crash", "die", "quit"].includes(s[0]))).toEqual([["crash"]]);
    const days = (steps: unknown[][]) => steps.filter((s) => s[1] === "start").map((s) => s[2]);
    expect(days(sync.steps)).toEqual(days(base.steps));
    for (const i of sync.optional) {
      expect(["maybe", "do"]).toContain(sync.steps[i][0]);
    }
    sync.steps.forEach((s, i) => {
      if (s[1] === "maybe") {
        changes++;
        expect([sync.steps[i - 1][1], sync.steps[i + 2][1]]).toEqual(["agrees", "agrees"]);
      }
    });
  }
  expect(changes).toBeGreaterThan(100);
});

test("plain and -live seeds stay byte-identical", () => {
  const steps = [1, 17, 42].map((seed) => randomScenario(seed).steps);
  const hash = createHash("sha256").update(JSON.stringify(steps)).digest("hex");
  expect(hash).toBe("7247c8cd6dd8f8bfdd8bf42e9ac817ad60a5958c44aa429239e5733817fe5f5a");
});

test("the phone run of a seed also adds, removes and moves exercises safely", () => {
  const counts = { addopenexercise: 0, delopenexercise: 0, move: 0 };
  for (let seed = 1; seed <= 500; seed++) {
    const sync = randomScenario(seed, true);
    for (const s of sync.steps) {
      if (s[0] !== "do" || s[1] !== "maybe") {
        continue;
      }
      const action = s[2] as string;
      expect(["addexercise", "delexercise"]).not.toContain(action);
      if (action in counts) {
        counts[action as keyof typeof counts]++;
      }
      if (action === "move") {
        expect(s[3]).not.toBe(s[4]);
      }
    }
  }
  expect(counts.addopenexercise).toBeGreaterThan(20);
  expect(counts.delopenexercise).toBeGreaterThan(20);
  expect(counts.move).toBeGreaterThan(20);
});
