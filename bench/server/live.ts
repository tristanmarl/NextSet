// Pure: what the open workout in Liftosaur has to show during a live workout (the step
// ["do", "shows"] of bench/README.md), and what differs.
import type { PhoneSet } from "./judge";

// What the watch has logged: per exercise [slot, reps, weight, rpe], warmups from slot 100.
// "counts": per exercise [warmups, working sets], for compareAll.
// "ids": Liftosaur's entry id per exercise of the watch, in the watch's order.
export type Logged = {
  day: number;
  sets: [number, number | null, string | null, number | null][][];
  counts?: [number, number][];
  ids?: (string | null)[];
};

const number = (weight: unknown) => Math.abs(parseFloat(String(weight ?? 0))) || 0;

// The step ["do", "agrees"]: watch and Liftosaur have the same sets, done and open, with the same
// values, whoever made them. With ids, exercises are matched by id and their order is compared;
// an exercise only the watch has (removed on the phone, with sets logged on the watch) is not a
// difference, one that only Liftosaur has is.
export function compareAll(workout: any, what: Logged): string | null {
  const values = compareOpen(workout, what, []);
  if (values) {
    return values;
  }
  const there = workout.entries.map((e: any) => [e.warmupSets.length, e.sets.length]);
  if (what.ids == null) {
    return JSON.stringify(there) === JSON.stringify(what.counts)
      ? null
      : `sets per exercise: ${JSON.stringify(what.counts)} on the watch, ${JSON.stringify(there)} in Liftosaur`;
  }
  const liftIds: string[] = workout.entries.map((e: any) => e.entryId);
  const missing = liftIds.filter((id) => !what.ids!.includes(id));
  if (missing.length) {
    return `exercise ${missing[0]} is in Liftosaur, not on the watch`;
  }
  const liftSet = new Set(liftIds);
  // Only an exercise with working sets logged on the watch stays after the phone removes it.
  const extra = what.ids.findIndex(
    (id, i) => (id == null || !liftSet.has(id)) && !(what.sets[i] ?? []).some((s) => s[0] < 100)
  );
  if (extra >= 0) {
    return `exercise ${what.ids[extra] ?? extra} is on the watch, not in Liftosaur`;
  }
  const watchOrder = what.ids.filter((id): id is string => id != null && liftSet.has(id));
  if (JSON.stringify(watchOrder) !== JSON.stringify(liftIds)) {
    return `exercise order: ${JSON.stringify(watchOrder)} on the watch, ${JSON.stringify(liftIds)} in Liftosaur`;
  }
  const onWatch = workout.entries.map((e: any) => what.counts?.[what.ids!.indexOf(e.entryId)]);
  return JSON.stringify(there) === JSON.stringify(onWatch)
    ? null
    : `sets per exercise: ${JSON.stringify(onWatch)} on the watch, ${JSON.stringify(there)} in Liftosaur`;
}

// workout: "workout" of GET /workout/current. what: "none" (nothing is open), "untouched" (only what
// the phone ticked is done) or the watch's sets. Sets the phone's user touched are left to the judge.
export function compareOpen(workout: any, what: "none" | "untouched" | Logged, phone: PhoneSet[]): string | null {
  if (what === "none") {
    return workout == null ? null : "a workout is open";
  }
  if (workout == null) {
    return "no workout is open";
  }
  const day = workout.dayData.dayInWeek;
  if (what !== "untouched" && day !== what.day) {
    return `day ${day} is open, the watch is on day ${what.day}`;
  }
  const problems: string[] = [];
  workout.entries.forEach((entry: any, e: number) => {
    const watchSets =
      what === "untouched"
        ? []
        : what.ids != null
          ? (what.sets[what.ids.indexOf(entry.entryId)] ?? [])
          : (what.sets[e] ?? []);
    const watch = new Map(watchSets.map((s) => [s[0], s]));
    const open = new Map<number, any>([
      ...entry.warmupSets.map((s: any, i: number) => [100 + i, s] as [number, any]),
      ...entry.sets.map((s: any, i: number) => [i, s] as [number, any]),
    ]);
    for (const slot of new Set([...watch.keys(), ...open.keys()])) {
      const id = open.get(slot)?.setId;
      const touched = (p: PhoneSet) =>
        p.id != null && id != null ? p.id === id : !p.warmup && p.index === slot;
      if (phone.some((p) => p.day === day && p.entryId === entry.entryId && touched(p))) {
        continue;
      }
      const logged = watch.get(slot);
      const there = open.get(slot)?.completed;
      const at = `exercise ${e} ${slot >= 100 ? "warmup " + (slot - 99) : "set " + (slot + 1)}`;
      if (!logged !== !there) {
        problems.push(`${at} is ${there ? "done in Liftosaur, not on the watch" : "not in Liftosaur"}`);
      } else if (logged) {
        const [, reps, weight, rpe] = logged;
        if ((reps != null && there.reps !== reps) || (!(reps == null && weight == null) && number(there.weight) !== number(weight)) || (rpe != null && there.rpe !== rpe)) {
          problems.push(
            `${at}: ${reps} x ${weight}${rpe == null ? "" : " @" + rpe} on the watch, ${there.reps} x ${there.weight}${there.rpe == null ? "" : " @" + there.rpe} in Liftosaur`
          );
        }
      }
    }
  });
  return problems.length ? problems.slice(0, 4).join(", ") : null;
}
