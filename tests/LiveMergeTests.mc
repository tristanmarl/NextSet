import Toybox.Lang;
import Toybox.Test;

// LiveMerge, LiveLogic.rekey and what step 2 adds to sending. Replies are built like Liftosaur's.
module LiveMergeTests {

    const STARTED = 1790752141;
    const NOW = 1790752400;

    function set(id as String, weight as String?, reps as Number) as Dictionary {
        return {"setId" => id, "isWarmup" => false, "reps" => reps, "minReps" => null,
            "isAmrap" => false, "weight" => weight, "logRpe" => false, "askWeight" => false,
            "isUnilateral" => false, "timer" => 90, "setTimer" => null, "completed" => null,
            "loading" => null};
    }

    function warmupSet(id as String, weight as String, reps as Number) as Dictionary {
        var result = set(id, weight, reps);
        result["isWarmup"] = true;
        return result;
    }

    function entry(id as String, name as String, sets as Array, warmups as Array) as Dictionary {
        return {"entryId" => id, "exerciseId" => name, "name" => name, "equipment" => "cable",
            "superset" => null, "promptedVars" => [], "warmupSets" => warmups, "sets" => sets};
    }

    function reply(entries as Array) as Dictionary {
        return {"data" => {"workout" => {"programId" => "x0001xxx", "programName" => "P",
            "dayName" => "Day A", "dayData" => {"day" => 1, "week" => 1, "dayInWeek" => 1},
            "startTime" => STARTED.toLong() * 1000, "entries" => entries}}};
    }

    // Row (warmup w1, sets a1 a2 a3 of 60kg x 10) and Press (b1 b2 of 40kg x 8).
    function day() as Dictionary {
        return reply([
            entry("row", "Row", [set("a1", "60kg", 10), set("a2", "60kg", 10),
                set("a3", "60kg", 10)], [warmupSet("w1", "30kg", 5)]),
            entry("press", "Press", [set("b1", "40kg", 8), set("b2", "40kg", 8)], [])]);
    }

    function setOf(value as Dictionary, entryIndex as Number, index as Number) as Dictionary {
        var data = (value["data"] as Dictionary)["workout"] as Dictionary;
        return ((data["entries"] as Array)[entryIndex]["sets"] as Array)[index] as Dictionary;
    }

    function entriesOf(value as Dictionary) as Array {
        return ((value["data"] as Dictionary)["workout"] as Dictionary)["entries"] as Array;
    }

    function tick(value as Dictionary, entryIndex as Number, index as Number, weight as String,
                  reps as Number) as Void {
        var target = setOf(value, entryIndex, index);
        target["completed"] = {"reps" => reps, "weight" => weight, "rpe" => null};
    }

    // A session started from the first reply, its record, and the ids stamped by a first merge.
    function start(first as Dictionary) as Dictionary {
        var copy = Fuzz.copy(first) as Dictionary;
        var routine = Catalog.parseRoutine(copy, 1, 1) as Dictionary;
        var session = Catalog.createSession(routine["id"] as String, "session-1", 1, STARTED,
            null, {"routines" => [routine]}) as Dictionary;
        var record = LiveLogic.open(session, first, Liftosaur.LIVE_OPEN) as Dictionary;
        var seen = {};
        var merged = mergeWithCache(session, record, first, seen, null);
        return {"session" => merged["session"], "record" => merged["record"], "seen" => seen};
    }

    function merge(session as Dictionary, record as Dictionary, response as Dictionary,
                   seen as Dictionary) as Dictionary? {
        return mergeWithCache(session, record, response, seen, null);
    }

    function reduceAll(response as Dictionary, record as Dictionary,
                       session as Dictionary?) as Array? {
        var copy = Fuzz.copy(response) as Dictionary;
        var looks = LiveMerge.reduce(copy, record, session);
        if (looks == null) {
            return null;
        }
        var items = looks as Array;
        for (var i = 0; i < items.size(); i += LiveMerge.REDUCE_PART) {
            LiveMerge.reducePart(copy, items, i, LiveMerge.REDUCE_PART);
        }
        return items;
    }

    function collectStep(out as Dictionary, step as Dictionary?) as Boolean {
        if (step == null) {
            return false;
        }
        var moved = step["session"] != out["session"];
        out["session"] = step["session"];
        out["record"] = step["record"];
        var laps = out["laps"] as Array;
        laps.addAll(step["laps"] as Array);
        var changed = out["changed"] as Array;
        changed.addAll(step["changed"] as Array);
        if (step["notShown"] == true) {
            out["notShown"] = true;
        }
        return moved;
    }

    // Runs the full step 3 pipeline (reduce -> merge -> remove -> add -> recheck remove -> order).
    function mergeWithCache(session as Dictionary, record as Dictionary, response as Dictionary,
                            seen as Dictionary, cache as Dictionary?) as Dictionary? {
        var items = reduceAll(response, record, session);
        if (items == null) {
            return null;
        }
        var out = {"session" => session, "record" => record, "laps" => [], "changed" => [],
            "notShown" => false};
        collectStep(out, LiveMerge.merge(out["session"] as Dictionary, out["record"] as Dictionary,
            items as Array, seen, NOW, null));
        collectStep(out, LiveMerge.remove(out["session"] as Dictionary, out["record"] as Dictionary,
            items as Array, seen, NOW));
        var recheck = ((out["session"] as Dictionary)["exercises"] as Array).size() == 1;
        var addedAny = false;
        for (var i = 0; i < (items as Array).size(); i++) {
            var look = (items as Array)[i] as Array;
            if (look[0] == null && look[2] != null && look[1] != false) {
                if (collectStep(out, LiveMerge.add(out["session"] as Dictionary,
                        out["record"] as Dictionary, look, seen, NOW, cache, null))) {
                    addedAny = true;
                }
            }
        }
        if (recheck && addedAny) {
            collectStep(out, LiveMerge.remove(out["session"] as Dictionary,
                out["record"] as Dictionary, items as Array, seen, NOW));
        }
        collectStep(out, LiveMerge.reorder(out["session"] as Dictionary,
            out["record"] as Dictionary, items as Array));
        if (out["session"] == session && out["record"] == record && out["notShown"] != true) {
            return null;
        }
        return out;
    }

    // Merges and keeps the result in state; null when nothing changed.
    function apply(state as Dictionary, response as Dictionary) as Dictionary? {
        var result = mergeWithCache(state["session"] as Dictionary, state["record"] as Dictionary,
            response, state["seen"] as Dictionary, null);
        if (result != null) {
            state["session"] = result["session"];
            state["record"] = result["record"];
        }
        return result;
    }

    function exercise(state as Dictionary, index as Number) as Dictionary {
        return ((state["session"] as Dictionary)["exercises"] as Array)[index] as Dictionary;
    }

    function slot(state as Dictionary, index as Number, number as Number) as Dictionary {
        return Model.slotAt(exercise(state, index), number) as Dictionary;
    }

    function draft(state as Dictionary, index as Number, number as Number) as Dictionary {
        return slot(state, index, number)["draft"] as Dictionary;
    }

    function done(state as Dictionary, index as Number, number as Number) as Dictionary? {
        return slot(state, index, number)["completed"] as Dictionary?;
    }

    // The watch logs the set with its draft.
    function log(state as Dictionary, index as Number, number as Number, at as Number) as Void {
        var id = exercise(state, index)["entryId"] as String;
        state["session"] = SessionLogic.completeSet(state["session"] as Dictionary, id, number,
            draft(state, index, number), at) as Dictionary;
    }

    // Everything pending is sent and answered.
    function send(state as Dictionary) as Array {
        var session = state["session"] as Dictionary;
        var record = LiveLogic.rekey(session, state["record"] as Dictionary);
        var sent = {};
        var body = LiveLogic.body(session, record, LiveLogic.pending(session, record, []), sent);
        state["record"] = LiveLogic.confirm(record, sent);
        return body["sets"] as Array;
    }

    function pendingKeys(state as Dictionary) as Array {
        return LiveLogic.pending(state["session"] as Dictionary, state["record"] as Dictionary, []);
    }

    function textAt(state as Dictionary, key as String) as Object? {
        var row = ((state["record"] as Dictionary)["sets"] as Dictionary)[key];
        return row == null ? "none" : (row as Array)[1];
    }

    function rowById(rows as Array, id as String) as Dictionary? {
        return LiveLogicTests.rowFor(rows, id);
    }

    function valid(state as Dictionary) as Boolean {
        return Model.validStoredSession(state["session"], false) &&
            LiveLogic.validRecord(state["record"]);
    }

    (:test)
    function testFirstMergeAndSameReply(logger as Test.Logger) as Boolean {
        var state = start(day());
        Test.assert(valid(state));
        Test.assertEqual("a2", slot(state, 0, 1)["sid"]);
        Test.assertEqual("w1", slot(state, 0, Model.WARMUP_BASE)["sid"]);
        Test.assertEqual("b2", slot(state, 1, 1)["sid"]);
        Test.assert(apply(state, day()) == null);
        return true;
    }

    // The first merge stamps ids and changes nothing on the screen.
    (:test)
    function testFirstMergeIsInvisible(logger as Test.Logger) as Boolean {
        var copy = day();
        var routine = Catalog.parseRoutine(copy, 1, 1) as Dictionary;
        var session = Catalog.createSession(routine["id"] as String, "session-1", 1, STARTED,
            null, {"routines" => [routine]}) as Dictionary;
        var record = LiveLogic.open(session, day(), Liftosaur.LIVE_OPEN) as Dictionary;
        var result = merge(session, record, day(), {}) as Dictionary;
        Test.assertEqual(0, (result["changed"] as Array).size());
        Test.assertEqual(0, (result["laps"] as Array).size());
        Test.assert(result["notShown"] != true);
        return true;
    }

    (:test)
    function testNewTargetAndCarriedWeight(logger as Test.Logger) as Boolean {
        var state = start(day());
        // A carried weight on a2 and a3, the lifter's own reps on a3.
        state["session"] = SessionLogic.updateDraft(state["session"] as Dictionary, "e1", 0,
            "load100", 6500) as Dictionary;
        state["session"] = SessionLogic.updateDraft(state["session"] as Dictionary, "e1", 2,
            "reps", 7) as Dictionary;
        Test.assert(draft(state, 0, 1)["ownLoad"] == null);
        var next = day();
        for (var i = 0; i < 3; i++) {
            setOf(next, 0, i)["weight"] = "62.5kg";
            setOf(next, 0, i)["reps"] = 12;
        }
        var result = apply(state, next) as Dictionary;
        Test.assert(valid(state));
        Test.assertEqual("e1", (result["changed"] as Array)[0]);
        // a1 was changed on the watch: its weight stays, the reps follow.
        Test.assertEqual(6500, draft(state, 0, 0)["load100"]);
        Test.assertEqual(12, draft(state, 0, 0)["reps"]);
        // Carried weights are replaced.
        Test.assertEqual(6250, draft(state, 0, 1)["load100"]);
        Test.assertEqual(7, draft(state, 0, 2)["reps"]);
        Test.assertEqual(6250, (exercise(state, 0)["planTargets"] as Array)[1]["load100"]);
        Test.assert(apply(state, next) == null);
        return true;
    }

    (:test)
    function testTypedWeight(logger as Test.Logger) as Boolean {
        var state = start(day());
        state["session"] = SessionLogic.updateDraft(state["session"] as Dictionary, "e2", 1,
            "load100", 4500) as Dictionary;
        var next = day();
        for (var i = 0; i < 2; i++) {
            setOf(next, 1, i)["loading"] = {"exact" => true, "total" => "42.5kg"};
        }
        apply(state, next);
        Test.assertEqual(4250, draft(state, 1, 0)["load100"]);
        Test.assert(draft(state, 1, 0)["ownLoad"] == null);
        Test.assertEqual(4500, draft(state, 1, 1)["load100"]);
        Test.assert(apply(state, next) == null);
        // Not exact plates: nothing to show.
        var odd = day();
        setOf(odd, 0, 0)["loading"] = {"exact" => false, "total" => "59kg"};
        Test.assert(LiveMerge.typedLoad(setOf(odd, 0, 0)) == null);
        return true;
    }

    (:test)
    function testTickedOnThePhone(logger as Test.Logger) as Boolean {
        var state = start(day());
        log(state, 0, 0, STARTED + 10);
        send(state);
        var next = day();
        tick(next, 0, 0, "60kg", 10);
        tick(next, 0, 1, "65kg", 9);
        var rest = (state["session"] as Dictionary)["rest"];
        var result = apply(state, next) as Dictionary;
        Test.assert(valid(state));
        var phone = done(state, 0, 1) as Dictionary;
        Test.assertEqual(6500, phone["load100"]);
        Test.assertEqual(9, phone["reps"]);
        Test.assertEqual(true, phone["phone"]);
        Test.assertEqual(NOW, phone["completedAt"]);
        Test.assertEqual(1, (result["laps"] as Array).size());
        Test.assertEqual(2, ((result["laps"] as Array)[0] as Array)[1]["set"]);
        // No rest starts, none ends.
        Test.assertEqual(rest, (state["session"] as Dictionary)["rest"]);
        Test.assertEqual(0, pendingKeys(state).size());
        Test.assert(apply(state, next) == null);
        // Corrected on the watch, it is no longer the phone's.
        state["session"] = SessionLogic.correctSet(state["session"] as Dictionary, "e1", 1,
            {"load100" => 6600, "reps" => 9}, NOW) as Dictionary;
        Test.assert((done(state, 0, 1) as Dictionary)["phone"] == null);
        return true;
    }

    (:test)
    function testPhoneOpensItsOwnSet(logger as Test.Logger) as Boolean {
        var state = start(day());
        var next = day();
        tick(next, 0, 0, "65kg", 9);
        apply(state, next);
        var result = apply(state, day()) as Dictionary;
        Test.assert(valid(state));
        Test.assert(done(state, 0, 0) == null);
        Test.assertEqual(6500, draft(state, 0, 0)["load100"]);
        Test.assertEqual(true, draft(state, 0, 0)["ownLoad"]);
        Test.assertEqual(1, ((result["laps"] as Array)[0] as Array)[1]["void"]);
        Test.assert((state["session"] as Dictionary)["lastCompleted"] == null);
        Test.assert(apply(state, day()) == null);
        return true;
    }

    (:test)
    function testOtherValues(logger as Test.Logger) as Boolean {
        var state = start(day());
        log(state, 0, 0, STARTED + 10);
        send(state);
        var next = day();
        tick(next, 0, 0, "57.5kg", 8);
        var result = apply(state, next) as Dictionary;
        Test.assertEqual(5750, (done(state, 0, 0) as Dictionary)["load100"]);
        Test.assertEqual(8, (done(state, 0, 0) as Dictionary)["reps"]);
        Test.assertEqual(1, (result["laps"] as Array).size());
        Test.assertEqual(0, pendingKeys(state).size());
        Test.assert(apply(state, next) == null);
        // Changed on both, the watch's not confirmed yet: the watch's stays and is sent.
        state["session"] = SessionLogic.correctSet(state["session"] as Dictionary, "e1", 0,
            {"load100" => 7000, "reps" => 5}, STARTED + 20) as Dictionary;
        var other = day();
        tick(other, 0, 0, "50kg", 3);
        apply(state, other);
        Test.assertEqual(7000, (done(state, 0, 0) as Dictionary)["load100"]);
        var rows = send(state);
        Test.assertEqual("70kg", (rowById(rows, "a1") as Dictionary)["completed"]["weight"]);
        return true;
    }

    // Logged offline, ticked on the phone with other values: the watch's win, and are sent whole.
    (:test)
    function testBothLoggedUnsent(logger as Test.Logger) as Boolean {
        var state = start(day());
        log(state, 0, 0, STARTED + 10);
        var next = day();
        tick(next, 0, 0, "50kg", 3);
        apply(state, next);
        Test.assertEqual(6000, (done(state, 0, 0) as Dictionary)["load100"]);
        var completed = (rowById(send(state), "a1") as Dictionary)["completed"] as Dictionary;
        Test.assertEqual(10, completed["reps"]);
        Test.assertEqual("60kg", completed["weight"]);
        return true;
    }

    (:test)
    function testUnTickSigns(logger as Test.Logger) as Boolean {
        // Shown as logged, long ago, the only one: opened with its values in it.
        var state = start(day());
        log(state, 0, 0, NOW - 100);
        send(state);
        var shown = day();
        tick(shown, 0, 0, "60kg", 10);
        Test.assert(apply(state, shown) == null);
        var result = apply(state, day()) as Dictionary;
        Test.assert(valid(state));
        Test.assert(done(state, 0, 0) == null);
        Test.assertEqual(true, draft(state, 0, 0)["ownReps"]);
        Test.assertEqual(1, ((result["laps"] as Array)[0] as Array)[1]["void"]);
        Test.assert((state["session"] as Dictionary)["rest"] == null);
        Test.assertEqual(0, pendingKeys(state).size());
        Test.assert(apply(state, day()) == null);

        // Never shown, younger than 60 s, or two at once: a lost write, sent again.
        for (var variant = 0; variant < 3; variant++) {
            state = start(day());
            log(state, 0, 0, variant == 1 ? NOW - 30 : NOW - 100);
            log(state, 0, 1, variant == 1 ? NOW - 30 : NOW - 100);
            send(state);
            var both = day();
            tick(both, 0, 0, "60kg", 10);
            tick(both, 0, 1, "60kg", 10);
            if (variant != 0) {
                apply(state, both);
            }
            var lost = variant == 2 ? day() : both;
            if (variant != 2) {
                setOf(lost, 0, 0)["completed"] = null;
            }
            apply(state, lost);
            Test.assert(done(state, 0, 0) != null);
            Test.assertEqual(Liftosaur.LIVE_UNKNOWN, textAt(state, "e1|0"));
            var rows = send(state);
            Test.assert((rowById(rows, "a1") as Dictionary)["completed"] != null);
            Test.assert((rowById(rows, "a1") as Dictionary)["append"] == null);
        }
        return true;
    }

    // The exercise screen draws the active set anew each time: the next open one when the phone
    // removed the shown one, "done" (-1) when none is left. Exercises stay where they are.
    (:test)
    function testShownSetGone(logger as Test.Logger) as Boolean {
        var state = start(day());
        Test.assertEqual(0, SessionLogic.activeSlot(exercise(state, 1)));
        var next = day();
        (entriesOf(next)[1]["sets"] as Array).remove(setOf(next, 1, 0));
        apply(state, next);
        Test.assert(valid(state));
        Test.assertEqual(0, SessionLogic.activeSlot(exercise(state, 1)));
        Test.assertEqual("b2", slot(state, 1, 0)["sid"]);
        Test.assertEqual("e2", exercise(state, 1)["entryId"]);
        log(state, 1, 0, STARTED + 10);
        Test.assertEqual(-1, SessionLogic.activeSlot(exercise(state, 1)));
        return true;
    }

    (:test)
    function testRemovedSets(logger as Test.Logger) as Boolean {
        // Open: gone, and the ones behind move up.
        var state = start(day());
        log(state, 0, 2, STARTED + 10);
        send(state);
        var next = day();
        tick(next, 0, 2, "60kg", 10);
        (entriesOf(next)[0]["sets"] as Array).remove(setOf(next, 0, 1));
        var result = apply(state, next) as Dictionary;
        Test.assert(valid(state));
        Test.assertEqual(2, (exercise(state, 0)["slots"] as Array).size());
        Test.assertEqual("a3", slot(state, 0, 1)["sid"]);
        Test.assertEqual(1, (done(state, 0, 1) as Dictionary)["slot"]);
        Test.assertEqual(1, (state["session"] as Dictionary)["rest"]["slot"]);
        Test.assertEqual(1, (state["session"] as Dictionary)["lastCompleted"]["slot"]);
        Test.assertEqual(0, (result["laps"] as Array).size());
        Test.assert(apply(state, next) == null);

        // Logged and shown, long ago: gone here too.
        state = start(day());
        log(state, 0, 1, NOW - 100);
        send(state);
        var shown = day();
        tick(shown, 0, 1, "60kg", 10);
        apply(state, shown);
        var without = day();
        (entriesOf(without)[0]["sets"] as Array).remove(setOf(without, 0, 1));
        result = apply(state, without) as Dictionary;
        Test.assertEqual(2, (exercise(state, 0)["slots"] as Array).size());
        Test.assert(done(state, 0, 1) == null);
        Test.assertEqual(1, ((result["laps"] as Array)[0] as Array)[1]["void"]);
        Test.assert((state["session"] as Dictionary)["rest"] == null);

        // Never shown: stays in its place, is not sent, and the upload names it.
        state = start(day());
        log(state, 0, 1, NOW - 100);
        send(state);
        apply(state, without);
        Test.assert(valid(state));
        Test.assertEqual("a2", slot(state, 0, 1)["sid"]);
        Test.assert(done(state, 0, 1) != null);
        Test.assertEqual(Liftosaur.LIVE_GONE, textAt(state, "e1|1"));
        Test.assertEqual(0, pendingKeys(state).size());
        Test.assert(apply(state, without) == null);
        var finished = SessionLogic.copyDictionary(state["session"] as Dictionary);
        finished["status"] = "completed";
        finished["endedAt"] = NOW;
        var job = UploadLogic.makeJob(finished) as Dictionary;
        var record = LiveLogic.markDeleted(finished, state["record"] as Dictionary);
        var mapped = UploadLogic.mapLive(job, without, record);
        // Nothing else to upload, so no job; with another set, the exercise is named.
        log(state, 0, 0, NOW - 50);
        finished = SessionLogic.copyDictionary(state["session"] as Dictionary);
        finished["status"] = "completed";
        finished["endedAt"] = NOW;
        job = UploadLogic.makeJob(finished) as Dictionary;
        mapped = UploadLogic.mapLive(job, without, record) as Dictionary;
        Test.assertEqual("Row", (mapped["missed"] as Array)[0]);
        return true;
    }

    (:test)
    function testAddedOnTheWatch(logger as Test.Logger) as Boolean {
        var state = start(day());
        state["session"] = SessionLogic.addSet(state["session"] as Dictionary, "e2") as Dictionary;
        var added = slot(state, 1, 2)["sid"] as String;
        Test.assertEqual(6, added.length());
        Test.assert(draft(state, 1, 2)["ownLoad"] == null);
        state["record"] = LiveLogic.rekey(state["session"] as Dictionary,
            state["record"] as Dictionary);
        Test.assertEqual(Liftosaur.LIVE_NEW, textAt(state, "e2|2"));
        // Never sent while open, and a reply without it leaves it.
        Test.assertEqual(0, pendingKeys(state).size());
        Test.assert(apply(state, day()) == null);
        // A phone set goes in front of it.
        var next = day();
        (entriesOf(next)[1]["sets"] as Array).add(set("b3", "40kg", 8));
        apply(state, next);
        Test.assert(valid(state));
        Test.assertEqual("b3", slot(state, 1, 2)["sid"]);
        Test.assertEqual(added, slot(state, 1, 3)["sid"]);
        Test.assertEqual(Liftosaur.LIVE_NEW, textAt(state, "e2|3"));
        Test.assertEqual(3, ((state["record"] as Dictionary)["entries"] as Dictionary)["e2"][1]);
        // Logged: appended, once.
        log(state, 1, 3, NOW);
        var row = rowById(send(state), added) as Dictionary;
        Test.assertEqual(true, row["append"]);
        Test.assertEqual("40kg", row["completed"]["weight"]);
        Test.assertEqual(8, row["completed"]["reps"]);
        // Lost, not seen: appended again.
        apply(state, next);
        Test.assert(done(state, 1, 3) != null);
        Test.assertEqual(Liftosaur.LIVE_NEW, textAt(state, "e2|3"));
        row = rowById(send(state), added) as Dictionary;
        Test.assertEqual(true, row["append"]);
        return true;
    }

    (:test)
    function testNewInLiveUpload(logger as Test.Logger) as Boolean {
        var state = start(day());
        state["session"] = SessionLogic.addSet(state["session"] as Dictionary, "e2") as Dictionary;
        var added = slot(state, 1, 2)["sid"] as String;
        state["record"] = LiveLogic.rekey(state["session"] as Dictionary,
            state["record"] as Dictionary);
        log(state, 1, 2, STARTED + 10);
        var finished = SessionLogic.copyDictionary(state["session"] as Dictionary);
        finished["status"] = "completed";
        finished["endedAt"] = NOW;
        var record = LiveLogic.markDeleted(finished, state["record"] as Dictionary);
        Test.assertEqual(Liftosaur.LIVE_NEW,
            ((record["sets"] as Dictionary)["e2|2"] as Array)[1]);
        var mapped = UploadLogic.mapLive(UploadLogic.makeJob(finished) as Dictionary, day(),
            record) as Dictionary;
        var row = rowById((mapped["setsBody"] as Dictionary)["sets"] as Array, added) as Dictionary;
        Test.assertEqual(true, row["append"]);
        Test.assert(mapped["missed"] == null);
        return true;
    }

    (:test)
    function testUnknownSetAndWarmups(logger as Test.Logger) as Boolean {
        var state = start(day());
        log(state, 0, 0, STARTED + 10);
        var next = day();
        var sets = entriesOf(next)[0]["sets"] as Array;
        entriesOf(next)[0]["sets"] = [set("a0", "50kg", 12), sets[0], sets[1], sets[2]];
        var warmups = entriesOf(next)[0]["warmupSets"] as Array;
        warmups.add(warmupSet("w2", "45kg", 3));
        LiveLogicTests.put(warmups[0] as Object, "completed", {"reps" => 5, "weight" => "30kg"});
        var result = apply(state, next) as Dictionary;
        Test.assert(valid(state));
        Test.assertEqual("a0", slot(state, 0, 0)["sid"]);
        Test.assertEqual(5000, draft(state, 0, 0)["load100"]);
        Test.assertEqual(1, (done(state, 0, 1) as Dictionary)["slot"]);
        Test.assertEqual(1, (state["session"] as Dictionary)["rest"]["slot"]);
        Test.assertEqual(true, (done(state, 0, Model.WARMUP_BASE) as Dictionary)["phone"]);
        Test.assertEqual("w2", slot(state, 0, Model.WARMUP_BASE + 1)["sid"]);
        Test.assertEqual(4, exercise(state, 0)["plannedSetCount"]);
        Test.assertEqual(4, exercise(state, 0)["liftosaurPlannedSetCount"]);
        Test.assertEqual("e1", (result["changed"] as Array)[0]);
        Test.assert(apply(state, next) == null);
        return true;
    }

    (:test)
    function testTimedRunMovesAlong(logger as Test.Logger) as Boolean {
        var first = reply([entry("plank", "Plank", [timedSet("p1"), timedSet("p2")], [])]);
        var state = start(first);
        state["session"] = SessionLogic.startTimed(state["session"] as Dictionary, "e1", 1,
            STARTED + 10) as Dictionary;
        var next = reply([entry("plank", "Plank",
            [timedSet("p0"), timedSet("p1"), timedSet("p2")], [])]);
        apply(state, next);
        Test.assert(valid(state));
        Test.assertEqual(2, (state["session"] as Dictionary)["timedRun"]["slot"]);
        setOf(next, 0, 2)["completed"] = {"reps" => 1, "weight" => "0kg", "setTimer" => 33};
        apply(state, next);
        Test.assert(valid(state));
        Test.assert((state["session"] as Dictionary)["timedRun"] == null);
        Test.assertEqual(33, (done(state, 0, 2) as Dictionary)["durationSec"]);
        Test.assert(SessionLogic.lapPayload(exercise(state, 0), 2) != null);
        return true;
    }

    function timedSet(id as String) as Dictionary {
        var result = set(id, "0kg", 1);
        result["setTimer"] = 30;
        return result;
    }

    function swapped(name as String, weight as String, reps as Number) as Dictionary {
        var next = day();
        var target = entriesOf(next)[1] as Dictionary;
        target["name"] = name;
        target["exerciseId"] = name;
        target["equipment"] = "barbell";
        target["sets"] = [set("b1", weight, reps), set("b2", weight, reps)];
        return next;
    }

    (:test)
    function testSwap(logger as Test.Logger) as Boolean {
        var state = start(day());
        state["session"] = SessionLogic.updateDraft(state["session"] as Dictionary, "e2", 0,
            "load100", 4500) as Dictionary;
        var next = swapped("Dip", "20kg", 6);
        apply(state, next);
        Test.assert(valid(state));
        Test.assertEqual("Dip", exercise(state, 1)["name"]);
        Test.assertEqual("barbell", exercise(state, 1)["equipment"]);
        Test.assertEqual("e2", exercise(state, 1)["entryId"]);
        Test.assertEqual(2000, draft(state, 1, 0)["load100"]);
        Test.assertEqual("b1", slot(state, 1, 0)["sid"]);
        Test.assert(apply(state, next) == null);

        // A logged set keeps what was lifted, the open one changes.
        state = start(day());
        log(state, 1, 0, STARTED + 10);
        send(state);
        next = swapped("Dip", "20kg", 6);
        tick(next, 1, 0, "40kg", 8);
        apply(state, next);
        Test.assertEqual("Dip", exercise(state, 1)["name"]);
        Test.assertEqual(4000, (done(state, 1, 0) as Dictionary)["load100"]);
        Test.assertEqual(2000, draft(state, 1, 1)["load100"]);

        // Another type or unit with a logged set: the watch keeps its version.
        var others = [swapped("Dip", "20lb", 6), swapped("Dip", "0kg", 6)];
        for (var i = 0; i < others.size(); i++) {
            state = start(day());
            log(state, 1, 0, STARTED + 10);
            var result = apply(state, others[i] as Dictionary) as Dictionary;
            Test.assertEqual(true, result["notShown"]);
            Test.assertEqual("Press", exercise(state, 1)["name"]);
        }
        // Without a logged set the unit changes.
        state = start(day());
        apply(state, others[0] as Dictionary);
        Test.assert(valid(state));
        Test.assertEqual("lb", exercise(state, 1)["loadUnit"]);
        return true;
    }

    // A swap that also changes how many sets and warmups there are.
    (:test)
    function testSwapChangesSets(logger as Test.Logger) as Boolean {
        var state = start(day());
        log(state, 1, 0, STARTED + 10);
        send(state);
        var next = swapped("Dip", "20kg", 6);
        var target = entriesOf(next)[1] as Dictionary;
        target["sets"] = [set("b1", "40kg", 8), set("b3", "20kg", 6), set("b4", "20kg", 6)];
        target["warmupSets"] = [warmupSet("w3", "10kg", 5), warmupSet("w4", "15kg", 3)];
        tick(next, 1, 0, "40kg", 8);
        apply(state, next);
        Test.assert(valid(state));
        Test.assertEqual("Dip", exercise(state, 1)["name"]);
        Test.assertEqual(3, (exercise(state, 1)["slots"] as Array).size());
        Test.assertEqual(2, (exercise(state, 1)["warmupSlots"] as Array).size());
        Test.assertEqual(4000, (done(state, 1, 0) as Dictionary)["load100"]);
        Test.assertEqual("b3", slot(state, 1, 1)["sid"]);
        Test.assertEqual("w4", slot(state, 1, Model.WARMUP_BASE + 1)["sid"]);
        Test.assertEqual(3, ((state["record"] as Dictionary)["entries"] as Dictionary)["e2"][1]);
        Test.assert(apply(state, next) == null);
        return true;
    }

    // Sets added on the watch take the new exercise's values.
    (:test)
    function testSwapToTimedWithAddedSet(logger as Test.Logger) as Boolean {
        var state = start(day());
        state["session"] = SessionLogic.addSet(state["session"] as Dictionary, "e2") as Dictionary;
        var next = day();
        LiveLogicTests.put(entriesOf(next)[1] as Object, "sets", [timedSet("b1")]);
        apply(state, next);
        Test.assert(valid(state));
        Test.assertEqual("timed", exercise(state, 1)["loadType"]);
        Test.assertEqual(30, draft(state, 1, 1)["durationSec"]);
        return true;
    }

    (:test)
    function testSuperset(logger as Test.Logger) as Boolean {
        var first = day();
        entriesOf(first)[0]["superset"] = "ss";
        entriesOf(first)[1]["superset"] = "ss";
        var state = start(first);
        var next = Fuzz.copy(first) as Dictionary;
        tick(next, 0, 0, "60kg", 10);
        tick(next, 1, 0, "40kg", 8);
        var result = apply(state, next) as Dictionary;
        Test.assert(valid(state));
        Test.assertEqual("ss", exercise(state, 0)["superset"]);
        Test.assertEqual(2, (result["changed"] as Array).size());
        Test.assertEqual("e2", SessionLogic.supersetNext(state["session"] as Dictionary, "e1"));
        return true;
    }

    (:test)
    function testLimits(logger as Test.Logger) as Boolean {
        var state = start(day());
        var many = day();
        var sets = entriesOf(many)[0]["sets"] as Array;
        while (sets.size() <= Model.MAX_SETS) {
            sets.add(set("x" + sets.size().toString(), "60kg", 10));
        }
        var result = apply(state, many) as Dictionary;
        Test.assertEqual(true, result["notShown"]);
        Test.assertEqual(3, (exercise(state, 0)["slots"] as Array).size());

        // 60 working sets in the workout.
        var entries = [];
        for (var e = 0; e < 7; e++) {
            var list = [];
            for (var s = 0; s < (e < 6 ? 9 : 4); s++) {
                list.add(set("s" + e.toString() + "-" + s.toString(), "60kg", 10));
            }
            entries.add(entry("n" + e.toString(), "Lift " + e.toString(), list, []));
        }
        state = start(reply(entries));
        var more = Fuzz.copy(reply(entries)) as Dictionary;
        var last = entriesOf(more)[6]["sets"] as Array;
        last.add(set("s6-4", "60kg", 10));
        last.add(set("s6-5", "60kg", 10));
        last.add(set("s6-6", "60kg", 10));
        result = apply(state, more) as Dictionary;
        Test.assertEqual(true, result["notShown"]);
        Test.assertEqual(4, (exercise(state, 6)["slots"] as Array).size());
        Test.assert(valid(state));
        return true;
    }

    // The session is written first: the old record is put in the new order.
    (:test)
    function testRekeyAfterACrash(logger as Test.Logger) as Boolean {
        var state = start(day());
        log(state, 0, 2, STARTED + 10);
        send(state);
        var record = state["record"] as Dictionary;
        var next = day();
        tick(next, 0, 2, "60kg", 10);
        var sets = entriesOf(next)[0]["sets"] as Array;
        entriesOf(next)[0]["sets"] = [set("a0", "60kg", 10), sets[0], sets[2]];
        apply(state, next);
        var fresh = LiveLogic.rekey(state["session"] as Dictionary, record);
        var rows = fresh["sets"] as Dictionary;
        Test.assertEqual("a0", (rows["e1|0"] as Array)[0]);
        Test.assertEqual("a1", (rows["e1|1"] as Array)[0]);
        Test.assertEqual("a3", (rows["e1|2"] as Array)[0]);
        Test.assert(!rows.hasKey("e1|3"));
        Test.assert((rows["e1|2"] as Array)[1] != null);
        Test.assert(LiveLogic.validRecord(fresh));
        Test.assert(LiveLogic.rekey(state["session"] as Dictionary, fresh) == fresh);
        Test.assert(LiveLogic.rekey(state["session"] as Dictionary,
            state["record"] as Dictionary) == state["record"]);
        state["record"] = fresh;
        Test.assertEqual(0, pendingKeys(state).size());
        return true;
    }

    (:test)
    function testLeftOut(logger as Test.Logger) as Boolean {
        var first = day();
        setOf(first, 0, 1)["isAmrap"] = true;
        setOf(first, 0, 2)["askWeight"] = true;
        var state = start(first);
        for (var i = 0; i < 3; i++) {
            log(state, 0, i, STARTED + 10 + i);
        }
        state["session"] = SessionLogic.updateDraft(state["session"] as Dictionary, "e2", 0,
            "reps", 8) as Dictionary;
        log(state, 1, 0, STARTED + 20);
        state["session"] = SessionLogic.updateDraft(state["session"] as Dictionary, "e2", 1,
            "load100", 4250) as Dictionary;
        log(state, 1, 1, STARTED + 30);
        var rows = send(state);
        var unchanged = (rowById(rows, "a1") as Dictionary)["completed"] as Dictionary;
        Test.assert(!unchanged.hasKey("weight") && !unchanged.hasKey("reps"));
        var amrap = (rowById(rows, "a2") as Dictionary)["completed"] as Dictionary;
        Test.assert(!amrap.hasKey("weight") && amrap["reps"] == 10);
        var asks = (rowById(rows, "a3") as Dictionary)["completed"] as Dictionary;
        Test.assert(asks["weight"].equals("60kg") && !asks.hasKey("reps"));
        var own = (rowById(rows, "b1") as Dictionary)["completed"] as Dictionary;
        Test.assert(!own.hasKey("weight") && own["reps"] == 8);
        var heavier = (rowById(rows, "b2") as Dictionary)["completed"] as Dictionary;
        Test.assert(heavier["weight"].equals("42.5kg") && !heavier.hasKey("reps"));
        // A second write has every value.
        state["session"] = SessionLogic.correctSet(state["session"] as Dictionary, "e1", 0,
            {"load100" => 6000, "reps" => 11}, NOW) as Dictionary;
        var again = (rowById(send(state), "a1") as Dictionary)["completed"] as Dictionary;
        Test.assert(again["weight"].equals("60kg") && again["reps"] == 11);
        return true;
    }

    // A warmup is left out too, and without ids nothing is.
    (:test)
    function testNoIdsNothingChanges(logger as Test.Logger) as Boolean {
        var copy = day();
        var routine = Catalog.parseRoutine(copy, 1, 1) as Dictionary;
        var session = Catalog.createSession(routine["id"] as String, "session-1", 1, STARTED,
            null, {"routines" => [routine]}) as Dictionary;
        var state = {"session" => session,
            "record" => LiveLogic.open(session, day(), Liftosaur.LIVE_OPEN), "seen" => {}};
        state["session"] = SessionLogic.updateDraft(session, "e1", 0, "load100", 6500) as Dictionary;
        Test.assert(draft(state, 0, 0)["ownLoad"] == null);
        state["session"] = SessionLogic.addSet(state["session"] as Dictionary, "e1") as Dictionary;
        Test.assert(slot(state, 0, 3)["sid"] == null);
        log(state, 0, 0, STARTED + 10);
        var completed = (rowById(send(state), "a1") as Dictionary)["completed"] as Dictionary;
        Test.assert(completed.hasKey("weight") && completed.hasKey("reps"));
        Test.assert(LiveLogic.rekey(state["session"] as Dictionary,
            state["record"] as Dictionary) == state["record"]);
        return true;
    }

    // Only the RPE NextSet itself sent for a set without one is no change.
    (:test)
    function testDefaultRpe(logger as Test.Logger) as Boolean {
        var first = day();
        setOf(first, 1, 0)["logRpe"] = true;
        var state = start(first);
        log(state, 1, 0, STARTED + 10);
        log(state, 1, 1, STARTED + 20);
        send(state);
        var next = Fuzz.copy(first) as Dictionary;
        setOf(next, 1, 0)["completed"] = {"reps" => 8, "weight" => "40kg", "rpe" => 8};
        setOf(next, 1, 1)["completed"] = {"reps" => 8, "weight" => "40kg", "rpe" => null};
        Test.assert(apply(state, next) == null);
        // Added on the phone: the default's neighbour, and a set that does not ask for one.
        setOf(next, 1, 0)["completed"] = {"reps" => 8, "weight" => "40kg", "rpe" => 9};
        setOf(next, 1, 1)["completed"] = {"reps" => 8, "weight" => "40kg", "rpe" => 8};
        apply(state, next);
        Test.assertEqual(90, (done(state, 1, 0) as Dictionary)["rpe10"]);
        Test.assertEqual(80, (done(state, 1, 1) as Dictionary)["rpe10"]);
        Test.assertEqual(0, pendingKeys(state).size());
        return true;
    }

    // The reply to a set's own write does not count as having shown it: open later is a lost write.
    (:test)
    function testSentNotSeen(logger as Test.Logger) as Boolean {
        var state = start(day());
        log(state, 0, 0, STARTED + 10);
        var keys = pendingKeys(state);
        send(state);
        var own = day();
        tick(own, 0, 0, "60kg", 10);
        apply(state, own);
        LiveMerge.forgetSent(state["seen"] as Dictionary, state["record"] as Dictionary, keys);
        apply(state, day());
        Test.assert(done(state, 0, 0) != null);
        Test.assertEqual(1, pendingKeys(state).size());
        return true;
    }

    // What Liftosaur's phone can make of a reply that the watch cannot hold.
    (:test)
    function testUnreadableAndUnknown(logger as Test.Logger) as Boolean {
        var state = start(day());
        var next = day();
        tick(next, 0, 0, "60kg", 0);
        var result = apply(state, next) as Dictionary;
        Test.assertEqual(true, result["notShown"]);
        Test.assert(done(state, 0, 0) == null);
        Test.assert(valid(state));
        Test.assert(LiveMerge.reduce({"data" => 5}, state["record"] as Dictionary, null) == null);
        Test.assert(LiveMerge.reduce(null, state["record"] as Dictionary, null) == null);
        // An unusable unknown exercise is left out with notShown, leaving the session untouched.
        var added = day();
        entriesOf(added).add({"entryId" => "new", "name" => "Curl", "sets" => [{"reps" => null}]});
        var skipped = apply(state, added) as Dictionary;
        Test.assertEqual(true, skipped["notShown"]);
        Test.assertEqual(2, ((state["session"] as Dictionary)["exercises"] as Array).size());
        return true;
    }

    // ---- Step 3: added, removed, reordered, supersets, limits, pointers, rekey ----

    function curlEntry(id as String, weight as String?, reps as Number?) as Dictionary {
        var s1 = set(id + "1", weight, 1);
        s1["reps"] = reps;
        var s2 = set(id + "2", weight, 1);
        s2["reps"] = reps;
        var item = entry(id, "Bicep Curl", [s1, s2], [warmupSet(id + "w", "10kg", 5)]);
        item["equipment"] = "dumbbell";
        return item;
    }

    // Added exercise: new entryId, lastEntry, cache prefill, ticked sets with laps, inserted in order.
    (:test)
    function testAddedExercise(logger as Test.Logger) as Boolean {
        var state = start(day());
        var curl = curlEntry("curl", null, null);
        // First working set already ticked on the phone.
        var curlSet = (curl["sets"] as Array)[0] as Dictionary;
        curlSet["completed"] = {"reps" => 12, "weight" => "15kg", "rpe" => null};
        var next = day();
        var list = entriesOf(next);
        // Insert Curl between Row and Press.
        var workout = (next["data"] as Dictionary)["workout"] as Dictionary;
        workout["entries"] = [list[0], curl, list[1]];
        var id = Catalog.liftExerciseId("Bicep Curl-Bicep Curl", "dumbbell");
        var cache = {id => {"exerciseId" => id, "loadType" => "weight", "unit" => "kg",
            "sets" => [[0, 1500, 12, null], [1, 1750, 10, null]]}};
        var result = mergeWithCache(state["session"] as Dictionary, state["record"] as Dictionary,
            next, state["seen"] as Dictionary, cache) as Dictionary;
        state["session"] = result["session"];
        state["record"] = result["record"];
        Test.assert(valid(state));
        Test.assertEqual(3, ((state["session"] as Dictionary)["exercises"] as Array).size());
        Test.assertEqual("e3", exercise(state, 1)["entryId"]);
        Test.assertEqual("Bicep Curl", exercise(state, 1)["name"]);
        Test.assertEqual(3, (state["session"] as Dictionary)["lastEntry"]);
        Test.assertEqual(true, (done(state, 1, 0) as Dictionary)["phone"]);
        Test.assertEqual(1500, (done(state, 1, 0) as Dictionary)["load100"]);
        Test.assertEqual(12, (done(state, 1, 0) as Dictionary)["reps"]);
        // Open set 1 took its weight and reps from the watch's own cache.
        Test.assertEqual(1750, draft(state, 1, 1)["load100"]);
        Test.assertEqual(10, draft(state, 1, 1)["reps"]);
        Test.assert(exercise(state, 1)["askLoad"] == null);
        Test.assert(exercise(state, 1)["askReps"] == null);
        Test.assertEqual("curl1", slot(state, 1, 0)["sid"]);
        Test.assertEqual("curlw", slot(state, 1, Model.WARMUP_BASE)["sid"]);
        Test.assertEqual(1, (result["laps"] as Array).size());
        Test.assertEqual(0, pendingKeys(state).size());
        Test.assert(apply(state, next) == null);
        return true;
    }

    // Removed exercise without watch-logged working sets goes, along with phone-ticked sets and
    // logged warmups (void laps); lastEntry keeps the removed entryId from being reused.
    (:test)
    function testRemovedExerciseWithoutWatchSets(logger as Test.Logger) as Boolean {
        var state = start(day());
        // Watch logs a warmup of Row, phone ticks working set 0 of Row; no watch working set.
        log(state, 0, Model.WARMUP_BASE, STARTED + 10);
        var withTick = day();
        tick(withTick, 0, 0, "60kg", 10);
        apply(state, withTick);
        // Remove Row from the reply, keeping only Press.
        var without = reply([entriesOf(day())[1]]);
        var result = apply(state, without) as Dictionary;
        Test.assert(valid(state));
        Test.assertEqual(1, ((state["session"] as Dictionary)["exercises"] as Array).size());
        Test.assertEqual("e2", exercise(state, 0)["entryId"]);
        Test.assertEqual(2, (state["session"] as Dictionary)["lastEntry"]);
        // Both the phone-ticked working set and the watch-logged warmup get void laps.
        var laps = result["laps"] as Array;
        Test.assertEqual(2, laps.size());
        Test.assertEqual(1, (laps[0] as Array)[1]["void"]);
        Test.assertEqual(1, (laps[1] as Array)[1]["void"]);
        Test.assert(!((state["record"] as Dictionary)["entries"] as Dictionary).hasKey("e1"));
        Test.assertEqual(0, LiveLogic.entryKeys((state["record"] as Dictionary)["sets"] as Dictionary,
            "e1").size());
        Test.assert(apply(state, without) == null);
        // Adding a new exercise next gets e3, never reusing e1 or e2.
        var added = reply([entriesOf(day())[1], curlEntry("curl", "15kg", 10)]);
        apply(state, added);
        Test.assertEqual("e3", exercise(state, 1)["entryId"]);
        Test.assertEqual(3, (state["session"] as Dictionary)["lastEntry"]);
        return true;
    }

    // Removed exercise with watch-logged sets stays as LIVE_GONE, drops open/phone sets, keeps its
    // record entry, never sends again, and comes back to life if a later reply brings it back.
    (:test)
    function testRemovedExerciseWithWatchSetsAndBack(logger as Test.Logger) as Boolean {
        var state = start(day());
        // Row: watch logs warmup + set 1; phone ticks set 0; set 2 stays open.
        log(state, 0, Model.WARMUP_BASE, STARTED + 10);
        log(state, 0, 1, STARTED + 20);
        send(state);
        var withTick = day();
        tick(withTick, 0, 0, "60kg", 10);
        tick(withTick, 0, 1, "60kg", 10);
        apply(state, withTick);
        var without = reply([entriesOf(day())[1]]);
        var result = apply(state, without) as Dictionary;
        Test.assert(valid(state));
        Test.assertEqual(2, ((state["session"] as Dictionary)["exercises"] as Array).size());
        Test.assertEqual(1, (exercise(state, 0)["slots"] as Array).size());
        Test.assertEqual("a2", slot(state, 0, 0)["sid"]);
        Test.assertEqual(0, (done(state, 0, 0) as Dictionary)["slot"]);
        Test.assertEqual(1, (exercise(state, 0)["warmupSlots"] as Array).size());
        Test.assertEqual(Liftosaur.LIVE_GONE, textAt(state, "e1|0"));
        Test.assertEqual(Liftosaur.LIVE_GONE, textAt(state, "e1|100"));
        Test.assert(((state["record"] as Dictionary)["entries"] as Dictionary).hasKey("e1"));
        // Void lap for the dropped phone-ticked set 0.
        Test.assertEqual(1, (result["laps"] as Array).size());
        Test.assertEqual(1, ((result["laps"] as Array)[0] as Array)[1]["void"]);
        // Never sent again while gone, and idempotent on repeat reply.
        Test.assertEqual(0, pendingKeys(state).size());
        Test.assert(apply(state, without) == null);

        // Back in a later reply (by set id / Liftosaur entry id): becomes a live exercise again.
        var back = day();
        var rowSets = entriesOf(back)[0]["sets"] as Array;
        entriesOf(back)[0]["sets"] = [rowSets[1], set("a4", "60kg", 10)];
        // Warmup w1 returns ticked as watch logged it -> confirmed; a2 returns open -> resent.
        var wu = (entriesOf(back)[0]["warmupSets"] as Array)[0] as Dictionary;
        wu["completed"] = {"reps" => 5, "weight" => "30kg", "rpe" => null};
        apply(state, back);
        Test.assert(valid(state));
        Test.assertEqual(2, ((state["session"] as Dictionary)["exercises"] as Array).size());
        Test.assertEqual("e1", exercise(state, 0)["entryId"]);
        Test.assertEqual(2, (exercise(state, 0)["slots"] as Array).size());
        // a2 came back open in Liftosaur -> LIVE_UNKNOWN (pending); w1 came back matching -> confirmed.
        Test.assertEqual(Liftosaur.LIVE_UNKNOWN, textAt(state, "e1|0"));
        Test.assertEqual("5|3000|||", textAt(state, "e1|100"));
        Test.assertEqual(1, pendingKeys(state).size());
        Test.assert(apply(state, back) == null);
        return true;
    }

    // Last exercise removed: refused with notShown; removed AND replaced in the same reply: succeeds.
    (:test)
    function testLastExerciseRemovedAndReplaced(logger as Test.Logger) as Boolean {
        var one = reply([entriesOf(day())[0]]);
        var state = start(one);
        var empty = reply([]);
        var refused = apply(state, empty) as Dictionary;
        Test.assertEqual(true, refused["notShown"]);
        Test.assertEqual(1, ((state["session"] as Dictionary)["exercises"] as Array).size());
        Test.assertEqual("Row", exercise(state, 0)["name"]);
        // Repeat empty reply keeps session and record identical.
        var again = merge(state["session"] as Dictionary, state["record"] as Dictionary,
            empty, state["seen"] as Dictionary) as Dictionary;
        Test.assert(again["session"] == state["session"]);
        Test.assert(again["record"] == state["record"]);

        // Phone removes the last exercise and adds another in the same reply.
        var replaced = reply([curlEntry("curl", "15kg", 10)]);
        var swapped = apply(state, replaced) as Dictionary;
        Test.assert(valid(state));
        Test.assertEqual(false, swapped["notShown"]);
        Test.assertEqual(1, ((state["session"] as Dictionary)["exercises"] as Array).size());
        Test.assertEqual("Bicep Curl", exercise(state, 0)["name"]);
        Test.assertEqual("e2", exercise(state, 0)["entryId"]);
        Test.assert(apply(state, replaced) == null);
        return true;
    }

    // Known entry without working sets or unusable counts as present and is left alone.
    (:test)
    function testSetlessAndUnusableCountAsPresent(logger as Test.Logger) as Boolean {
        var state = start(day());
        var setless = day();
        entriesOf(setless)[1]["sets"] = [];
        Test.assert(apply(state, setless) == null);
        Test.assertEqual(2, ((state["session"] as Dictionary)["exercises"] as Array).size());
        Test.assertEqual(2, (exercise(state, 1)["slots"] as Array).size());

        var bad = day();
        entriesOf(bad)[1]["sets"] = [set("b1", "40kg", 8), set("b2", "40lb", 8)];
        var result = apply(state, bad) as Dictionary;
        Test.assertEqual(true, result["notShown"]);
        Test.assertEqual(2, ((state["session"] as Dictionary)["exercises"] as Array).size());
        Test.assertEqual("Press", exercise(state, 1)["name"]);
        return true;
    }

    // Limits (12 exercises, 10 sets, 60 total) and unusable added entries: that one is left out
    // with notShown while other changes in the same reply are taken over.
    (:test)
    function testExerciseLimitsAndUnusableAdded(logger as Test.Logger) as Boolean {
        // 12 exercises + 13th added + target change on exercise 0.
        var entries = [];
        for (var e = 0; e < Model.MAX_ENTRIES; e++) {
            entries.add(entry("n" + e.toString(), "Lift " + e.toString(),
                [set("s" + e.toString() + "-0", "50kg", 8)], []));
        }
        var state = start(reply(entries));
        var over = Fuzz.copy(reply(entries)) as Dictionary;
        setOf(over, 0, 0)["reps"] = 10;
        entriesOf(over).add(curlEntry("curl", "15kg", 10));
        var res = apply(state, over) as Dictionary;
        Test.assert(valid(state));
        Test.assertEqual(true, res["notShown"]);
        Test.assertEqual(Model.MAX_ENTRIES, ((state["session"] as Dictionary)["exercises"] as Array).size());
        Test.assertEqual(10, draft(state, 0, 0)["reps"]);

        // 58 working sets + one 3-set entry (over 60 -> skipped) + one 2-set entry (fits -> added).
        var near = [];
        for (var e = 0; e < 6; e++) {
            var list = [];
            for (var s = 0; s < (e < 5 ? 10 : 8); s++) {
                list.add(set("m" + e.toString() + "-" + s.toString(), "50kg", 8));
            }
            near.add(entry("m" + e.toString(), "Big " + e.toString(), list, []));
        }
        state = start(reply(near));
        var mixed = Fuzz.copy(reply(near)) as Dictionary;
        entriesOf(mixed).add(entry("too-big", "Too Big",
            [set("tb1", "20kg", 10), set("tb2", "20kg", 10), set("tb3", "20kg", 10)], []));
        entriesOf(mixed).add(entry("fits", "Fits",
            [set("f1", "20kg", 10), set("f2", "20kg", 10)], []));
        res = apply(state, mixed) as Dictionary;
        Test.assert(valid(state));
        Test.assertEqual(true, res["notShown"]);
        Test.assertEqual(7, ((state["session"] as Dictionary)["exercises"] as Array).size());
        Test.assertEqual("Fits", exercise(state, 6)["name"]);

        // Added entry with >10 sets is skipped while a valid entry in the same reply is added.
        state = start(day());
        var bigSets = [];
        for (var s = 0; s <= Model.MAX_SETS; s++) {
            bigSets.add(set("ov" + s.toString(), "20kg", 10));
        }
        var combo = day();
        entriesOf(combo).add(entry("over10", "Over Ten", bigSets, []));
        entriesOf(combo).add(curlEntry("curl", "15kg", 10));
        res = apply(state, combo) as Dictionary;
        Test.assert(valid(state));
        Test.assertEqual(true, res["notShown"]);
        Test.assertEqual(3, ((state["session"] as Dictionary)["exercises"] as Array).size());
        Test.assertEqual("Bicep Curl", exercise(state, 2)["name"]);
        return true;
    }

    // Order follows the server; watch-only exercises stay behind the exercise they followed.
    (:test)
    function testOrderAndWatchOnlyPlacement(logger as Test.Logger) as Boolean {
        var first = reply([
            entry("a", "Alpha", [set("a1", "60kg", 5)], []),
            entry("b", "Beta", [set("b1", "40kg", 8)], []),
            entry("c", "Gamma", [set("c1", "20kg", 10)], [])]);
        var state = start(first);
        // Log Beta on watch so it stays as watch-only behind Alpha when removed on phone.
        log(state, 1, 0, STARTED + 10);
        // Phone removes Beta and moves Gamma before Alpha.
        var moved = reply([
            entry("c", "Gamma", [set("c1", "20kg", 10)], []),
            entry("a", "Alpha", [set("a1", "60kg", 5)], [])]);
        apply(state, moved);
        Test.assert(valid(state));
        Test.assertEqual("Gamma", exercise(state, 0)["name"]);
        Test.assertEqual("Alpha", exercise(state, 1)["name"]);
        Test.assertEqual("Beta", exercise(state, 2)["name"]);
        Test.assert(apply(state, moved) == null);

        // Watch-only at the front stays at the front when the rest reorders.
        state = start(first);
        log(state, 0, 0, STARTED + 10);
        var front = reply([
            entry("c", "Gamma", [set("c1", "20kg", 10)], []),
            entry("b", "Beta", [set("b1", "40kg", 8)], [])]);
        apply(state, front);
        Test.assertEqual("Alpha", exercise(state, 0)["name"]);
        Test.assertEqual("Gamma", exercise(state, 1)["name"]);
        Test.assertEqual("Beta", exercise(state, 2)["name"]);
        Test.assert(apply(state, front) == null);
        return true;
    }

    // Superset label follows the server without touching the running rest.
    (:test)
    function testSupersetChangeKeepsRest(logger as Test.Logger) as Boolean {
        var state = start(day());
        log(state, 0, 0, STARTED + 10);
        send(state);
        var restBefore = (state["session"] as Dictionary)["rest"];
        Test.assert(restBefore != null);
        var next = day();
        tick(next, 0, 0, "60kg", 10);
        entriesOf(next)[0]["superset"] = "A";
        entriesOf(next)[1]["superset"] = "A";
        var res = apply(state, next) as Dictionary;
        Test.assert(valid(state));
        Test.assertEqual("A", exercise(state, 0)["superset"]);
        Test.assertEqual("A", exercise(state, 1)["superset"]);
        Test.assertEqual(restBefore, (state["session"] as Dictionary)["rest"]);
        Test.assertEqual("e2", SessionLogic.supersetNext(state["session"] as Dictionary, "e1"));
        Test.assert((res["changed"] as Array).indexOf("e1") >= 0);
        Test.assert(apply(state, next) == null);
        // Clearing superset works too.
        var cleared = day();
        tick(cleared, 0, 0, "60kg", 10);
        apply(state, cleared);
        Test.assert(exercise(state, 0)["superset"] == null);
        Test.assert(SessionLogic.supersetNext(state["session"] as Dictionary, "e1") == null);
        return true;
    }

    // Rest, lastCompleted and timedRun on a removed exercise clear cleanly without crashing.
    (:test)
    function testPointersOnRemovedExercise(logger as Test.Logger) as Boolean {
        // Timed run on a removed exercise clears timedRun without indexing -1.
        var withTimed = reply([
            entriesOf(day())[0],
            entry("plank", "Plank", [timedSet("p1")], [])]);
        var state = start(withTimed);
        state["session"] = SessionLogic.startTimed(state["session"] as Dictionary, "e2", 0,
            STARTED + 10) as Dictionary;
        Test.assert((state["session"] as Dictionary)["timedRun"] != null);
        var noPlank = reply([entriesOf(day())[0]]);
        apply(state, noPlank);
        Test.assert(valid(state));
        Test.assert((state["session"] as Dictionary)["timedRun"] == null);

        // Rest and lastCompleted on a removed exercise (with watch warmup only -> exercise goes).
        state = start(day());
        log(state, 1, 0, STARTED + 10);
        log(state, 0, Model.WARMUP_BASE, STARTED + 20);
        Test.assertEqual("e1", (state["session"] as Dictionary)["rest"]["entryId"]);
        Test.assertEqual("e1", (state["session"] as Dictionary)["lastCompleted"]["entryId"]);
        var noRow = reply([entriesOf(day())[1]]);
        apply(state, noRow);
        Test.assert(valid(state));
        Test.assert((state["session"] as Dictionary)["rest"] == null);
        var last = (state["session"] as Dictionary)["lastCompleted"] as Dictionary;
        Test.assertEqual("e2", last["entryId"]);
        Test.assertEqual(0, last["slot"]);

        // Partially removed exercise: rest and lastCompleted follow the shifted watch-logged slot.
        state = start(day());
        log(state, 0, 2, STARTED + 15);
        apply(state, noRow);
        Test.assert(valid(state));
        Test.assertEqual("e1", (state["session"] as Dictionary)["rest"]["entryId"]);
        Test.assertEqual(0, (state["session"] as Dictionary)["rest"]["slot"]);
        Test.assertEqual(0, (state["session"] as Dictionary)["lastCompleted"]["slot"]);
        return true;
    }

    // Crash between writing the session and writing the record: rekey drops removed exercises and
    // rebuilds added ones from their sids so nothing duplicates on the next poll.
    (:test)
    function testRekeyAfterCrashAddAndRemove(logger as Test.Logger) as Boolean {
        var state = start(day());
        var oldRecord = state["record"] as Dictionary;
        var curl = curlEntry("curl", "15kg", 10);
        var curlSet = (curl["sets"] as Array)[0] as Dictionary;
        curlSet["completed"] = {"reps" => 10, "weight" => "15kg", "rpe" => null};
        // Remove Press (e2) and add Curl (e3) in one merge.
        var next = reply([entriesOf(day())[0], curl]);
        apply(state, next);
        var newSession = state["session"] as Dictionary;
        // Simulate crash before saving state["record"]: rekey the old record against newSession.
        var rekeyed = LiveLogic.rekey(newSession, oldRecord);
        Test.assert(LiveLogic.validRecord(rekeyed));
        var entries = rekeyed["entries"] as Dictionary;
        var sets = rekeyed["sets"] as Dictionary;
        Test.assert(!entries.hasKey("e2"));
        Test.assertEqual(0, LiveLogic.entryKeys(sets, "e2").size());
        Test.assert(entries.hasKey("e3"));
        Test.assertEqual("curl", (entries["e3"] as Array)[0]);
        Test.assertEqual("curl1", (sets["e3|0"] as Array)[0]);
        Test.assertEqual("10|1500|||", (sets["e3|0"] as Array)[1]);
        Test.assertEqual("curl2", (sets["e3|1"] as Array)[0]);
        Test.assert((sets["e3|1"] as Array)[1] == null);
        // Idempotent rekey.
        Test.assert(LiveLogic.rekey(newSession, rekeyed) == rekeyed);
        // Next poll with the same reply does not duplicate Curl.
        state["record"] = rekeyed;
        apply(state, next);
        Test.assertEqual(2, ((state["session"] as Dictionary)["exercises"] as Array).size());
        Test.assertEqual("Bicep Curl", exercise(state, 1)["name"]);
        return true;
    }

    // Merging a reply that matches the session changes nothing at all (neither session nor record).
    (:test)
    function testMatchingReplyChangesNothing(logger as Test.Logger) as Boolean {
        var first = day();
        entriesOf(first)[0]["superset"] = "A";
        entriesOf(first)[1]["superset"] = "A";
        var state = start(first);
        var next = Fuzz.copy(first) as Dictionary;
        entriesOf(next).add(curlEntry("curl", null, null));
        apply(state, next);
        Test.assert(valid(state));
        var res = merge(state["session"] as Dictionary, state["record"] as Dictionary,
            next, state["seen"] as Dictionary);
        Test.assert(res == null);
        return true;
    }

    // Adding/logging/correcting a set on a removed exercise (kept for its watch-logged sets)
    // marks the added set LIVE_GONE, never sends anything of the exercise, names it as missing at
    // upload, and turns the added set back into LIVE_NEW if the exercise returns in a later reply.
    (:test)
    function testAddedSetOnRemovedExercise(logger as Test.Logger) as Boolean {
        var state = start(day());
        log(state, 0, 0, STARTED + 10);
        send(state);
        var without = reply([entriesOf(day())[1]]);
        apply(state, without);
        Test.assert(valid(state));
        Test.assertEqual(0, ((state["record"] as Dictionary)["entries"] as Dictionary)["e1"][1]);
        Test.assertEqual(Liftosaur.LIVE_GONE, textAt(state, "e1|0"));

        // Lifter adds a set on the watch to the removed exercise.
        state["session"] = SessionLogic.addSet(state["session"] as Dictionary, "e1") as Dictionary;
        var addedId = slot(state, 0, 1)["sid"] as String;
        state["record"] = LiveLogic.rekey(state["session"] as Dictionary,
            state["record"] as Dictionary);
        Test.assert(valid(state));
        Test.assertEqual(Liftosaur.LIVE_GONE, textAt(state, "e1|1"));
        Test.assert(LiveLogic.wasNew(((state["record"] as Dictionary)["sets"] as Dictionary)["e1|1"]));
        Test.assert(LiveLogic.rekey(state["session"] as Dictionary,
            state["record"] as Dictionary) == state["record"]);
        // Open added set stays through another poll without Row and sends nothing.
        Test.assertEqual(0, pendingKeys(state).size());
        Test.assert(apply(state, without) == null);
        Test.assertEqual(2, (exercise(state, 0)["slots"] as Array).size());

        // Logging the added set and correcting the kept set still send nothing.
        log(state, 0, 1, STARTED + 20);
        state["session"] = SessionLogic.correctSet(state["session"] as Dictionary, "e1", 0,
            {"load100" => 6500, "reps" => 9}, STARTED + 25) as Dictionary;
        Test.assertEqual(0, pendingKeys(state).size());
        var body = LiveLogic.body(state["session"] as Dictionary, state["record"] as Dictionary,
            ["e1|0", "e1|1"], {});
        Test.assertEqual(0, (body["sets"] as Array).size());
        Test.assert(apply(state, without) == null);

        // Final upload names Row as missing and sends neither a1 nor the added set.
        log(state, 1, 0, STARTED + 30);
        var finished = SessionLogic.copyDictionary(state["session"] as Dictionary);
        finished["status"] = "completed";
        finished["endedAt"] = NOW;
        var job = UploadLogic.makeJob(finished) as Dictionary;
        var uploadRec = LiveLogic.markDeleted(finished, state["record"] as Dictionary);
        var mapped = UploadLogic.mapLive(job, without, uploadRec) as Dictionary;
        var sentRows = (mapped["setsBody"] as Dictionary)["sets"] as Array;
        Test.assertEqual(1, sentRows.size());
        Test.assert(rowById(sentRows, "b1") != null);
        Test.assert(rowById(sentRows, "a1") == null);
        Test.assert(rowById(sentRows, addedId) == null);
        Test.assertEqual("Row", (mapped["missed"] as Array)[0]);
        // Even if Row's entryId appears at Save without a live merge (or without rekey), nothing
        // of Row is sent and Row is named as missing.
        var unRekeyed = SessionLogic.copyDictionary(uploadRec);
        var reducedSets = SessionLogic.copyDictionary(uploadRec["sets"] as Dictionary);
        reducedSets.remove("e1|1");
        unRekeyed["sets"] = reducedSets;
        var mappedWithRow = UploadLogic.mapLive(job, day(), unRekeyed) as Dictionary;
        var withRowSent = (mappedWithRow["setsBody"] as Dictionary)["sets"] as Array;
        Test.assert(rowById(withRowSent, "a1") == null);
        Test.assert(rowById(withRowSent, addedId) == null);
        Test.assertEqual("Row", (mappedWithRow["missed"] as Array)[0]);

        // Row comes back in a later reply: added set becomes LIVE_NEW and is appended.
        var back = day();
        entriesOf(back)[0]["sets"] = [set("a1", "60kg", 10), set("a4", "60kg", 10)];
        apply(state, back);
        Test.assert(valid(state));
        Test.assertEqual(2, ((state["record"] as Dictionary)["entries"] as Dictionary)["e1"][1]);
        Test.assertEqual(3, (exercise(state, 0)["slots"] as Array).size());
        Test.assertEqual(addedId, slot(state, 0, 2)["sid"]);
        Test.assertEqual(Liftosaur.LIVE_NEW, textAt(state, "e1|2"));
        var rows = send(state);
        var appended = rowById(rows, addedId) as Dictionary;
        Test.assertEqual(true, appended["append"]);
        var existing = rowById(rows, "a1") as Dictionary;
        Test.assert(existing["append"] == null);
        Test.assertEqual("65kg", existing["completed"]["weight"]);
        return true;
    }

    // Step 2's case: every existing row is LIVE_GONE while the exercise is still in Liftosaur
    // (planned > 0). A set added on the watch is LIVE_NEW and appended as today.
    (:test)
    function testAddedSetOnPresentExerciseWithAllGoneSets(logger as Test.Logger) as Boolean {
        var first = reply([
            entry("row", "Row", [set("a1", "60kg", 10)], []),
            entry("press", "Press", [set("b1", "40kg", 8)], [])]);
        var state = start(first);
        log(state, 0, 0, STARTED + 10);
        // Simulate all stored rows of Row being LIVE_GONE while Row's entry is still present.
        var rec = SessionLogic.copyDictionary(state["record"] as Dictionary);
        var sets = SessionLogic.copyDictionary(rec["sets"] as Dictionary);
        sets["e1|0"] = ["a1", Liftosaur.LIVE_GONE];
        rec["sets"] = sets;
        state["record"] = rec;
        Test.assertEqual(1, (rec["entries"] as Dictionary)["e1"][1]);

        state["session"] = SessionLogic.addSet(state["session"] as Dictionary, "e1") as Dictionary;
        var addedId = slot(state, 0, 1)["sid"] as String;
        state["record"] = LiveLogic.rekey(state["session"] as Dictionary,
            state["record"] as Dictionary);
        Test.assertEqual(Liftosaur.LIVE_NEW, textAt(state, "e1|1"));
        log(state, 0, 1, STARTED + 20);
        var rows = send(state);
        var appended = rowById(rows, addedId) as Dictionary;
        Test.assertEqual(true, appended["append"]);
        Test.assert(rowById(rows, "a1") == null);
        return true;
    }

    // Last exercise refused removal ("Phone change not shown"): logged, corrected and added sets
    // are never sent while the entry is absent, and become sendable again if it returns.
    (:test)
    function testRefusedLastExerciseDoesNotSendAndComesBack(logger as Test.Logger) as Boolean {
        var one = reply([entriesOf(day())[0]]);
        var state = start(one);
        var empty = reply([]);
        var refused = apply(state, empty) as Dictionary;
        Test.assertEqual(true, refused["notShown"]);
        Test.assert(valid(state));
        Test.assertEqual(0, ((state["record"] as Dictionary)["entries"] as Dictionary)["e1"][1]);

        // Log an original set, add a set and log it: nothing is pending or built.
        log(state, 0, 0, STARTED + 10);
        state["session"] = SessionLogic.addSet(state["session"] as Dictionary, "e1") as Dictionary;
        var addedId = slot(state, 0, 3)["sid"] as String;
        state["record"] = LiveLogic.rekey(state["session"] as Dictionary,
            state["record"] as Dictionary);
        Test.assertEqual(Liftosaur.LIVE_GONE, textAt(state, "e1|3"));
        log(state, 0, 3, STARTED + 20);
        Test.assertEqual(0, pendingKeys(state).size());
        var body = LiveLogic.body(state["session"] as Dictionary, state["record"] as Dictionary,
            ["e1|0", "e1|3"], {});
        Test.assertEqual(0, (body["sets"] as Array).size());

        // Another empty reply trims open sets and keeps the watch-logged ones as LIVE_GONE.
        apply(state, empty);
        Test.assert(valid(state));
        Test.assertEqual(2, (exercise(state, 0)["slots"] as Array).size());
        Test.assertEqual(Liftosaur.LIVE_GONE, textAt(state, "e1|0"));
        Test.assertEqual(Liftosaur.LIVE_GONE, textAt(state, "e1|1"));
        Test.assertEqual(0, pendingKeys(state).size());

        // Exercise comes back: original set is resent, watch-added set becomes LIVE_NEW.
        apply(state, one);
        Test.assert(valid(state));
        Test.assertEqual(3, ((state["record"] as Dictionary)["entries"] as Dictionary)["e1"][1]);
        Test.assertEqual(4, (exercise(state, 0)["slots"] as Array).size());
        Test.assertEqual(Liftosaur.LIVE_NEW, textAt(state, "e1|3"));
        var rows = send(state);
        Test.assert(rowById(rows, "a1") != null);
        Test.assert((rowById(rows, "a1") as Dictionary)["append"] == null);
        Test.assertEqual(true, (rowById(rows, addedId) as Dictionary)["append"]);

        // Refused last exercise returning with different set ids: an original logged set stays
        // LIVE_GONE (not falsely appended), while a watch-added set becomes LIVE_NEW.
        state = start(one);
        apply(state, empty);
        log(state, 0, 0, STARTED + 10);
        state["session"] = SessionLogic.addSet(state["session"] as Dictionary, "e1") as Dictionary;
        var extraId = slot(state, 0, 3)["sid"] as String;
        state["record"] = LiveLogic.rekey(state["session"] as Dictionary,
            state["record"] as Dictionary);
        log(state, 0, 3, STARTED + 20);
        var different = reply([entry("row", "Row", [set("a9", "60kg", 10)], [])]);
        apply(state, different);
        Test.assert(valid(state));
        Test.assertEqual(Liftosaur.LIVE_GONE, textAt(state, "e1|0"));
        Test.assertEqual(Liftosaur.LIVE_NEW, textAt(state, "e1|2"));
        rows = send(state);
        Test.assertEqual(1, rows.size());
        Test.assertEqual(true, (rowById(rows, extraId) as Dictionary)["append"]);
        return true;
    }

    // Phone removed exercises before the link opened: the record lacks them, so merge removes
    // those without watch-logged sets and keeps watch-logged sets as LIVE_GONE (not sent, missed).
    (:test)
    function testRemovedBeforeLinkOpened(logger as Test.Logger) as Boolean {
        var three = reply([
            entry("squat", "Squat", [set("s1", "100kg", 5), set("s2", "100kg", 5)], []),
            entry("bench", "Bench Press", [set("b1", "60kg", 8), set("b2", "60kg", 8)], []),
            entry("chin", "Chin Up", [set("c1", "0kg", 8), set("c2", "0kg", 8)], [])]);
        var routine = Catalog.parseRoutine(Fuzz.copy(three) as Dictionary, 1, 1) as Dictionary;
        var session = Catalog.createSession(routine["id"] as String, "session-1", 1, STARTED,
            null, {"routines" => [routine]}) as Dictionary;
        var onlySquat = reply([entriesOf(three)[0]]);
        var record = LiveLogic.open(session, onlySquat, Liftosaur.LIVE_JOINED) as Dictionary;
        Test.assert(((record["entries"] as Dictionary)["e2"]) == null);
        Test.assert(((record["entries"] as Dictionary)["e3"]) == null);
        var state = {"session" => session, "record" => record, "seen" => {}};
        apply(state, onlySquat);
        Test.assert(valid(state));
        Test.assertEqual(1, ((state["session"] as Dictionary)["exercises"] as Array).size());
        Test.assertEqual("e1", exercise(state, 0)["entryId"]);
        Test.assert(apply(state, onlySquat) == null);

        // With a set logged on the watch before the link opened: watch-logged set stays LIVE_GONE,
        // open sets go, nothing is sent, and the final upload names Bench Press as missing.
        session = Catalog.createSession(routine["id"] as String, "session-1", 1, STARTED,
            null, {"routines" => [routine]}) as Dictionary;
        state = {"session" => session, "record" => LiveLogic.open(session, onlySquat,
            Liftosaur.LIVE_JOINED) as Dictionary, "seen" => {}};
        log(state, 1, 0, STARTED + 10);
        apply(state, onlySquat);
        Test.assert(valid(state));
        Test.assertEqual(2, ((state["session"] as Dictionary)["exercises"] as Array).size());
        Test.assertEqual("e2", exercise(state, 1)["entryId"]);
        Test.assertEqual(1, (exercise(state, 1)["slots"] as Array).size());
        Test.assert(done(state, 1, 0) != null);
        Test.assertEqual(0, ((state["record"] as Dictionary)["entries"] as Dictionary)["e2"][1]);
        Test.assertEqual(Liftosaur.LIVE_GONE, textAt(state, "e2|0"));
        Test.assertEqual(0, pendingKeys(state).size());
        Test.assert(apply(state, onlySquat) == null);

        log(state, 0, 0, STARTED + 20);
        var finished = SessionLogic.copyDictionary(state["session"] as Dictionary);
        finished["status"] = "completed";
        finished["endedAt"] = NOW;
        var mapped = UploadLogic.mapLive(UploadLogic.makeJob(finished) as Dictionary, onlySquat,
            LiveLogic.markDeleted(finished, state["record"] as Dictionary)) as Dictionary;
        var sentRows = (mapped["setsBody"] as Dictionary)["sets"] as Array;
        Test.assertEqual(1, sentRows.size());
        Test.assert(rowById(sentRows, "s1") != null);
        Test.assertEqual("Bench Press", (mapped["missed"] as Array)[0]);
        return true;
    }

    // Reply entry whose entryId matches an unrecorded session exercise's liftosaurEntryId is
    // adopted into the record (never duplicated as an added exercise); if unusable it is left
    // alone; duplicate liftosaurEntryId matches at most one reply entry each.
    (:test)
    function testUnrecordedMatchedByLiftosaurId(logger as Test.Logger) as Boolean {
        // Swapped on the phone before the link opened: LiveLogic.open leaves e2 out of the record.
        var first = day();
        var routine = Catalog.parseRoutine(Fuzz.copy(first) as Dictionary, 1, 1) as Dictionary;
        var session = Catalog.createSession(routine["id"] as String, "session-1", 1, STARTED,
            null, {"routines" => [routine]}) as Dictionary;
        var swapReply = swapped("Dip", "20kg", 6);
        var record = LiveLogic.open(session, swapReply, Liftosaur.LIVE_JOINED) as Dictionary;
        Test.assert(((record["entries"] as Dictionary)["e2"]) == null);
        var state = {"session" => session, "record" => record, "seen" => {}};
        log(state, 1, 0, STARTED + 10);
        apply(state, swapReply);
        Test.assert(valid(state));
        Test.assertEqual(2, ((state["session"] as Dictionary)["exercises"] as Array).size());
        Test.assertEqual("e2", exercise(state, 1)["entryId"]);
        Test.assertEqual("Dip", exercise(state, 1)["name"]);
        Test.assertEqual("b1", slot(state, 1, 0)["sid"]);
        Test.assertEqual(4000, (done(state, 1, 0) as Dictionary)["load100"]);
        Test.assertEqual(2000, draft(state, 1, 1)["load100"]);
        Test.assertEqual("press", ((state["record"] as Dictionary)["entries"] as Dictionary)["e2"][0]);
        Test.assert(apply(state, swapReply) == null);
        var rows = send(state);
        Test.assertEqual(1, rows.size());
        Test.assertEqual("b1", (rows[0] as Dictionary)["setId"]);
        Test.assert((rows[0] as Dictionary)["append"] == null);

        // Unusable matching entry (mixed kg/lb, or no working sets): left alone, not added.
        session = Catalog.createSession(routine["id"] as String, "session-1", 1, STARTED,
            null, {"routines" => [routine]}) as Dictionary;
        var onlyRow = reply([entriesOf(first)[0]]);
        state = {"session" => session, "record" => LiveLogic.open(session, onlyRow,
            Liftosaur.LIVE_JOINED) as Dictionary, "seen" => {}};
        var badPress = day();
        entriesOf(badPress)[1]["sets"] = [set("b1", "40kg", 8), set("b2", "40lb", 8)];
        var res = apply(state, badPress) as Dictionary;
        Test.assert(valid(state));
        Test.assertEqual(true, res["notShown"]);
        Test.assertEqual(2, ((state["session"] as Dictionary)["exercises"] as Array).size());
        Test.assertEqual("Press", exercise(state, 1)["name"]);
        Test.assert(((state["record"] as Dictionary)["entries"] as Dictionary)["e2"] == null);

        // Two session exercises with the same liftosaurEntryId: one reply entry matches only one.
        var dup = reply([
            entry("row", "Row", [set("a1", "60kg", 10)], []),
            entry("press", "Press", [set("b1", "40kg", 8)], []),
            entry("press", "Press", [set("c1", "40kg", 8)], [])]);
        var dupRoutine = Catalog.parseRoutine(Fuzz.copy(dup) as Dictionary, 1, 1) as Dictionary;
        session = Catalog.createSession(dupRoutine["id"] as String, "session-1", 1, STARTED,
            null, {"routines" => [dupRoutine]}) as Dictionary;
        var oneRow = reply([entriesOf(dup)[0]]);
        state = {"session" => session, "record" => LiveLogic.open(session, oneRow,
            Liftosaur.LIVE_JOINED) as Dictionary, "seen" => {}};
        var onePress = reply([entriesOf(dup)[0], entriesOf(dup)[1]]);
        apply(state, onePress);
        Test.assert(valid(state));
        Test.assertEqual(2, ((state["session"] as Dictionary)["exercises"] as Array).size());
        Test.assertEqual("e2", exercise(state, 1)["entryId"]);
        Test.assertEqual("b1", slot(state, 1, 0)["sid"]);
        Test.assert(apply(state, onePress) == null);
        return true;
    }
}
