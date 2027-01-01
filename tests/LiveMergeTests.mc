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
        var merged = merge(session, record, first, seen);
        return {"session" => merged["session"], "record" => merged["record"], "seen" => seen};
    }

    function merge(session as Dictionary, record as Dictionary, response as Dictionary,
                   seen as Dictionary) as Dictionary? {
        var copy = Fuzz.copy(response) as Dictionary;
        var looks = LiveMerge.reduce(copy, record) as Array;
        for (var i = 0; i < looks.size(); i += LiveMerge.REDUCE_PART) {
            LiveMerge.reducePart(copy, looks, i, LiveMerge.REDUCE_PART);
        }
        return LiveMerge.merge(session, record, looks, seen, NOW, null);
    }

    // Merges and keeps the result in state; null when nothing changed.
    function apply(state as Dictionary, response as Dictionary) as Dictionary? {
        var result = merge(state["session"] as Dictionary, state["record"] as Dictionary,
            response, state["seen"] as Dictionary);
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
        Test.assert(LiveMerge.reduce({"data" => 5}, state["record"] as Dictionary) == null);
        Test.assert(LiveMerge.reduce(null, state["record"] as Dictionary) == null);
        // An exercise the record does not know is taken out, even when it is unusable.
        var added = day();
        entriesOf(added).add({"entryId" => "new", "name" => "Curl", "sets" => [{"reps" => null}]});
        Test.assert(apply(state, added) == null);
        return true;
    }
}
