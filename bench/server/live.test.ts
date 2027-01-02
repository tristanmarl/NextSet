import { expect, test } from "bun:test";
import type { PhoneSet } from "./judge";
import { compareAll, compareOpen, type Logged } from "./live";

const set = (reps?: number, weight = "60kg", rpe: number | null = null) => ({
  completed: reps == null ? null : { reps, weight, rpe },
});
const workout = (...sets: object[]) => ({
  dayData: { dayInWeek: 1 },
  entries: [{ entryId: "squat", warmupSets: [set(5, "30kg")], sets }],
});
const watch: Logged = { day: 1, sets: [[[100, 5, "30kg", null], [0, 5, "60kg", 8]]] };
const ticked: PhoneSet = { week: 1, day: 1, entryId: "squat", warmup: false, index: 1, gone: false, set: {} as any };

test("what the watch has is there", () => {
  expect(compareOpen(workout(set(5, "60kg", 8), set()), watch, [])).toBeNull();
  // Without a weight the watch says nothing and Liftosaur 0kg.
  expect(compareOpen(workout(set(5, "0kg")), { day: 1, sets: [[[100, 5, "30kg", null], [0, 5, null, null]]] }, [])).toBeNull();
});

test("what differs", () => {
  expect(compareOpen(null, watch, [])).toBe("no workout is open");
  expect(compareOpen(workout(), { ...watch, day: 2 }, [])).toContain("day 1 is open");
  expect(compareOpen(workout(set()), watch, [])).toBe("exercise 0 set 1 is not in Liftosaur");
  expect(compareOpen(workout(set(5, "60kg", 8), set(5)), watch, [])).toContain("set 2 is done in Liftosaur");
  expect(compareOpen(workout(set(4, "60kg", 8)), watch, [])).toContain("4 x 60kg @8 in Liftosaur");
  expect(compareOpen(workout(set(5, "60kg")), watch, [])).toContain("set 1");
});

test("the phone's sets, an untouched workout, none", () => {
  expect(compareOpen(workout(set(5, "60kg", 8), set(5)), watch, [ticked])).toBeNull();
  expect(compareOpen(workout(set(), set(5)), "untouched", [ticked])).toContain("warmup 1 is done");
  expect(compareOpen(null, "none", [])).toBeNull();
  expect(compareOpen(workout(), "none", [])).toBe("a workout is open");
});

test("a set the phone touched is found by its id after it moved", () => {
  const moved = { ...ticked, id: "abc", index: 5 };
  expect(compareOpen(workout(set(5, "60kg", 8), { ...set(5), setId: "abc" }), watch, [moved])).toBeNull();
});

test("agrees: done sets and the number of sets", () => {
  const both = { ...watch, counts: [[1, 2]] as [number, number][] };
  expect(compareAll(workout(set(5, "60kg", 8), set()), both)).toBeNull();
  expect(compareAll(workout(set(5, "60kg", 8), set(5)), both)).toContain("done in Liftosaur");
  expect(compareAll(workout(set(5, "60kg", 8), set(), set()), both)).toContain("sets per exercise");
});

test("a timed set: the watch holds no weight for it", () => {
  const held: Logged = { day: 1, sets: [[[100, 5, "30kg", null], [0, null, null, null]]], counts: [[1, 1]] };
  expect(compareOpen(workout(set(1, "20kg")), held, [])).toBeNull();
  expect(compareAll(workout(set(1, "20kg")), held)).toBeNull();
  // Any other set's weight still counts.
  expect(compareOpen(workout(set(5, "20kg")), { day: 1, sets: [[[100, 5, "30kg", null], [0, 5, null, null]]] }, [])).toContain("set 1");
});

test("with ids: exercises are matched by id after reorder, add and remove", () => {
  const two = {
    dayData: { dayInWeek: 1 },
    entries: [
      { entryId: "bench", warmupSets: [], sets: [set(8, "40kg")] },
      { entryId: "squat", warmupSets: [set(5, "30kg")], sets: [set(5, "60kg", 8), set()] },
    ],
  };
  const onWatch: Logged = {
    day: 1,
    ids: ["bench", "squat"],
    sets: [[[0, 8, "40kg", null]], [[100, 5, "30kg", null], [0, 5, "60kg", 8]]],
    counts: [[0, 1], [1, 2]],
  };
  expect(compareOpen(two, onWatch, [])).toBeNull();
  expect(compareAll(two, onWatch)).toBeNull();

  // Wrong order: shows matches by id, agrees catches the order difference.
  const wrongOrder: Logged = {
    day: 1,
    ids: ["squat", "bench"],
    sets: [onWatch.sets[1], onWatch.sets[0]],
    counts: [onWatch.counts![1], onWatch.counts![0]],
  };
  expect(compareOpen(two, wrongOrder, [])).toBeNull();
  expect(compareAll(two, wrongOrder)).toContain("exercise order");

  // Exercise only Liftosaur has: agrees fails; shows passes while its sets are open.
  const extraInLift = {
    ...two,
    entries: [...two.entries, { entryId: "curl", warmupSets: [], sets: [set()] }],
  };
  expect(compareOpen(extraInLift, onWatch, [])).toBeNull();
  expect(compareAll(extraInLift, onWatch)).toContain("curl");

  // Exercise only the watch has with logged working sets (removed on phone): not a difference.
  const keptRemoved: Logged = {
    day: 1,
    ids: ["bench", "removed", "squat"],
    sets: [onWatch.sets[0], [[0, 6, "0kg", null]], onWatch.sets[1]],
    counts: [onWatch.counts![0], [0, 1], onWatch.counts![1]],
  };
  expect(compareOpen(two, keptRemoved, [])).toBeNull();
  expect(compareAll(two, keptRemoved)).toBeNull();

  // Exercise only the watch has with no logged working sets: agrees fails.
  const unremovedEmpty: Logged = {
    day: 1,
    ids: ["bench", "removed", "squat"],
    sets: [onWatch.sets[0], [], onWatch.sets[1]],
    counts: [onWatch.counts![0], [0, 2], onWatch.counts![1]],
  };
  expect(compareAll(two, unremovedEmpty)).toContain("removed");
});
