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
}
