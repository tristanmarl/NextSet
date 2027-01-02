import Toybox.Application;
import Toybox.Lang;
import Toybox.Test;

// UploadLogic.mapLive: the final upload of a workout that was sent live.
module LiveUploadTests {

    function job(value as Dictionary) as Dictionary {
        return UploadLogic.makeJob(value) as Dictionary;
    }

    // Marks sets of the reply as completed, as Liftosaur does.
    function ticked(response as Dictionary, count as Number) as Dictionary {
        var sets = LiveLogicTests.entryOf(response)["sets"] as Array;
        for (var i = 0; i < count; i++) {
            LiveLogicTests.put(sets[i] as Dictionary, "completed", {"reps" => 8});
        }
        return response;
    }

    // [record after everything was sent, session, reply]: `logged` sets logged and sent.
    function sentDay(logged as Number) as Array {
        var value = LiveLogicTests.session("weight", "kg", logged);
        var response = LiveLogicTests.reply("weight", "kg", false);
        var live = LiveLogicTests.sent(value, LiveLogicTests.record(value, response));
        return [live, value, response];
    }

    function rows(mapped as Dictionary?) as Array {
        return mapped == null ? [] : LiveLogicTests.rowsOf(mapped["setsBody"] as Dictionary);
    }

    (:test)
    function testWithoutRecordAsMapChecked(logger as Test.Logger) as Boolean {
        var day = sentDay(2);
        var live = day[0] as Dictionary;
        var upload = job(day[1] as Dictionary);
        var response = ticked(day[2] as Dictionary, 2);
        var other = SessionLogic.copyDictionary(live);
        other["id"] = "session-2";
        var earlier = SessionLogic.copyDictionary(live);
        earlier["startTime"] = (live["startTime"] as Long) - 1000;
        var records = [null, other, earlier];
        var expected = UploadLogic.mapChecked(upload, response, true) as Dictionary;
        var ok = true;
        for (var i = 0; i < records.size(); i++) {
            var mapped = UploadLogic.mapLive(upload, response, records[i] as Dictionary?);
            ok = ok && LiveLogicTests.same(mapped, expected);
        }
        return WorkoutTests.check(logger, ok && rows(expected).size() == 2,
            "no record of this job: everything goes, as today");
    }

    (:test)
    function testSentSetsAreLeftAlone(logger as Test.Logger) as Boolean {
        var day = sentDay(2);
        var live = day[0] as Dictionary;
        var upload = job(day[1] as Dictionary);
        var all = UploadLogic.mapLive(upload, ticked(day[2] as Dictionary, 2), live) as Dictionary;
        var ok = WorkoutTests.check(logger, rows(all).size() == 0 && Model.validUpload(all) &&
            Model.sameString(all["state"], Liftosaur.STATE_SETS),
            "all there: an empty body, which is a valid job");
        // Liftosaur lost the second write.
        var lost = ticked(LiveLogicTests.reply("weight", "kg", false), 1);
        var one = rows(UploadLogic.mapLive(upload, lost, live));
        return WorkoutTests.check(logger, one.size() == 1 &&
            Model.sameString((one[0] as Dictionary)["setId"], "p-1"),
            "a sent set that is open there goes again") && ok;
    }

    (:test)
    function testCorrectionAndDeletion(logger as Test.Logger) as Boolean {
        var day = sentDay(3);
        var value = day[1] as Dictionary;
        LiveLogicTests.logSet(value, 1, LiveLogicTests.done(6500, 8, null));
        LiveLogicTests.logSet(value, 2, null);
        var response = ticked(day[2] as Dictionary, 3);
        var live = LiveLogic.markDeleted(value, day[0] as Dictionary);
        var pending = LiveLogic.pending(value, live, []);
        var mapped = UploadLogic.mapLive(job(value), response, live) as Dictionary;
        var sent = rows(mapped);
        var corrected = LiveLogicTests.rowFor(sent, "p-1");
        var deleted = LiveLogicTests.rowFor(sent, "p-2");
        var ok = WorkoutTests.check(logger, sent.size() == 2 && corrected != null &&
            Model.sameString(((corrected as Dictionary)["completed"] as Dictionary)["weight"], "65kg"),
            "the correction is sent, the unchanged set is not");
        // The job is stored before it is sent: the null must survive.
        Application.Storage.setValue("live-test", mapped);
        var back = Application.Storage.getValue("live-test");
        Application.Storage.deleteValue("live-test");
        return WorkoutTests.check(logger, deleted != null && (deleted as Dictionary).hasKey("completed") &&
            (deleted as Dictionary)["completed"] == null && Model.validUpload(mapped) &&
            Model.validUpload(back) && pending.size() == 2, "the deleted set is opened again, in a valid stored job") && ok;
    }

    (:test)
    function testAddedSetIsNotAddedTwice(logger as Test.Logger) as Boolean {
        var value = LiveLogicTests.session("weight", "kg", 3);
        LiveLogicTests.addedSet(value, LiveLogicTests.done(7000, 6, null));
        var response = LiveLogicTests.reply("weight", "kg", false);
        var live = LiveLogicTests.record(value, response);
        var id = LiveLogic.setId(live, "e1|3");
        var upload = job(value);
        var never = LiveLogicTests.rowFor(rows(UploadLogic.mapLive(upload, response, live)), id);
        var ok = WorkoutTests.check(logger, never != null && (never as Dictionary)["append"] == true,
            "never sent: appended");
        // Sent and in Liftosaur now, but changed on the watch since.
        var confirmed = LiveLogicTests.sent(value, live);
        var there = LiveLogicTests.reply("weight", "kg", false);
        (LiveLogicTests.entryOf(there)["sets"] as Array).add(
            Phase2Tests.phase2ApiSet(id, 3, "60kg", 10, null, false, false));
        ticked(there, 4);
        LiveLogicTests.logSet(value, 3, LiveLogicTests.done(7250, 6, null));
        var changed = rows(UploadLogic.mapLive(job(value), there, confirmed));
        ok = WorkoutTests.check(logger, changed.size() == 1 &&
            Model.sameString((changed[0] as Dictionary)["setId"], id) &&
            !(changed[0] as Dictionary).hasKey("append"), "there already: written, not appended") && ok;
        // The confirmation was lost: the record does not know the added set.
        var unknown = rows(UploadLogic.mapLive(job(value), there, live));
        var again = LiveLogicTests.rowFor(unknown, id);
        return WorkoutTests.check(logger, again != null && !(again as Dictionary).hasKey("append"),
            "an unconfirmed append is written under its id") && ok;
    }

    (:test)
    function testRemovedOnThePhone(logger as Test.Logger) as Boolean {
        var day = sentDay(2);
        var value = day[1] as Dictionary;
        LiveLogicTests.logSet(value, 2, LiveLogicTests.done(6500, 8, null));
        var response = ticked(day[2] as Dictionary, 2);
        var sets = LiveLogicTests.entryOf(response)["sets"] as Array;
        LiveLogicTests.entryOf(response)["sets"] = [sets[0], sets[2]];
        var mapped = UploadLogic.mapLive(job(value), response, day[0] as Dictionary) as Dictionary;
        var sent = rows(mapped);
        var ok = WorkoutTests.check(logger, sent.size() == 1 &&
            Model.sameString((sent[0] as Dictionary)["setId"], "p-2") &&
            (mapped["missed"] as Array).size() == 1,
            "the unknown id is not sent, its exercise is named, ids beat positions");
        LiveLogicTests.entryOf(response)["sets"] = [Phase2Tests.phase2ApiSet("new", 0, "60kg", 10,
            null, false, false)];
        return WorkoutTests.check(logger, UploadLogic.mapLive(job(value), response,
            day[0] as Dictionary) == null, "nothing of the day left there: it is not finished") && ok;
    }

    // The entry swapped on the phone: same entry and set ids, another name.
    function swapped(response as Dictionary) as Dictionary {
        LiveLogicTests.put(LiveLogicTests.entryOf(response), "name", "Press");
        return response;
    }

    (:test)
    function testSwappedExerciseGoesById(logger as Test.Logger) as Boolean {
        var day = sentDay(2);
        var live = day[0] as Dictionary;
        var value = day[1] as Dictionary;
        var response = swapped(ticked(day[2] as Dictionary, 2));
        var all = UploadLogic.mapLive(job(value), response, live) as Dictionary;
        var ok = WorkoutTests.check(logger, all != null && rows(all).size() == 0 &&
            all["missed"] == null, "all sent: nothing to send, nothing missed");
        LiveLogicTests.logSet(value, 2, LiveLogicTests.done(6500, 8, null));
        var one = UploadLogic.mapLive(job(value), response, live) as Dictionary;
        return WorkoutTests.check(logger, rows(one).size() == 1 && one["missed"] == null &&
            Model.sameString((rows(one)[0] as Dictionary)["setId"], "p-2"),
            "the unsent set goes by its id") && ok;
    }

    (:test)
    function testSwappedToAnotherType(logger as Test.Logger) as Boolean {
        var day = sentDay(2);
        var value = day[1] as Dictionary;
        LiveLogicTests.logSet(value, 2, LiveLogicTests.done(6500, 8, null));
        var response = swapped(ticked(LiveLogicTests.reply("timed", "kg", false), 2));
        var mapped = UploadLogic.mapLive(job(value), response, day[0] as Dictionary);
        return WorkoutTests.check(logger, mapped != null && rows(mapped).size() == 0 &&
            Model.sameString(((mapped as Dictionary)["missed"] as Array)[0], "Row") &&
            Model.validUpload(mapped), "the upload goes on, the unsent set is named");
    }

    (:test)
    function testEntryRemovedOnThePhone(logger as Test.Logger) as Boolean {
        var value = LiveLogicTests.session("weight", "kg", 1);
        var second = LiveLogicTests.exerciseOf(LiveLogicTests.session("weight", "kg", 1));
        second["entryId"] = "e2";
        second["liftosaurEntryId"] = "press-id";
        second["name"] = "Press";
        (value["exercises"] as Array).add(second);
        var response = LiveLogicTests.reply("weight", "kg", false);
        var press = LiveLogicTests.entryOf(LiveLogicTests.reply("weight", "kg", false));
        press["entryId"] = "press-id";
        press["name"] = "Press";
        var sets = press["sets"] as Array;
        for (var i = 0; i < sets.size(); i++) {
            LiveLogicTests.put(sets[i] as Dictionary, "setId", "q-" + i.toString());
        }
        press["warmupSets"] = [];
        var workout = (response["data"] as Dictionary)["workout"] as Dictionary;
        (workout["entries"] as Array).add(press);
        var live = LiveLogicTests.record(value, response);
        workout["entries"] = [press];
        var mapped = UploadLogic.mapLive(job(value), response, live) as Dictionary;
        return WorkoutTests.check(logger, rows(mapped).size() == 1 &&
            Model.sameString((rows(mapped)[0] as Dictionary)["setId"], "q-0") &&
            (mapped["missed"] as Array).size() == 1 &&
            Model.sameString((mapped["missed"] as Array)[0], "Row"),
            "the removed exercise is named, the other goes up");
    }

    (:test)
    function testOnlyMarkedSetsAreOpened(logger as Test.Logger) as Boolean {
        var day = sentDay(2);
        var value = day[1] as Dictionary;
        // Logged outside the workout's time (a clock jump): the job leaves the set out.
        var late = LiveLogicTests.done(6250, 8, null);
        late["completedAt"] = LiveLogicTests.END + 100;
        LiveLogicTests.logSet(value, 1, late);
        var live = LiveLogic.markDeleted(value, day[0] as Dictionary);
        var mapped = UploadLogic.mapLive(job(value), ticked(day[2] as Dictionary, 2), live);
        var ok = WorkoutTests.check(logger, mapped != null && rows(mapped).size() == 0,
            "a logged set the job leaves out is not opened");
        // An added set that was sent and then has no slot any more.
        var more = LiveLogicTests.session("weight", "kg", 3);
        LiveLogicTests.addedSet(more, LiveLogicTests.done(7000, 6, null));
        var response = LiveLogicTests.reply("weight", "kg", false);
        var sent = LiveLogicTests.sent(more, LiveLogicTests.record(more, response));
        var id = LiveLogic.setId(sent, "e1|3");
        (LiveLogicTests.entryOf(response)["sets"] as Array).add(
            Phase2Tests.phase2ApiSet(id, 3, "60kg", 10, null, false, false));
        var exercise = LiveLogicTests.exerciseOf(more);
        exercise["slots"] = (exercise["slots"] as Array).slice(0, 3);
        var marked = LiveLogic.markDeleted(more, sent);
        var opened = rows(UploadLogic.mapLive(job(more), ticked(response, 4), marked));
        return WorkoutTests.check(logger, opened.size() == 1 &&
            Model.sameString((opened[0] as Dictionary)["setId"], id) &&
            (opened[0] as Dictionary)["completed"] == null, "a deleted set without a slot is opened") && ok;
    }

    // ---- Step 3: added/removed exercises in live upload, fallback, >12 entries, preview ----

    // Added exercise goes by id; LIVE_GONE sets are never sent even if the entry reappears, and
    // name the exercise as missing.
    (:test)
    function testAddedAndRemovedLiveUpload(logger as Test.Logger) as Boolean {
        var first = LiveMergeTests.day();
        var state = LiveMergeTests.start(first);
        // Log set 0 on Row (e1) and set 0 on Press (e2).
        LiveMergeTests.log(state, 0, 0, LiveMergeTests.STARTED + 10);
        LiveMergeTests.log(state, 1, 0, LiveMergeTests.STARTED + 20);
        // Phone removes Press (e2 -> stays LIVE_GONE) and adds Leg Press (e3).
        var leg = LiveMergeTests.entry("leg", "Leg Press",
            [LiveMergeTests.set("l1", "80kg", 8), LiveMergeTests.set("l2", "80kg", 8)], []);
        var next = LiveMergeTests.reply([LiveMergeTests.entriesOf(first)[0], leg]);
        LiveMergeTests.apply(state, next);
        // Log set 0 of added Leg Press on watch.
        LiveMergeTests.log(state, 2, 0, LiveMergeTests.STARTED + 30);
        var finished = SessionLogic.copyDictionary(state["session"] as Dictionary);
        finished["status"] = "completed";
        finished["endedAt"] = LiveMergeTests.NOW;
        var upload = UploadLogic.makeJob(finished) as Dictionary;
        var live = LiveLogic.markDeleted(finished, state["record"] as Dictionary);
        // Open workout has Row and Leg Press (no Press).
        var mapped = UploadLogic.mapLive(upload, next, live) as Dictionary;
        var sent = rows(mapped);
        Test.assert(LiveLogicTests.rowFor(sent, "a1") != null);
        Test.assert(LiveLogicTests.rowFor(sent, "l1") != null);
        Test.assert(LiveLogicTests.rowFor(sent, "b1") == null);
        Test.assertEqual("Press", (mapped["missed"] as Array)[0]);
        // Even if Press's entryId still appears in a reply, LIVE_GONE row b1 is never sent.
        var withPress = LiveMergeTests.reply([LiveMergeTests.entriesOf(first)[0],
            LiveMergeTests.entriesOf(first)[1], leg]);
        var mappedGone = UploadLogic.mapLive(upload, withPress, live) as Dictionary;
        Test.assert(LiveLogicTests.rowFor(rows(mappedGone), "b1") == null);
        Test.assertEqual("Press", (mappedGone["missed"] as Array)[0]);
        return true;
    }

    // Fallback when the live workout is gone in Liftosaur: program exercises upload, an exercise
    // added on the phone that the program lacks is named as missing.
    (:test)
    function testFallbackUploadNamesAddedExerciseAsMissed(logger as Test.Logger) as Boolean {
        var first = LiveMergeTests.day();
        var state = LiveMergeTests.start(first);
        var leg = LiveMergeTests.entry("leg", "Leg Press",
            [LiveMergeTests.set("l1", "80kg", 8)], []);
        var next = LiveMergeTests.reply([LiveMergeTests.entriesOf(first)[0],
            LiveMergeTests.entriesOf(first)[1], leg]);
        LiveMergeTests.apply(state, next);
        LiveMergeTests.log(state, 0, 0, LiveMergeTests.STARTED + 10);
        LiveMergeTests.log(state, 2, 0, LiveMergeTests.STARTED + 20);
        var finished = SessionLogic.copyDictionary(state["session"] as Dictionary);
        finished["status"] = "completed";
        finished["endedAt"] = LiveMergeTests.NOW;
        var upload = UploadLogic.makeJob(finished) as Dictionary;
        // Workout deleted on phone and restarted fresh: brand-new set ids, only program entries.
        var fresh = LiveMergeTests.reply([
            LiveMergeTests.entry("row", "Row", [LiveMergeTests.set("z1", "60kg", 10),
                LiveMergeTests.set("z2", "60kg", 10), LiveMergeTests.set("z3", "60kg", 10)], []),
            LiveMergeTests.entry("press", "Press", [LiveMergeTests.set("z4", "40kg", 8),
                LiveMergeTests.set("z5", "40kg", 8)], [])]);
        var mapped = UploadLogic.mapLive(upload, fresh, state["record"] as Dictionary) as Dictionary;
        Test.assert(LiveLogicTests.rowFor(rows(mapped), "z1") != null);
        Test.assertEqual(1, (mapped["missed"] as Array).size());
        Test.assertEqual("Leg Press", (mapped["missed"] as Array)[0]);
        return true;
    }

    // Open workout in Liftosaur with 13 exercises: validLiveWorkout accepts it while
    // validLiftosaurWorkout rejects it, and mapLive uploads the watch's 12.
    (:test)
    function testValidLiveWorkoutAllowsOverTwelveEntries(logger as Test.Logger) as Boolean {
        var entries = [];
        for (var e = 0; e < Model.MAX_ENTRIES; e++) {
            entries.add(LiveMergeTests.entry("n" + e.toString(), "Lift " + e.toString(),
                [LiveMergeTests.set("s" + e.toString(), "50kg", 8)], []));
        }
        var state = LiveMergeTests.start(LiveMergeTests.reply(entries));
        LiveMergeTests.log(state, 0, 0, LiveMergeTests.STARTED + 10);
        var thirteen = Fuzz.copy(LiveMergeTests.reply(entries)) as Dictionary;
        LiveMergeTests.entriesOf(thirteen).add(LiveMergeTests.entry("extra", "Extra",
            [LiveMergeTests.set("s12", "20kg", 10)], []));
        Test.assert(!Model.validLiftosaurWorkout(thirteen));
        Test.assert(Model.validLiveWorkout(thirteen));
        var finished = SessionLogic.copyDictionary(state["session"] as Dictionary);
        finished["status"] = "completed";
        finished["endedAt"] = LiveMergeTests.NOW;
        var mapped = UploadLogic.mapLive(UploadLogic.makeJob(finished) as Dictionary, thirteen,
            state["record"] as Dictionary) as Dictionary;
        Test.assertEqual(1, rows(mapped).size());
        Test.assertEqual("s0", (rows(mapped)[0] as Dictionary)["setId"]);
        return true;
    }

    // A live workout ending with only a phone-added exercise passes REQ_UPLOAD_PREVIEW against
    // the program day, runs the same-day history check, confirms our open workout via
    // REQ_UPLOAD_CURRENT, and then uploads via REQ_UPLOAD_START.
    (:test)
    function testLivePreviewPassesWithOnlyAddedExercise(logger as Test.Logger) as Boolean {
        var day = LiveReceiveTests.opened(2);
        var leg = LiveMergeTests.entry("leg", "Leg Press",
            [LiveMergeTests.set("leg-0", "80kg", 8)], []);
        var onlyLeg = day.workout(0, 0);
        var w = (onlyLeg["data"] as Dictionary)["workout"] as Dictionary;
        w["entries"] = [leg];
        LiveReceiveTests.look(day);
        LiveReceiveTests.answer(day, 200, onlyLeg);
        var id = ((day.controller.session() as Dictionary)["exercises"] as Array)[0]["entryId"] as String;
        day.controller.completeDraft(id, 0, day.now);
        day.finish("completed");
        day.sync().continueAsyncWork();
        Test.assert(day.asks(Liftosaur.REQ_UPLOAD_PREVIEW));
        // Preview returns the program's original day (Row), which does not have Leg Press.
        QueueTests.reply(day.controller, 200, day.workout(0, 0));
        Test.assert(day.asks(Liftosaur.REQ_UPLOAD_HISTORY));
        QueueTests.reply(day.controller, 200, SameDayTests.history([]));
        Test.assert(day.asks(Liftosaur.REQ_UPLOAD_CURRENT));
        QueueTests.reply(day.controller, 200, onlyLeg);
        Test.assert(day.asks(Liftosaur.REQ_UPLOAD_START));
        QueueTests.reply(day.controller, 200, onlyLeg);
        Test.assert(day.asks(Liftosaur.REQ_UPLOAD_SETS));
        return true;
    }

    // When a livePreview workout is already gone in Liftosaur (deleted on phone while offline),
    // REQ_UPLOAD_CURRENT returns 404 and the upload stops with ERR_PROGRAM_CHANGED without ever
    // calling /workout/start (leaving nothing open in Liftosaur).
    (:test)
    function testLivePreviewDoesNotStartGoneWorkout(logger as Test.Logger) as Boolean {
        var day = LiveReceiveTests.opened(2);
        var leg = LiveMergeTests.entry("leg", "Leg Press",
            [LiveMergeTests.set("leg-0", "80kg", 8)], []);
        var onlyLeg = day.workout(0, 0);
        var w = (onlyLeg["data"] as Dictionary)["workout"] as Dictionary;
        w["entries"] = [leg];
        LiveReceiveTests.look(day);
        LiveReceiveTests.answer(day, 200, onlyLeg);
        var id = ((day.controller.session() as Dictionary)["exercises"] as Array)[0]["entryId"] as String;
        day.controller.completeDraft(id, 0, day.now);
        day.finish("completed");
        day.sync().continueAsyncWork();
        Test.assert(day.asks(Liftosaur.REQ_UPLOAD_PREVIEW));
        QueueTests.reply(day.controller, 200, day.workout(0, 0));
        Test.assert(day.asks(Liftosaur.REQ_UPLOAD_HISTORY));
        QueueTests.reply(day.controller, 200, SameDayTests.history([]));
        Test.assert(day.asks(Liftosaur.REQ_UPLOAD_CURRENT));
        QueueTests.reply(day.controller, 404, {"error" => {"code" => Liftosaur.ERR_NO_ACTIVE_WORKOUT}});
        Test.assert(day.asks(null));
        Test.assertEqual(Err.WORKOUT_UPLOAD_MAPPING, day.controller.errorCode());
        return true;
    }

    // Same-day check still blocks a livePreview workout before /workout/current or /workout/start.
    (:test)
    function testLivePreviewStillChecksSameDay(logger as Test.Logger) as Boolean {
        var day = LiveReceiveTests.opened(2);
        var leg = LiveMergeTests.entry("leg", "Leg Press",
            [LiveMergeTests.set("leg-0", "80kg", 8)], []);
        var onlyLeg = day.workout(0, 0);
        var w = (onlyLeg["data"] as Dictionary)["workout"] as Dictionary;
        w["entries"] = [leg];
        LiveReceiveTests.look(day);
        LiveReceiveTests.answer(day, 200, onlyLeg);
        var id = ((day.controller.session() as Dictionary)["exercises"] as Array)[0]["entryId"] as String;
        day.controller.completeDraft(id, 0, day.now);
        day.finish("completed");
        day.sync().continueAsyncWork();
        Test.assert(day.asks(Liftosaur.REQ_UPLOAD_PREVIEW));
        QueueTests.reply(day.controller, 200, day.workout(0, 0));
        Test.assert(day.asks(Liftosaur.REQ_UPLOAD_HISTORY));
        var otherStart = (day.now.toLong() - 60) * 1000;
        QueueTests.reply(day.controller, 200, SameDayTests.history([
            SameDayTests.record(otherStart, "Test Program", 1, 2)]));
        Test.assert(day.asks(null));
        Test.assertEqual(Err.WORKOUT_UPLOAD_SAME_DAY, day.controller.errorCode());
        return true;
    }
}
