import Toybox.Application;
import Toybox.Lang;
import Toybox.Test;

// The live workout's pure part: the record, what is to be sent and the bodies. LiveUploadTests
// has the final upload.
module LiveLogicTests {

    const START = 1790752141;
    const END = 1790752201;

    function done(load100 as Number?, reps as Number?, duration as Number?) as Dictionary {
        return Phase2Tests.phase2Completed(load100, reps, duration, END - 10);
    }

    // One exercise "Row" with three planned sets, the first `logged` of them done, and one warmup.
    function session(type as String, unit as String?, logged as Number) as Dictionary {
        var timed = type.equals("timed");
        var loaded = type.equals("weight") || type.equals("assistance");
        var slots = [];
        for (var i = 0; i < 3; i++) {
            slots.add({"draft" => {}, "completed" => i < logged ?
                done(loaded ? 6000 + i * 250 : null, timed ? null : 8, timed ? 40 : null) : null});
        }
        var exercise = {"entryId" => "e1", "liftosaurEntryId" => "raw-entry-id",
            "exerciseId" => "lift-row", "name" => "Row", "loadType" => type,
            "loadUnit" => loaded ? unit : null, "unilateral" => false,
            "liftosaurPlannedSetCount" => 3, "slots" => slots,
            "warmupSlots" => [{"draft" => {}, "completed" => null}]};
        return {"id" => "session-1", "status" => "completed", "programId" => "x0001xxx",
            "week" => 1, "dayInWeek" => 2, "templateName" => "DayBx", "startedAt" => START,
            "endedAt" => END, "substitutions" => [], "exercises" => [exercise]};
    }

    // Monkey C takes no assignment that starts with a parenthesis.
    function put(target as Object, key as Object, value as Object?) as Void {
        target[key] = value;
    }

    function exerciseOf(value as Dictionary) as Dictionary {
        return (value["exercises"] as Array)[0] as Dictionary;
    }

    function logSet(value as Dictionary, slot as Number, completed as Dictionary?) as Void {
        var slots = exerciseOf(value)[slot >= Model.WARMUP_BASE ? "warmupSlots" : "slots"] as Array;
        put(slots[slot % Model.WARMUP_BASE] as Dictionary, "completed", completed);
    }

    // A set the lifter added on the watch beyond the plan.
    function addedSet(value as Dictionary, completed as Dictionary?) as Void {
        (exerciseOf(value)["slots"] as Array).add({"draft" => {}, "completed" => completed});
    }

    // /workout/start for that day: the sets "p-0".."p-2" and the warmup "p-w".
    function reply(type as String, unit as String, unilateral as Boolean) as Dictionary {
        var timed = type.equals("timed");
        var weight = timed || type.equals("bodyweight") ? "0" + unit : "60" + unit;
        var timer = timed ? 35 : null;
        var sets = [];
        for (var i = 0; i < 3; i++) {
            sets.add(Phase2Tests.phase2ApiSet("p-" + i.toString(), i, weight, timed ? 1 : 10,
                timer, unilateral, false));
        }
        var result = Phase2Tests.phase2ApiWorkout("DayBx", START.toLong() * 1000, "Row",
            timed, unilateral, "p");
        var entry = entryOf(result);
        entry["sets"] = sets;
        entry["warmupSets"] = [Phase2Tests.phase2ApiSet("p-w", 0, weight, timed ? 1 : 8, timer,
            unilateral, true)];
        return result;
    }

    function entryOf(value as Dictionary) as Dictionary {
        var workout = (value["data"] as Dictionary)["workout"] as Dictionary;
        return (workout["entries"] as Array)[0] as Dictionary;
    }

    function record(value as Dictionary, response as Dictionary) as Dictionary {
        return LiveLogic.open(value, response, Liftosaur.LIVE_OPEN) as Dictionary;
    }

    // The record after everything pending was sent and answered.
    function sent(value as Dictionary, live as Dictionary) as Dictionary {
        var keys = LiveLogic.pending(value, live, []);
        var texts = {};
        for (var i = 0; i < keys.size(); i++) {
            texts[keys[i]] = LiveLogic.current(value, keys[i]);
        }
        return LiveLogic.confirm(live, texts);
    }

    function rowsOf(body as Dictionary?) as Array {
        return body == null ? [] : body["sets"] as Array;
    }

    function rowFor(rows as Array, setId as String) as Dictionary? {
        for (var i = 0; i < rows.size(); i++) {
            if (Model.sameString((rows[i] as Dictionary)["setId"], setId)) {
                return rows[i] as Dictionary;
            }
        }
        return null;
    }

    // Equality by value; dictionaries and arrays compare by reference in Monkey C.
    function same(left as Object?, right as Object?) as Boolean {
        if (left instanceof Array && right instanceof Array) {
            if ((left as Array).size() != (right as Array).size()) {
                return false;
            }
            for (var i = 0; i < (left as Array).size(); i++) {
                if (!same((left as Array)[i], (right as Array)[i])) {
                    return false;
                }
            }
            return true;
        }
        if (left instanceof Dictionary && right instanceof Dictionary) {
            var keys = (left as Dictionary).keys();
            if (keys.size() != (right as Dictionary).size()) {
                return false;
            }
            for (var i = 0; i < keys.size(); i++) {
                if (!(right as Dictionary).hasKey(keys[i]) ||
                    !same((left as Dictionary)[keys[i]], (right as Dictionary)[keys[i]])) {
                    return false;
                }
            }
            return true;
        }
        return left == null ? right == null : left.equals(right);
    }

    // Every set of the day goes out live with the row the final upload would send for it.
    function matchesUpload(logger as Test.Logger, value as Dictionary, response as Dictionary,
                           count as Number, label as String) as Boolean {
        var live = record(value, response);
        var rows = rowsOf(LiveLogic.body(value, live, LiveLogic.pending(value, live, []), {}));
        var job = UploadLogic.makeJob(value) as Dictionary;
        var final = UploadMaps.map(job, response, true) as Dictionary;
        var expected = rowsOf(final["setsBody"] as Dictionary);
        var equal = rows.size() == count && expected.size() == count;
        for (var i = 0; i < expected.size(); i++) {
            var row = rowFor(rows, (expected[i] as Dictionary)["setId"] as String);
            equal = equal && same(row, expected[i]);
        }
        return WorkoutTests.check(logger, equal, label + ": the live rows are the upload's");
    }

    (:test)
    function testBodiesEqualUploadForLoads(logger as Test.Logger) as Boolean {
        var kg = session("weight", "kg", 2);
        logSet(kg, Model.WARMUP_BASE, done(2000, 5, null));
        var ok = matchesUpload(logger, kg, reply("weight", "kg", false), 3, "kg with a warmup");
        ok = matchesUpload(logger, session("weight", "lb", 2), reply("weight", "lb", false), 2,
            "lb") && ok;
        return matchesUpload(logger, session("bodyweight", null, 2),
            reply("bodyweight", "kg", false), 2, "bodyweight") && ok;
    }

    (:test)
    function testBodiesEqualUploadForHoldsAndSides(logger as Test.Logger) as Boolean {
        var hold = session("timed", null, 2);
        var weighted = reply("timed", "kg", false);
        put((entryOf(weighted)["sets"] as Array)[0] as Dictionary, "weight", "20kg");
        var ok = matchesUpload(logger, hold, weighted, 2, "timed, one with a plan weight");
        var sideHold = session("timed", null, 2);
        exerciseOf(sideHold)["unilateral"] = true;
        var first = done(null, null, 40);
        first["durationLeftSec"] = 33;
        logSet(sideHold, 0, first);
        ok = matchesUpload(logger, sideHold, reply("timed", "kg", true), 2, "one-sided hold") && ok;
        var sides = session("weight", "kg", 2);
        exerciseOf(sides)["unilateral"] = true;
        return matchesUpload(logger, sides, reply("weight", "kg", true), 2, "one-sided reps") && ok;
    }

    (:test)
    function testBodiesEqualUploadForAskedValues(logger as Test.Logger) as Boolean {
        var value = session("weight", "kg", 2);
        var rated = done(6000, 8, null);
        rated["rpe10"] = 85;
        logSet(value, 0, rated);
        exerciseOf(value)["userVars"] = {"bar" => "225lb", "plus" => 5};
        var response = reply("weight", "kg", false);
        var sets = entryOf(response)["sets"] as Array;
        put(sets[0] as Dictionary, "logRpe", true);
        put(sets[1] as Dictionary, "logRpe", true);
        put(sets[1] as Dictionary, "rpe", 7.5);
        entryOf(response)["promptedVars"] = [{"name" => "plus", "value" => 2},
            {"name" => "bar", "value" => "200lb"}];
        return matchesUpload(logger, value, response, 2, "RPE and prompted values");
    }

    (:test)
    function testAddedSetHasTheUploadsId(logger as Test.Logger) as Boolean {
        var value = session("weight", "kg", 3);
        addedSet(value, done(7000, 6, null));
        var response = reply("weight", "kg", false);
        var ok = matchesUpload(logger, value, response, 4, "added set");
        var live = record(value, response);
        var id = LiveLogic.setId(live, "e1|3");
        var rows = rowsOf(LiveLogic.body(value, live, ["e1|3"], {}));
        var appended = (rows[0] as Dictionary)["append"] == true;
        var after = sent(value, live);
        var again = rowsOf(LiveLogic.body(value, after, ["e1|3"], {}));
        return WorkoutTests.check(logger, Model.validAppendId(id) && appended &&
            Model.sameString(LiveLogic.setId(after, "e1|3"), id) &&
            !(again[0] as Dictionary).hasKey("append"),
            "appended once, then written under the same id") && ok;
    }

    (:test)
    function testTextsTellValuesApart(logger as Test.Logger) as Boolean {
        var value = session("weight", "kg", 1);
        var exercise = exerciseOf(value);
        var texts = [LiveLogic.text(exercise, 1), LiveLogic.text(exercise, 0)];
        var changes = [done(6000, 9, null), done(6001, 8, null), done(6000, 8, null)];
        put(changes[2] as Dictionary, "rpe10", 80);
        for (var i = 0; i < changes.size(); i++) {
            logSet(value, 0, changes[i] as Dictionary);
            texts.add(LiveLogic.text(exercise, 0));
        }
        var vars = [{"a" => 1}, {"a" => "1"}, {"a" => 1, "b" => 2}, {"a" => 12}];
        for (var i = 0; i < vars.size(); i++) {
            exercise["userVars"] = vars[i];
            texts.add(LiveLogic.text(exercise, 0));
        }
        var hold = session("timed", null, 1);
        texts.add(LiveLogic.text(exerciseOf(hold), 0));
        var left = done(null, null, 40);
        left["durationLeftSec"] = 40;
        logSet(hold, 0, left);
        texts.add(LiveLogic.text(exerciseOf(hold), 0));
        var distinct = true;
        for (var i = 0; i < texts.size(); i++) {
            for (var j = 0; j < i; j++) {
                distinct = distinct && !Model.sameString(texts[i], texts[j]);
            }
        }
        return WorkoutTests.check(logger, distinct && Model.sameString(texts[0], ""),
            "an open slot is empty, different values differ");
    }

    (:test)
    function testPendingCorrectionDeletionAndHeld(logger as Test.Logger) as Boolean {
        var value = session("weight", "kg", 1);
        var live = record(value, reply("weight", "kg", false));
        var first = LiveLogic.pending(value, live, []);
        var held = LiveLogic.pending(value, live, ["e1|0"]);
        live = sent(value, live);
        var ok = WorkoutTests.check(logger, first.size() == 1 && held.size() == 0 &&
            LiveLogic.pending(value, live, []).size() == 0, "sent once, a held set waits");
        logSet(value, 0, done(6500, 8, null));
        var corrected = LiveLogic.pending(value, live, []);
        var row = rowsOf(LiveLogic.body(value, live, corrected, {}))[0] as Dictionary;
        ok = WorkoutTests.check(logger, corrected.size() == 1 && Model.sameString(row["setId"], "p-0") &&
            Model.sameString((row["completed"] as Dictionary)["weight"], "65kg"),
            "a correction is sent") && ok;
        logSet(value, 0, null);
        var deleted = LiveLogic.pending(value, live, []);
        row = rowsOf(LiveLogic.body(value, live, deleted, {}))[0] as Dictionary;
        live = sent(value, live);
        return WorkoutTests.check(logger, deleted.size() == 1 && row.hasKey("completed") &&
            row["completed"] == null && LiveLogic.pending(value, live, []).size() == 0,
            "a deleted set is opened again, once") && ok;
    }

    (:test)
    function testConfirmKeepsWhatWasSent(logger as Test.Logger) as Boolean {
        var value = session("weight", "kg", 1);
        var live = record(value, reply("weight", "kg", false));
        var text = LiveLogic.current(value, "e1|0");
        logSet(value, 0, done(6500, 8, null));
        var after = LiveLogic.confirm(live, {"e1|0" => text});
        return WorkoutTests.check(logger, LiveLogic.pending(value, after, []).size() == 1 &&
            ((live["sets"] as Dictionary)["e1|0"] as Array)[1] == null,
            "a set changed meanwhile differs again; the old record stays");
    }

    (:test)
    function testWarmupsBeyondThePlanStay(logger as Test.Logger) as Boolean {
        var value = session("weight", "kg", 0);
        (exerciseOf(value)["warmupSlots"] as Array).add({"draft" => {}, "completed" => done(3000, 3, null)});
        var live = record(value, reply("weight", "kg", false));
        return WorkoutTests.check(logger, LiveLogic.pending(value, live, []).size() == 0,
            "a warmup without a set in Liftosaur is never sent");
    }

    (:test)
    function testOpenRefusesAnotherDayAndSkipsMisfits(logger as Test.Logger) as Boolean {
        var value = session("weight", "kg", 1);
        var response = reply("weight", "kg", false);
        var others = ["programId", "templateName", "week", "dayInWeek"];
        var refused = true;
        for (var i = 0; i < others.size(); i++) {
            var other = SessionLogic.copyDictionary(value);
            other[others[i]] = i < 2 ? "other" : 3;
            refused = refused && LiveLogic.open(other, response, Liftosaur.LIVE_OPEN) == null;
        }
        var ok = WorkoutTests.check(logger, refused, "program, day name, week and day must fit");
        entryOf(response)["name"] = "Press";
        var live = record(value, response);
        return WorkoutTests.check(logger, (live["sets"] as Dictionary).size() == 0 &&
            LiveLogic.pending(value, live, []).size() == 0, "an exercise that does not fit is left out") && ok;
    }

    (:test)
    function testNextState(logger as Test.Logger) as Boolean {
        var open = Liftosaur.LIVE_OPEN;
        var opening = Liftosaur.LIVE_OPENING;
        // [state, response code, error code, next state]
        var cases = [
            [opening, 200, null, open], [open, 200, null, open],
            [open, -104, null, open], [open, -300, null, open], [open, 408, null, open],
            [open, 429, null, open], [open, 503, null, open],
            [open, 404, "set_not_found", open], [open, 404, "entry_not_found", open],
            [open, 409, "ambiguous_entry", open], [open, 400, "missing_set_input", open],
            [open, 400, "other", Liftosaur.LIVE_OFF], [opening, 422, null, Liftosaur.LIVE_OFF],
            [open, 401, null, Liftosaur.LIVE_OFF], [opening, 403, null, Liftosaur.LIVE_OFF],
            [open, 404, "no_active_workout", Liftosaur.LIVE_ENDED],
            [opening, 409, "workout_already_active", Liftosaur.LIVE_WAITING],
            [opening, -402, null, Liftosaur.LIVE_WAITING], [opening, -403, null, Liftosaur.LIVE_WAITING],
            [open, -402, null, open], [Liftosaur.LIVE_JOINED, -403, null, Liftosaur.LIVE_JOINED],
            [opening, 409, "workout_start_time_taken", Liftosaur.LIVE_ENDED],
            [Liftosaur.LIVE_OFF, 200, null, Liftosaur.LIVE_OFF],
            [Liftosaur.LIVE_ENDED, 200, null, Liftosaur.LIVE_ENDED],
            [Liftosaur.LIVE_DISCARD, 401, null, Liftosaur.LIVE_DISCARD]];
        var ok = true;
        for (var i = 0; i < cases.size(); i++) {
            var row = cases[i] as Array;
            var next = LiveLogic.nextState(row[0] as String, row[1] as Number, row[2] as String?);
            ok = WorkoutTests.check(logger, next.equals(row[3]), "case " + i.toString() + ": " + next) && ok;
        }
        return ok;
    }

    (:test)
    function testStoredRecord(logger as Test.Logger) as Boolean {
        var store = new UploadStoreTests.UploadMemoryStore();
        var value = session("weight", "kg", 1);
        var response = reply("weight", "kg", false);
        put((entryOf(response)["sets"] as Array)[0] as Dictionary, "logRpe", true);
        var live = sent(value, record(value, response));
        // Through the real storage: nulls and the Long start time must survive it.
        Application.Storage.setValue("live-test", live);
        var stored = Application.Storage.getValue("live-test");
        Application.Storage.deleteValue("live-test");
        var ok = WorkoutTests.check(logger, LiveLogic.validRecord(stored) && same(
            (stored as Dictionary)["sets"], live["sets"]), "the record survives storage");
        store.saveLive(live);
        var loaded = store.loadLive("session-1") != null && store.loadLive("session-2") == null;
        store.clearLive();
        var cleared = store.loadLive("session-1") == null;
        var broken = SessionLogic.copyDictionary(live);
        broken["state"] = "on";
        store.saveLive(broken);
        return WorkoutTests.check(logger, loaded && cleared && store.loadLive("session-1") == null,
            "loaded for its session only, cleared, an invalid one ignored") && ok;
    }
}
