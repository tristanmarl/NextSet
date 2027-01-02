import Toybox.Lang;
import Toybox.Test;

// Liftosaur sends weight: null for a set the program gives no weight (`Pull Up / 3x8`): a
// bodyweight set. Weighted holds (`Plank / 3x1 30s / 20kg`) upload their own plan weight.
module NullWeightTests {

    function pullUp(weights as Array) as Dictionary {
        var reply = Phase2Tests.phase2ApiWorkout("Pull", 1l, "Pull Up", false, false, "p");
        var sets = [];
        for (var i = 0; i < weights.size(); i++) {
            var set = Phase2Tests.phase2ApiSet("p" + i.toString(), i, "0kg", 8, null, false, false);
            set["weight"] = weights[i];
            sets.add(set);
        }
        SyncProblemTests.problemEntry(reply)["sets"] = sets;
        SyncProblemTests.problemEntry(reply)["equipment"] = "bodyweight";
        return reply;
    }

    function firstEntry(routine as Dictionary?) as Dictionary {
        return ((routine as Dictionary)["entries"] as Array)[0] as Dictionary;
    }

    (:test)
    function testNullWeightIsABodyweightExercise(logger as Test.Logger) as Boolean {
        var reply = pullUp([null, null, null]);
        var absent = pullUp([null, null]);
        (SyncProblemTests.problemSet(absent, 0)).remove("weight");
        var routine = Catalog.parseRoutine(reply, 1, 1);
        var other = Catalog.parseRoutine(absent, 1, 1);
        var ok = WorkoutTests.check(logger, Model.liftosaurWorkoutProblem(reply) == null &&
            Model.liftosaurWorkoutProblem(absent) == null && routine != null && other != null,
            "null and missing weights are valid plan sets");
        if (routine == null) {
            return false;
        }
        var entry = firstEntry(routine);
        var target = (entry["setTargets"] as Array)[0] as Dictionary;
        return WorkoutTests.check(logger, Model.sameString(entry["loadType"], "bodyweight") &&
            entry["unit"] == null && entry["increment100"] == null && target["load100"] == null &&
            entry["workingSetCount"] == 3 && Catalog.validRoutine(routine as Dictionary),
            "the exercise is bodyweight with no load and no unit") && ok;
    }

    (:test)
    function testUnreadableWeightIsStillRejected(logger as Test.Logger) as Boolean {
        var text = pullUp(["heavy", null]);
        var number = pullUp([60, null]);
        var unit = pullUp(["60", null]);
        var parsed = Catalog.parseRoutine(text, 1, 1);
        var problem = Catalog.lastProblem;
        var ok = WorkoutTests.check(logger, parsed == null && problem != null &&
            Model.sameString(problem, "W1 D2 Pull Up: bad weight"), "a text weight is named");
        return WorkoutTests.check(logger, Model.liftosaurWorkoutProblem(number) != null &&
            Model.liftosaurWorkoutProblem(unit) != null, "a number or a weight without unit is rejected") && ok;
    }

    (:test)
    function testMixedNullAndWeightedSets(logger as Test.Logger) as Boolean {
        // Weighted and null sets in one exercise: a weight exercise, the null sets load 0.
        var mixed = Catalog.parseRoutine(pullUp(["60kg", null, null]), 1, 1);
        var poundReply = pullUp([null, "45lb"]);
        SyncProblemTests.problemEntry(poundReply)["warmupSets"] = [];
        var pounds = Catalog.parseRoutine(poundReply, 1, 1);
        var clashReply = pullUp(["60kg", null, "45lb"]);
        SyncProblemTests.problemEntry(clashReply)["warmupSets"] = [];
        var clash = Catalog.parseRoutine(clashReply, 1, 1);
        var ok = WorkoutTests.check(logger, mixed != null, "a mix of weighted and null sets syncs");
        if (mixed == null || pounds == null) {
            return false;
        }
        var entry = firstEntry(mixed);
        var targets = entry["setTargets"] as Array;
        ok = WorkoutTests.check(logger, Model.sameString(entry["loadType"], "weight") &&
            Model.sameString(entry["unit"], "kg") && (targets[0] as Dictionary)["load100"] == 6000 &&
            (targets[1] as Dictionary)["load100"] == 0 && (targets[2] as Dictionary)["load100"] == 0 &&
            entry["startingLoad100"] == 6000, "null sets carry load 0 in the unit of the weighted ones") && ok;
        ok = WorkoutTests.check(logger, Model.sameString(firstEntry(pounds)["unit"], "lb") &&
            ((firstEntry(pounds)["setTargets"] as Array)[0] as Dictionary)["load100"] == 0,
            "a null set before a pound set takes the pound unit") && ok;
        return WorkoutTests.check(logger, clash == null && Catalog.lastProblem != null &&
            (Catalog.lastProblem as String).find("mixes kg and lb") != null,
            "kg and lb in one exercise are still rejected") && ok;
    }

    (:test)
    function testNullWarmupWeight(logger as Test.Logger) as Boolean {
        var reply = pullUp(["60kg", "60kg"]);
        var warmup = Phase2Tests.phase2ApiSet("pw", 0, "0kg", 5, null, false, true);
        warmup["weight"] = null;
        SyncProblemTests.problemEntry(reply)["warmupSets"] = [warmup];
        var routine = Catalog.parseRoutine(reply, 1, 1);
        var warm = routine == null ? null : (firstEntry(routine)["warmups"] as Array)[0];
        return WorkoutTests.check(logger, warm != null && (warm as Dictionary)["load100"] == 0,
            "a warmup without weight loads 0");
    }

    function bodyweightJob() as Dictionary {
        var session = Phase2Tests.phase2UploadSession("weight", false, 1790752141, 1790752201);
        var exercise = ((session["exercises"] as Array)[0]) as Dictionary;
        exercise["loadType"] = "bodyweight";
        var slots = exercise["slots"] as Array;
        for (var i = 0; i < slots.size(); i++) {
            var completed = (slots[i] as Dictionary)["completed"];
            if (completed != null) {
                (completed as Dictionary)["load100"] = null;
            }
        }
        return UploadLogic.makeJob(session) as Dictionary;
    }

    (:test)
    function testUploadMapsNullWeightPlans(logger as Test.Logger) as Boolean {
        var job = bodyweightJob();
        var reply = pullUp([null, null, null]);
        SyncProblemTests.problemWorkout(reply)["startTime"] = job["startTime"];
        SyncProblemTests.problemWorkout(reply)["dayName"] = "DayBx";
        var entry = SyncProblemTests.problemEntry(reply);
        entry["name"] = "Row";
        var liveType = UploadLogic.liveLoadType(entry);
        var preview = UploadMaps.previewMaps(job, reply);
        var started = UploadMaps.withStartedWorkout(job, reply);
        var ok = WorkoutTests.check(logger, liveType != null && Model.sameString(liveType, "bodyweight"),
            "null-weight sets are a bodyweight exercise for the upload mapping");
        ok = WorkoutTests.check(logger, preview && started != null, "the upload preview maps") && ok;
        if (started == null) {
            return false;
        }
        var rows = ((started as Dictionary)["setsBody"] as Dictionary)["sets"] as Array;
        var completed = (rows[0] as Dictionary)["completed"] as Dictionary;
        return WorkoutTests.check(logger, Model.sameString(completed["weight"], "0kg") && completed["reps"] == 8,
            "a bodyweight set still sends weight 0kg") && ok;
    }

    function holdRows(planWeight as Object?) as Array? {
        var session = Phase2Tests.phase2UploadSession("timed", false, 1790752141, 1790752201);
        var job = UploadLogic.makeJob(session) as Dictionary;
        var reply = Phase2Tests.phase2ApiWorkout("DayBx", job["startTime"] as Long, "Row", true, false, "h");
        var sets = SyncProblemTests.problemEntry(reply)["sets"] as Array;
        for (var i = 0; i < sets.size(); i++) {
            var set = sets[i] as Dictionary;
            set["weight"] = planWeight;
        }
        var started = UploadMaps.withStartedWorkout(job, reply);
        return started == null ? null : ((started as Dictionary)["setsBody"] as Dictionary)["sets"] as Array;
    }

    (:test)
    function testWeightedHoldSendsItsPlanWeight(logger as Test.Logger) as Boolean {
        var kg = holdRows("20kg");
        var pounds = holdRows("45lb");
        var zero = holdRows("0kg");
        var none = holdRows(null);
        if (kg == null || pounds == null || zero == null || none == null) {
            return WorkoutTests.check(logger, false, "the hold fixtures map");
        }
        var ok = WorkoutTests.check(logger,
            Model.sameString(((kg[0] as Dictionary)["completed"] as Dictionary)["weight"], "20kg") &&
            Model.sameString(((pounds[0] as Dictionary)["completed"] as Dictionary)["weight"], "45lb"),
            "a weighted hold sends the plan's weight string");
        var timer = ((kg[0] as Dictionary)["completed"] as Dictionary)["setTimer"];
        return WorkoutTests.check(logger, Model.sameString(((zero[0] as Dictionary)["completed"] as Dictionary)["weight"], "0kg") &&
            Model.sameString(((none[0] as Dictionary)["completed"] as Dictionary)["weight"], "0kg") && timer == 40,
            "a hold without weight (0 or null) sends 0kg and its measured time") && ok;
    }

    // A machine exercise the program gives no weight (`Triceps Dip, Leverage Machine / 2x12`).
    function machine(weights as Array) as Dictionary {
        var reply = pullUp(weights);
        var entry = SyncProblemTests.problemEntry(reply);
        entry["name"] = "Triceps Dip";
        entry["equipment"] = "leverageMachine";
        return reply;
    }

    function askSession(cache as Dictionary?) as Dictionary? {
        var routine = Catalog.parseRoutine(machine([null, null, null]), 1, 1);
        if (routine == null) {
            return null;
        }
        return Catalog.createSession((routine as Dictionary)["id"] as String, "ask-1", 1, 1790752141, cache,
            {"routines" => [routine]});
    }

    function firstExercise(session as Dictionary) as Dictionary {
        return (session["exercises"] as Array)[0] as Dictionary;
    }

    function draftLoad(session as Dictionary, slot as Number) as Object? {
        return ((Model.slotAt(firstExercise(session), slot) as Dictionary)["draft"] as Dictionary)["load100"];
    }

    (:test)
    function testMachineWithoutWeightIsAWeightExercise(logger as Test.Logger) as Boolean {
        var routine = Catalog.parseRoutine(machine([null, null]), 1, 1);
        var zero = Catalog.parseRoutine(machine(["0kg", "0kg"]), 1, 1);
        var half = Catalog.parseRoutine(machine(["0kg", null]), 1, 1);
        if (routine == null || zero == null || half == null) {
            return WorkoutTests.check(logger, false, "the machine fixtures parse");
        }
        var entry = firstEntry(routine);
        var target = (entry["setTargets"] as Array)[0] as Dictionary;
        var ok = WorkoutTests.check(logger, Model.sameString(entry["loadType"], "weight") &&
            entry["askLoad"] == true && Catalog.validRoutine(routine as Dictionary),
            "equipment without a weight is a weight exercise that asks");
        ok = WorkoutTests.check(logger, target["load100"] == 0 && entry["startingLoad100"] == 0 &&
            entry["increment100"] == 250 && Model.sameString(entry["unit"], "kg"),
            "load 0, the usual step, the warmups' unit") && ok;
        var preview = Navigator.targetPreview(entry["setTargets"] as Array, "weight", true);
        ok = WorkoutTests.check(logger, Model.sameString(preview, "8/8"), "the preview shows only reps") && ok;
        return WorkoutTests.check(logger, Model.sameString(firstEntry(zero)["loadType"], "bodyweight") &&
            firstEntry(zero)["askLoad"] == null && firstEntry(half)["askLoad"] == null,
            "an explicit 0kg is a given weight") && ok;
    }

    (:test)
    function testBodyweightEquipmentStaysBodyweight(logger as Test.Logger) as Boolean {
        var noEquipment = pullUp([null, null]);
        SyncProblemTests.problemEntry(noEquipment)["equipment"] = null;
        var named = Catalog.parseRoutine(pullUp([null, null]), 1, 1);
        var bare = Catalog.parseRoutine(noEquipment, 1, 1);
        if (named == null || bare == null) {
            return WorkoutTests.check(logger, false, "the pull up fixtures parse");
        }
        var first = firstEntry(named);
        var second = firstEntry(bare);
        var namedOk = Model.sameString(first["loadType"], "bodyweight") && first["askLoad"] == null;
        var bareOk = Model.sameString(second["loadType"], "bodyweight") && second["askLoad"] == null;
        return WorkoutTests.check(logger, namedOk && bareOk, "bodyweight or no equipment does not ask");
    }

    (:test)
    function testAskLoadUnitComesFromAnotherEntry(logger as Test.Logger) as Boolean {
        var reply = machine([null, null]);
        SyncProblemTests.problemEntry(reply)["warmupSets"] = [];
        var other = SyncProblemTests.problemEntry(pullUp(["45lb"]));
        other["entryId"] = "other";
        other["warmupSets"] = [];
        var otherSet = (other["sets"] as Array)[0] as Dictionary;
        otherSet["setId"] = "other-set";
        (SyncProblemTests.problemWorkout(reply)["entries"] as Array).add(other);
        var routine = Catalog.parseRoutine(reply, 1, 1);
        if (routine == null) {
            return WorkoutTests.check(logger, false, "the two-entry fixture parses");
        }
        var entry = firstEntry(routine);
        return WorkoutTests.check(logger, Model.sameString(entry["unit"], "lb") && entry["increment100"] == 500,
            "the unit of the day's other exercise, with its step");
    }

    (:test)
    function testAskLoadSessionPrefill(logger as Test.Logger) as Boolean {
        var fresh = askSession(null);
        if (fresh == null) {
            return WorkoutTests.check(logger, false, "a session without history");
        }
        var exercise = firstExercise(fresh);
        var id = exercise["exerciseId"] as String;
        var cache = {id => {"exerciseId" => id, "loadType" => "weight", "unit" => "kg",
            "sets" => [[0, 7500, 6, null], [1, 8000, 5, null]]}};
        var known = askSession(cache);
        if (known == null) {
            return WorkoutTests.check(logger, false, "a session with history");
        }
        var line = UiFormat.draftLine(exercise, 0);
        var parts = UiFormat.valueParts(exercise, 0, null, 0);
        var ok = WorkoutTests.check(logger, exercise["askLoad"] == true && draftLoad(fresh, 0) == 0 &&
            Model.validStoredSession(fresh, false), "without history the weight is open");
        ok = WorkoutTests.check(logger, Model.sameString(line, "– kg × 8") &&
            Model.sameString((parts[0] as Array)[0], "–") && Model.sameString((parts[0] as Array)[1], "unit"),
            "an open weight shows as a dash") && ok;
        var reps = (((Model.slotAt(firstExercise(known), 0) as Dictionary)["draft"]) as Dictionary)["reps"];
        var loads = draftLoad(known, 0) == 7500 && draftLoad(known, 1) == 8000 && draftLoad(known, 2) == 8000;
        return WorkoutTests.check(logger, firstExercise(known)["askLoad"] == null && loads && reps == 8,
            "history gives the loads, the plan the reps") && ok;
    }

    (:test)
    function testWeightMustBeEnteredBeforeLogging(logger as Test.Logger) as Boolean {
        var session = askSession(null);
        if (session == null) {
            return WorkoutTests.check(logger, false, "a session without history");
        }
        var id = firstExercise(session)["entryId"] as String;
        var actual = {"load100" => 0, "reps" => 8};
        var working = SessionLogic.needsLoad(firstExercise(session), 0);
        var warmup = SessionLogic.needsLoad(firstExercise(session), Model.WARMUP_BASE);
        var blocked = SessionLogic.completeSet(session, id, 0, actual, 1790752200);
        var ok = WorkoutTests.check(logger, working && !warmup && blocked == null,
            "a working set cannot be logged, a warmup is not held back");
        var warm = SessionLogic.updateDraft(session, id, Model.WARMUP_BASE, "load100", 2000);
        var reps = SessionLogic.updateDraft(session, id, 0, "reps", 9);
        ok = WorkoutTests.check(logger, warm != null && firstExercise(warm as Dictionary)["askLoad"] == true &&
            reps != null && firstExercise(reps as Dictionary)["askLoad"] == true,
            "warmup weight and reps leave it open") && ok;
        var zero = SessionLogic.updateDraft(session, id, 0, "load100", 0);
        var entered = SessionLogic.updateDraft(session, id, 0, "load100", 7500);
        if (zero == null || entered == null) {
            return WorkoutTests.check(logger, false, "the weight can be entered");
        }
        var zeroLogged = SessionLogic.completeSet(zero as Dictionary, id, 0, actual, 1790752200);
        ok = WorkoutTests.check(logger, firstExercise(zero as Dictionary)["askLoad"] == null && zeroLogged != null,
            "0 confirmed logs") && ok;
        var carried = draftLoad(entered as Dictionary, 1) == 7500 && draftLoad(entered as Dictionary, 2) == 7500;
        ok = WorkoutTests.check(logger, carried && firstExercise(session)["askLoad"] == true,
            "the following sets get the weight, the old state is untouched") && ok;
        var confirms = EditorLogic.writesField("load100", 0, 0, true);
        var plain = EditorLogic.writesField("load100", 0, 0, false);
        var other = EditorLogic.writesField("reps", 8, 8, true);
        return WorkoutTests.check(logger, confirms && !plain && !other,
            "the editor writes an unchanged load only while it is open") && ok;
    }

    (:test)
    function testBadAskLoadFlagIsRejected(logger as Test.Logger) as Boolean {
        var session = askSession(null);
        var routine = Catalog.parseRoutine(machine([null]), 1, 1);
        if (session == null || routine == null) {
            return WorkoutTests.check(logger, false, "fixtures");
        }
        firstExercise(session)["askLoad"] = "yes";
        firstEntry(routine)["askLoad"] = 1;
        var stored = Model.validStoredSession(session, false);
        var template = Model.validTemplate(routine as Dictionary);
        return WorkoutTests.check(logger, !stored && !template, "a flag that is no Boolean is rejected");
    }

    // A job for one logged "Row" at 75 kg, saved as `type`.
    function weightJob(type as String) as Dictionary {
        var session = Phase2Tests.phase2UploadSession("weight", false, 1790752141, 1790752201);
        session["substitutions"] = [];
        var exercise = ((session["exercises"] as Array)[0]) as Dictionary;
        exercise["loadType"] = type;
        var slots = exercise["slots"] as Array;
        for (var i = 1; i < slots.size(); i++) {
            var done = (slots[i] as Dictionary)["completed"] as Dictionary;
            done["load100"] = 7500;
        }
        return UploadLogic.makeJob(session) as Dictionary;
    }

    function liveRow(job as Dictionary, weights as Array) as Dictionary {
        var reply = machine(weights);
        SyncProblemTests.problemWorkout(reply)["startTime"] = job["startTime"];
        SyncProblemTests.problemWorkout(reply)["dayName"] = "DayBx";
        SyncProblemTests.problemEntry(reply)["name"] = "Row";
        return reply;
    }

    (:test)
    function testEnteredWeightIsUploaded(logger as Test.Logger) as Boolean {
        var job = weightJob("weight");
        var assisted = weightJob("assistance");
        var started = UploadMaps.withStartedWorkout(job, liveRow(job, [null, null]));
        var assistedOk = UploadMaps.previewMaps(assisted, liveRow(assisted, [null, null]));
        var zeroPlan = UploadMaps.previewMaps(job, liveRow(job, ["0kg", "0kg"]));
        if (started == null) {
            return WorkoutTests.check(logger, false, "a saved weight exercise maps onto a plan without weight");
        }
        var rows = ((started as Dictionary)["setsBody"] as Dictionary)["sets"] as Array;
        var completed = (rows[0] as Dictionary)["completed"] as Dictionary;
        var ok = WorkoutTests.check(logger, Model.sameString(completed["weight"], "75kg"), "the entered weight is sent");
        return WorkoutTests.check(logger, assistedOk && !zeroPlan,
            "assistance maps too; an explicit 0kg plan still does not") && ok;
    }

    // weightJob plus a second logged exercise the reply does not know.
    function renamedJob(substitutions as Array) as Dictionary {
        var job = weightJob("weight");
        var exercises = job["exercises"] as Array;
        var renamed = SessionLogic.copyDictionary(exercises[0] as Dictionary);
        renamed["entryId"] = "e2";
        renamed["liftosaurEntryId"] = "gone";
        renamed["name"] = "Old Name";
        // Appended sets need their own ids in the second exercise.
        var sets = renamed["sets"] as Array;
        var copies = [];
        for (var i = 0; i < sets.size(); i++) {
            var copy = SessionLogic.copyDictionary(sets[i] as Dictionary);
            if (copy["appendId"] != null) {
                copy["appendId"] = i == 0 ? "zzzzza" : "zzzzzb";
            }
            copies.add(copy);
        }
        renamed["sets"] = copies;
        job["exercises"] = [exercises[0], renamed];
        job["substitutions"] = substitutions;
        return job;
    }

    (:test)
    function testUnmatchedExerciseIsNamedAsMissed(logger as Test.Logger) as Boolean {
        var job = renamedJob([]);
        var replaced = renamedJob([{"from" => "Press", "to" => "Old Name"}]);
        var started = UploadMaps.withStartedWorkout(job, liveRow(job, [null]));
        var deliberate = UploadMaps.withStartedWorkout(replaced, liveRow(replaced, [null]));
        if (started == null || deliberate == null) {
            return WorkoutTests.check(logger, false, "the rest of the job maps");
        }
        var missed = (started as Dictionary)["missed"];
        var named = missed instanceof Array && (missed as Array).size() == 1 &&
            Model.sameString((missed as Array)[0], "Old Name");
        var rows = ((started as Dictionary)["setsBody"] as Dictionary)["sets"] as Array;
        var ok = WorkoutTests.check(logger, named && rows.size() == 2, "the rest is uploaded, the miss named");
        ok = WorkoutTests.check(logger, !(deliberate as Dictionary).hasKey("missed"),
            "a chosen replacement is not a miss") && ok;
        var done = UploadLogic.setsDone(started as Dictionary);
        var resumed = UploadMaps.withStartedWorkout(done, liveRow(job, [null]));
        var kept = resumed != null && (resumed as Dictionary)["missed"] != null && done["missed"] != null;
        ok = WorkoutTests.check(logger, kept && !UploadLogic.finishBody(done).hasKey("notes"),
            "missed survives later copies and is not in the notes") && ok;
        done["missed"] = "Old Name";
        var text = Model.validUpload(done);
        done["missed"] = [1];
        var number = Model.validUpload(done);
        return WorkoutTests.check(logger, !text && !number, "a bad missed list is rejected") && ok;
    }

    // ---- askReps: twin of askLoad when the plan has no reps ----

    function noRepsReply(weights as Array) as Dictionary {
        var reply = machine(weights);
        var sets = SyncProblemTests.problemEntry(reply)["sets"] as Array;
        for (var i = 0; i < sets.size(); i++) {
            var set = sets[i] as Dictionary;
            set["reps"] = null;
        }
        return reply;
    }

    function noRepsSession(weights as Array, cache as Dictionary?) as Dictionary? {
        var routine = Catalog.parseRoutine(noRepsReply(weights), 1, 1);
        if (routine == null) {
            return null;
        }
        return Catalog.createSession((routine as Dictionary)["id"] as String, "reps-1", 1,
            1790752141, cache, {"routines" => [routine]});
    }

    (:test)
    function testAskRepsAloneAndWithAskLoad(logger as Test.Logger) as Boolean {
        var repsOnly = noRepsSession(["50kg", "50kg"], null);
        var both = noRepsSession([null, null], null);
        if (repsOnly == null || both == null) {
            return WorkoutTests.check(logger, false, "askReps fixtures parse");
        }
        var ex1 = firstExercise(repsOnly);
        var ex2 = firstExercise(both);
        Test.assert(Model.validStoredSession(repsOnly, false));
        Test.assert(Model.validStoredSession(both, false));
        Test.assert(ex1["askLoad"] == null);
        Test.assertEqual(true, ex1["askReps"]);
        Test.assertEqual(true, ex2["askLoad"]);
        Test.assertEqual(true, ex2["askReps"]);
        Test.assertEqual("50 kg × –", UiFormat.draftLine(ex1, 0));
        Test.assertEqual("– kg × –", UiFormat.draftLine(ex2, 0));
        var parts = UiFormat.valueParts(ex1, 0, null, 0);
        Test.assertEqual("–", (parts[3] as Array)[0]);
        Test.assertEqual("plain", (parts[3] as Array)[1]);
        Test.assertEqual("50×–/50×–", Navigator.targetPreview(ex1["planTargets"] as Array, "weight", false));
        Test.assertEqual("–/–", Navigator.targetPreview(ex2["planTargets"] as Array, "weight", true));
        // Cache prefills both load and reps and clears both flags.
        var id = ex2["exerciseId"] as String;
        var cache = {id => {"exerciseId" => id, "loadType" => "weight", "unit" => "kg",
            "sets" => [[0, 4500, 12, null], [1, 5000, 10, null]]}};
        var known = noRepsSession([null, null], cache) as Dictionary;
        var exK = firstExercise(known);
        Test.assert(exK["askLoad"] == null);
        Test.assert(exK["askReps"] == null);
        Test.assertEqual(4500, ((Model.slotAt(exK, 0) as Dictionary)["draft"] as Dictionary)["load100"]);
        Test.assertEqual(12, ((Model.slotAt(exK, 0) as Dictionary)["draft"] as Dictionary)["reps"]);
        Test.assertEqual(10, ((Model.slotAt(exK, 1) as Dictionary)["draft"] as Dictionary)["reps"]);
        return true;
    }

    (:test)
    function testRepsMustBeEnteredBeforeLoggingAndAlwaysSent(logger as Test.Logger) as Boolean {
        var session = noRepsSession([null, null, null], null) as Dictionary;
        var id = firstExercise(session)["entryId"] as String;
        Test.assert(SessionLogic.needsLoad(firstExercise(session), 0));
        Test.assert(SessionLogic.needsReps(firstExercise(session), 0));
        Test.assert(!SessionLogic.needsReps(firstExercise(session), Model.WARMUP_BASE));
        // Entering load alone still blocks logging until reps are entered too.
        var loadOnly = SessionLogic.updateDraft(session, id, 0, "load100", 4000) as Dictionary;
        Test.assert(firstExercise(loadOnly)["askLoad"] == null);
        Test.assertEqual(true, firstExercise(loadOnly)["askReps"]);
        Test.assert(SessionLogic.completeSet(loadOnly, id, 0, {"load100" => 4000, "reps" => 1},
            1790752200) == null);
        // Entering reps clears askReps and carries to following null-reps open sets.
        var ready = SessionLogic.updateDraft(loadOnly, id, 0, "reps", 12) as Dictionary;
        Test.assert(firstExercise(ready)["askReps"] == null);
        Test.assertEqual(12, ((Model.slotAt(firstExercise(ready), 1) as Dictionary)["draft"] as Dictionary)["reps"]);
        Test.assertEqual(12, ((Model.slotAt(firstExercise(ready), 2) as Dictionary)["draft"] as Dictionary)["reps"]);
        var logged = SessionLogic.completeSet(ready, id, 0, {"load100" => 4000, "reps" => 12},
            1790752200);
        Test.assert(logged != null);
        // EditorLogic.writesValue confirms unchanged values while unentered.
        Test.assert(EditorLogic.writesValue("reps", 1, 1, false, true));
        Test.assert(!EditorLogic.writesValue("reps", 1, 1, true, false));
        Test.assert(EditorLogic.writesValue("load100", 0, 0, true, true));
        Test.assert(EditorLogic.writesValue("reps", 1, 1, true, true));
        // LiveLogic.omitUnchanged always sends reps when plan had no reps (even on carried set 1).
        var done1 = SessionLogic.completeSet(logged as Dictionary, id, 1,
            {"load100" => 4000, "reps" => 12}, 1790752250) as Dictionary;
        var ex = firstExercise(done1);
        var slot1 = Model.slotAt(ex, 1) as Dictionary;
        var completed = {"reps" => 12, "weight" => "40kg"};
        LiveLogic.omitUnchanged(completed, ex, 1, slot1, {"askWeight" => false, "askReps" => false});
        Test.assertEqual(12, completed["reps"]);
        // Validation rejects non-Boolean askReps and bad lastEntry.
        var badSession = SessionLogic.copyDictionary(session);
        badSession["lastEntry"] = 0;
        Test.assert(!Model.validStoredSession(badSession, false));
        var badAsk = noRepsSession(["50kg"], null) as Dictionary;
        firstExercise(badAsk)["askReps"] = "yes";
        Test.assert(!Model.validStoredSession(badAsk, false));
        var badRoutine = Catalog.parseRoutine(noRepsReply(["50kg"]), 1, 1) as Dictionary;
        firstEntry(badRoutine)["askReps"] = 1;
        Test.assert(!Model.validTemplate(badRoutine));
        return true;
    }
}
