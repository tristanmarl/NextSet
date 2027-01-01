// One case per row marked "tested" in "What Liftosaur does", in the table's order.
import { UserDao } from "liftosaur/lambda/dao/userDao";
import { Progress_reindexEntries } from "liftosaur/src/models/progress";
import { check, done, ids, program, recorded, records, same, watch, weights, world } from "./tools";

export const cases: [string, () => Promise<void>][] = [
  ["start again with the same startTime returns the workout, another one is refused", async () => {
    const w = await world();
    const a = await watch(w);
    const again = await w.api("POST", "/workout/start", { ...a.day, startTime: a.startTime });
    same(again.status, 200, "repeated start");
    same(ids(again.workout, 0), ids({ entries: a.entries }, 0), "set ids");
    const other = await w.api("POST", "/workout/start", { ...a.day, startTime: a.startTime + 1 });
    same([other.status, other.code], [409, "workout_already_active"], "another startTime");
  }],

  ["set writes repeat, the last one wins, every reply is the whole workout", async () => {
    const w = await world();
    const a = await watch(w);
    const write = (reps: number) => a.post([{ setId: a.id(0, 0), completed: { reps, weight: "60kg" } }]);
    await write(5);
    await write(5);
    const last = await write(4);
    same(last.workout.entries[0].sets[0].completed.reps, 4, "reps");
    same(last.workout.entries.length, 3, "exercises in the reply");

    const names = ["Squat", "Bench Press", "Deadlift", "Overhead Press", "Bent Over Row", "Leg Press", "Lat Pulldown", "Bicep Curl", "Triceps Extension", "Seated Leg Curl"];
    for (const [count, kb] of [[5, 16], [10, 33]]) {
      const big = await world();
      const day = names.slice(0, count).map((n) => `${n} / 4x8 / 60kg / warmup: 2x5 50%`).join("\n");
      const b = await watch(big, await program(big, "Size " + count, day));
      const reply = await b.post([{ setId: b.id(0, 0), completed: { reps: 8, weight: "60kg" } }]);
      const size = reply.body.length / 1000;
      check(size > kb * 0.8 && size < kb * 1.2, `${count} exercises: ${size.toFixed(1)} KB, not about ${kb} KB`);
    }
  }],

  ["one unknown set id rejects the whole batch", async () => {
    const w = await world();
    const a = await watch(w);
    const completed = { reps: 5, weight: "60kg" };
    const reply = await a.post([{ setId: a.id(0, 0), completed }, { setId: "zzzzzz", completed }]);
    same(reply.code, "set_not_found", "reply");
    same(done(await a.current(), 0), [false, false], "sets");
  }],

  ["two writes at the same moment are both answered 200 and one is lost", async () => {
    const w = await world();
    const a = await watch(w);
    const db: any = w.di.dynamo;
    for (const name of ["get", "put", "update", "query", "batchGet", "batchPut", "transactWrite"]) {
      const original = db[name]?.bind(db);
      if (original) {
        db[name] = async (...args: unknown[]) => {
          await Bun.sleep(10);
          return original(...args);
        };
      }
    }
    const completed = { reps: 5, weight: "60kg" };
    for (let i = 0; i < 10; i++) {
      await a.post([{ setId: a.id(0, 0), completed: null }, { setId: a.id(0, 1), completed: null }]);
      const both = await Promise.all([0, 1].map((s) => a.post([{ setId: a.id(0, s), completed }])));
      same(both.map((r) => r.status), [200, 200], "both writes");
      if (done(await a.current(), 0).includes(false)) {
        return;
      }
    }
    check(false, "no write was lost in 10 tries");
  }],

  ["prompted variables: with the last open set and every RPE set, ignored on a completed one", async () => {
    const w = await world();
    const progress = "progress: custom(target+: 5) {~ state.target = state.target ~}";
    const a = await watch(w, await program(w, "Vars", `Squat / 2x5 / 100kg / ${progress}`));
    const completed = { reps: 5, weight: "100kg" };
    same((await a.post([{ setId: a.id(0, 0), completed }])).status, 200, "first set without");
    same((await a.post([{ setId: a.id(0, 1), completed }])).code, "missing_set_input", "last set without");
    same((await a.post([{ setId: a.id(0, 1), completed: { ...completed, userVars: { target: 7 } } }])).status, 200, "last set with");
    same((await a.post([{ setId: a.id(0, 1), completed: { ...completed, userVars: { target: 99 } } }])).status, 200, "again");
    await a.finish();
    const text = (await w.must("GET", "/programs/" + a.day.programId)).text;
    check(/target\+?: 7/.test(text), "the value was not kept: " + text);

    const rpe = await world();
    const b = await watch(rpe, await program(rpe, "Rpe", `Squat / 2x5 @8+ / 100kg / ${progress}`));
    same((await b.post([{ setId: b.id(0, 0), completed: { ...completed, rpe: 8 } }])).code, "missing_set_input", "RPE set without");
  }],

  ["a completed set can be changed and opened again", async () => {
    const w = await world();
    const a = await watch(w);
    const write = (completed: object | null) => a.post([{ setId: a.id(0, 0), completed }]);
    await write({ reps: 5, weight: "60kg" });
    const changed = (await write({ reps: 3, weight: "55kg", rpe: 9 })).workout.entries[0].sets[0].completed;
    same([changed.reps, changed.weight, changed.rpe], [3, "55kg", 9], "changed set");
    same((await write(null)).workout.entries[0].sets[0].completed, null, "opened set");
  }],

  ["a swapped exercise keeps entryId, set ids and finished sets", async () => {
    const w = await world();
    const a = await watch(w);
    await a.post([{ setId: a.id(0, 0), completed: { reps: 5, weight: "60kg" } }]);
    await w.phone("swap", [0, "legPress", "leverageMachine"]);
    const [before, after] = [a.entries[0], (await a.current()).entries[0]];
    same(after.entryId, before.entryId, "entryId");
    same(ids({ entries: [after] }, 0), ids({ entries: [before] }, 0), "set ids");
    same(after.sets[0].completed?.weight, "60kg", "finished set");
    check(after.name !== before.name && after.exerciseId !== before.exerciseId, "name and exerciseId did not change");
    check(after.sets[1].weight !== before.sets[1].weight, "the open weight did not change");
  }],

  ["added sets get new ids, removed ones disappear, ids move with the order", async () => {
    const w = await world();
    const a = await watch(w);
    const before = [0, 1].map((e) => ids({ entries: a.entries }, e));
    await w.phone("addset", [0]);
    const added = ids(await a.current(), 0);
    same(added.slice(0, 2), before[0], "old ids");
    check(added.length === 3 && !before.flat().includes(added[2]), "no new id");
    await w.phone("delset", [0, 2]);
    same(ids(await a.current(), 0), before[0], "after removing");
    await w.phone("move", [0, 1]);
    const moved = await a.current();
    same([ids(moved, 0), ids(moved, 1)], [before[1], before[0]], "after moving");
  }],

  ["adding a set to a doubled entryId is refused; programs and added exercises make none", async () => {
    const w = await world();
    const a = await watch(w);
    await w.sync();
    await w.phone("addexercise", ["squat", "barbell"]);
    const added = (await a.current()).entries;
    check(added[3].entryId !== added[0].entryId, "the added squat has the program squat's entryId");
    const twice = await w.api("POST", "/programs", { name: "Twice", text: "# Week 1\n## Day 1\nSquat / 2x5 / 100kg\nSquat / 2x5 / 80kg" });
    same(twice.status >= 400, true, "program with one exercise twice, refused");
    // Neither the phone nor the API makes such a pair: put one into the server's copy.
    const dao = new UserDao(w.di);
    const user = (await dao.getLimitedById(w.userId))!;
    await dao.applyStorageUpdate(
      user,
      (old: any) => {
        const open = old.progress[0];
        const squat = open.entries[0];
        const copy = { ...squat, sets: squat.sets.map((s: any, i: number) => ({ ...s, id: "doubl" + "ab"[i] })), warmupSets: [] };
        return { ...old, progress: [Progress_reindexEntries(open, [...open.entries, copy])] };
      },
      "bench"
    );
    const reply = await a.post([{ entryId: a.entries[0].entryId, setId: "kdmwpa", append: true, completed: { reps: 5, weight: "60kg" } }]);
    same([reply.status, reply.code], [409, "ambiguous_entry"], "append");
  }],

  ["a phone that is behind undoes a logged set by swapping or removing, not by other edits", async () => {
    // What the watch's first squat set is after a phone that did not see it does "change".
    const after = async (change: (w: Awaited<ReturnType<typeof world>>) => Promise<unknown>) => {
      const w = await world();
      const a = await watch(w);
      await w.sync();
      await w.tap("offline");
      await a.post([{ setId: a.id(0, 0), completed: { reps: 5, weight: "60kg" } }]);
      // Liftosaur compares timestamps: the phone's change has to come measurably after the write.
      await Bun.sleep(5);
      await change(w);
      await w.phone("online");
      const set = (await a.current()).entries.flatMap((e: any) => e.sets).find((s: any) => s.setId === a.id(0, 0));
      return set == null ? "gone" : set.completed ? "logged" : "open";
    };
    same(await after((w) => w.tap("swap", 0, "legPress", "leverageMachine")), "open", "swap");
    same(await after((w) => w.tap("delset", 0, 0)), "gone", "set removed");
    same(await after((w) => w.tap("delexercise", 0)), "gone", "exercise removed");
    same(await after((w) => w.edit((l) => l.p("entries").i(0).p("sets").i(1).p("reps").record(8))), "logged", "target edited");
    same(await after((w) => w.edit((l) => l.p("entries").i(0).p("notes").record("note"))), "logged", "note edited");
    same(await after((w) => w.tap("move", 0, 2)), "logged", "reordered");
    same(await after((w) => w.tap("addset", 0)), "logged", "set added");
    same(await after((w) => w.tap("tick", 0, 1)), "logged", "other set ticked");
  }],

  ["a phone that is behind and finishes stores its version, also after the watch finished", async () => {
    for (const watchFinishes of [false, true]) {
      // Its progression undoes the watch's only when the phone's finish changes the program, so
      // the phone has done the bench press itself. With nothing of its own the weights stay.
      for (const ownSets of [true, false]) {
        const w = await world();
        const a = await watch(w);
        await w.sync();
        await w.tap("offline");
        await a.log(0);
        if (watchFinishes) {
          same((await a.finish()).status, 200, "watch finish");
          same((await weights(w))[0], "62.5kg", "progression by the watch");
        }
        if (ownSets) {
          await w.tap("tick", 1, 0);
          await w.tap("tick", 1, 1);
        }
        await w.tap("finish");
        await w.phone("online");
        same((await records(w)).length, 1, "records");
        same(await recorded(w), [0, ownSets ? 2 : 0, 0], "sets in the record");
        same((await weights(w))[0], !ownSets && watchFinishes ? "62.5kg" : "60kg", "squat weight");
      }
    }
    // A tick syncs the phone first, and the finished workout is gone from it.
    const w = await world();
    const a = await watch(w);
    await w.sync();
    await a.log(0);
    await a.finish();
    await w.tap("tick", 1, 0);
    same(w.phoneState() ?? null, null, "workout on the phone");
    same((await recorded(w))[0], 2, "watch sets in the record");
  }],

  ["deleting a stale record and sending again is right for lp, not for a progression that adds", async () => {
    // "small": the squat has lp, the bench press adds to the program's weight.
    for (const watchFinishes of [true, false]) {
      const w = await world();
      const a = await watch(w);
      await w.sync();
      await w.tap("offline");
      const logBoth = async (session: typeof a) => {
        await session.log(0, { reps: 5, weight: "60kg" });
        await session.log(1, { reps: 8, weight: "40kg" });
      };
      await logBoth(a);
      if (watchFinishes) {
        same((await a.finish()).status, 200, "watch finish");
      }
      await w.tap("finish");
      await w.phone("online");
      same(await recorded(w), [0, 0, 0], "sets in the phone's record");
      same((await weights(w)).slice(0, 2), watchFinishes ? ["62.5kg", "42.5kg"] : ["60kg", "40kg"], "after the phone's finish");

      same((await w.api("DELETE", "/history/" + a.startTime)).status, 200, "delete");
      const again = await watch(w, w.programId, a.startTime);
      await logBoth(again);
      same((await again.finish()).status, 200, "finish again");
      same(await recorded(w), [2, 2, 0], "sets after sending again");
      same((await weights(w)).slice(0, 2), ["62.5kg", watchFinishes ? "45kg" : "42.5kg"], "after sending again");
    }
  }],

  ["the newest history record is about 400 bytes", async () => {
    const w = await world();
    const a = await watch(w);
    for (const e of [0, 1, 2]) {
      await a.log(e);
    }
    await a.finish();
    const reply = await w.api("GET", "/history?limit=1");
    check(reply.body.length > 250 && reply.body.length < 600, reply.body.length + " bytes");
  }],

  ["writing a record back restores sets only; sending it again progresses twice", async () => {
    // The bench press adds to the program's weight, so running it again shows. (lp would not: it
    // sets the weight from the lifted one.)
    const text = `# Week 1
## Day 1
Squat / 2x5 / 60kg / warmup: none / progress: lp(2.5kg)
Bench Press / 2x8 / 40kg / warmup: none / progress: custom() {~ if (completedReps >= reps) { weights += 2.5kg } ~}`;
    const fresh = async () => {
      const w = await world();
      await w.must("PUT", "/programs/" + w.programId, { text });
      await w.sync();
      return w;
    };
    const logBoth = async (a: Awaited<ReturnType<typeof watch>>) => {
      await a.log(0, { reps: 5, weight: "60kg" });
      await a.log(1, { reps: 8, weight: "40kg" });
    };
    const w = await fresh();
    const a = await watch(w);
    await w.sync();
    // The record as it should be, from a second world.
    const other = await fresh();
    const b = await watch(other, other.programId, a.startTime);
    await logBoth(b);
    await b.finish();
    const good = (await other.must("GET", "/history/" + a.startTime)).text;

    // The phone does the bench press itself and finishes without having seen the squats.
    await w.tap("offline");
    await a.log(0);
    await w.tap("tick", 1, 0);
    await w.tap("tick", 1, 1);
    await w.tap("finish");
    await w.phone("online");
    same(await recorded(w), [0, 2], "sets after the phone's finish");
    same(await weights(w), ["60kg", "42.5kg"], "weights after the phone's finish");

    same((await w.api("PUT", "/history/" + a.startTime, { text: good })).status, 200, "write back");
    same(await recorded(w), [2, 2], "sets after writing back");
    same(await weights(w), ["60kg", "42.5kg"], "weights after writing back");

    same((await w.api("DELETE", "/history/" + a.startTime)).status, 200, "delete");
    const again = await watch(w, w.programId, a.startTime);
    await logBoth(again);
    same((await again.finish()).status, 200, "finish again");
    same(await weights(w), ["62.5kg", "45kg"], "weights after sending again");
  }],

  ["a finished day can be started again: two records, weights up twice", async () => {
    const w = await world();
    for (const startTime of [Date.now() - 1_200_000, Date.now() - 600_000]) {
      const a = await watch(w, w.programId, startTime);
      await a.log(0);
      same((await a.finish()).status, 200, "finish");
    }
    same((await records(w)).length, 2, "records");
    same((await weights(w))[0], "65kg", "squat weight");
  }],

  ["typed values of an open set show only in loading.total", async () => {
    const w = await world();
    const a = await watch(w);
    const open = async (e: number) => (await a.current()).entries[e].sets[1];
    await w.phone("type", [0, 1, 4, 55]);
    let set = await open(0);
    same([set.weight, set.reps, set.completed], ["60kg", 5, null], "target");
    same([set.loading.total, set.loading.exact], ["55kg", true], "loading");
    await w.phone("type", [0, 1, null, 55.3]);
    set = await open(0);
    same(set.loading.exact, false, "exact for a weight the plates cannot make");
    await w.phone("type", [2, 1, 4, 20]);
    same((await open(2)).loading, null, "loading without equipment");
  }],

  ["a set completed without values gets the typed one, after an un-tick the old logged one", async () => {
    const w = await world();
    const a = await watch(w);
    const complete = async (s: number, completed: object | null) => {
      const set = (await a.post([{ setId: a.id(0, s), completed }])).workout.entries[0].sets[s];
      return set.completed && [set.completed.reps, set.completed.weight];
    };
    same(await complete(0, {}), [5, "60kg"], "nothing typed");
    await w.phone("type", [0, 1, 4, 55]);
    same(await complete(1, {}), [4, "55kg"], "typed");
    await complete(1, { reps: 3, weight: "50kg" });
    await complete(1, null);
    same(await complete(1, {}), [3, "50kg"], "after Delete");
    await w.phone("untick", [0, 1]);
    same(await complete(1, {}), [3, "50kg"], "after an un-tick");
  }],

  ["notes in the finish replace the phone's, without them they stay", async () => {
    for (const notes of [undefined, "from the watch"]) {
      const w = await world();
      const a = await watch(w);
      await w.sync();
      await w.edit((l) => l.p("notes").record("from the phone"));
      await w.edit((l) => l.p("entries").i(0).p("notes").record("on the squat"));
      await a.log(0);
      await a.finish(notes ? { notes } : {});
      const text = (await w.must("GET", "/history/" + a.startTime)).text;
      same(text.includes("// from the phone"), !notes, "phone note");
      same(text.includes("// from the watch"), !!notes, "watch note");
      check(text.includes("// on the squat"), "the exercise note is gone");
    }
  }],

  ["an added exercise without history has no reps or weight; one-sided needs repsLeft", async () => {
    const w = await world();
    const a = await watch(w);
    await w.sync();
    await w.phone("addexercise", ["bicepCurl", "dumbbell"]);
    const sets = (await a.current()).entries[3].sets;
    same([sets.length, sets[0].reps, sets[0].weight, sets[0].isUnilateral], [1, null, null, true], "the set");
    const completed = { reps: 10, weight: "10kg" };
    same((await a.post([{ setId: sets[0].setId, completed }])).code, "missing_set_input", "without repsLeft");
    same((await a.post([{ setId: sets[0].setId, completed: { ...completed, repsLeft: 10 } }])).status, 200, "with repsLeft");
  }],

  ["a set from the watch sets the rest timer on the phone", async () => {
    const w = await world();
    const a = await watch(w);
    await w.sync();
    same(w.phoneState().timerSince ?? null, null, "timer before");
    await a.post([{ setId: a.id(0, 0), completed: { reps: 5, weight: "60kg" } }]);
    await w.sync();
    check(w.phoneState().timerSince != null && w.phoneState().timer > 0, "no rest timer");
  }],

  ["after a finish: finish again 200, start 409, set write no_active_workout", async () => {
    const w = await world();
    const a = await watch(w);
    await a.log(0);
    same((await a.finish()).status, 200, "finish");
    same((await a.finish()).status, 200, "finish again");
    same((await w.api("POST", "/workout/start", { ...a.day, startTime: a.startTime })).code, "workout_start_time_taken", "start");
    same((await a.post([{ setId: a.id(0, 0), completed: null }])).code, "no_active_workout", "set write");
  }],

  ["DELETE /workout/current needs startTime in the body", async () => {
    const w = await world();
    const a = await watch(w);
    same((await w.api("DELETE", "/workout/current")).status, 400, "without body");
    same((await w.api("DELETE", "/workout/current", { startTime: a.startTime })).status, 200, "with body");
    same((await w.api("DELETE", "/workout/current", { startTime: a.startTime })).code, "no_active_workout", "again");
  }],

  ["set ids: the phone's own, an appended one as sent, stable after an edited target and an added warmup", async () => {
    const w = await world();
    const a = await watch(w);
    await w.sync();
    const phone = w.phoneState().entries[0];
    same(ids({ entries: a.entries }, 0), phone.sets.map((s: any) => s.id), "ids on the phone");
    await a.post([{ entryId: a.entries[0].entryId, setId: "kdmwpa", append: true, completed: { reps: 5, weight: "60kg" } }]);
    await w.phone("target", [0, 1, 6, 55]);
    await w.phone("addwarmup", [0]);
    const after = await a.current();
    same(ids(after, 0), [...ids({ entries: a.entries }, 0), "kdmwpa"], "set ids");
    same([after.entries[0].sets[1].reps, after.entries[0].sets[1].weight], [6, "55kg"], "new target");
    same(after.entries[0].warmupSets.length, 2, "warmups");
    await a.finish();
    const [record] = await records(w);
    same(record.entries[0].sets.map((s) => s.id), ids(after, 0), "ids in the history");
  }],

  ["an AMRAP set and an asked weight are refused without the value", async () => {
    const w = await world();
    for (const [line, missing] of [["Squat / 1x5+ / 60kg", { weight: "60kg" }], ["Squat / 1x5 / 60kg+", { reps: 5 }]] as const) {
      const a = await watch(w, await program(w, line, line + " / warmup: none"));
      same((await a.post([{ setId: a.id(0, 0), completed: missing }])).code, "missing_set_input", line);
      same((await w.api("DELETE", "/workout/current", { startTime: a.startTime })).status, 200, "delete");
    }
  }],
];
