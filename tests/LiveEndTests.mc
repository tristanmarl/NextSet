import Toybox.Lang;
import Toybox.Test;
import Toybox.Time;

// The endings of a live workout: ended on the phone, the check after the finish, joining at upload.
module LiveEndTests {

    // A stored history with one exercise per [name, logged sets].
    function history(list as Array) as Dictionary {
        var exercises = [];
        for (var e = 0; e < list.size(); e++) {
            var slots = [];
            for (var i = 0; i < ((list[e] as Array)[1] as Number); i++) {
                slots.add({"completed" => {"reps" => 5, "load100" => 6000}});
            }
            slots.add({"completed" => null});
            exercises.add({"name" => (list[e] as Array)[0], "loadType" => "weight", "slots" => slots});
        }
        return {"exercises" => exercises};
    }

    function text(lines as String) as String {
        return "// a note / exercises: {\n2026-10-01 10:00:00 +02:00 / program: \"P\" / duration: 9s / exercises: {\n" +
            lines + "}";
    }

    function missing(list as Array, lines as String) as String {
        var found = LiveLogic.missingSets(history(list), text(lines));
        return found.size() == 0 ? "" : LiftosaurLogic.missingDetail(found);
    }

    (:test)
    function testNothingMissing(logger as Test.Logger) as Boolean {
        var day = [["Squat", 3], ["Bench Press", 2], ["Row", 0]];
        var same = missing(day, "  Squat / 2x5 60kg, 1x4 55kg @8 / warmup: 1x5 30kg / target: 3x5 60kg\n" +
            "  // felt heavy\n  Bench Press, Dumbbell / 2x8|7 40kg / target: 2x8 40kg\n");
        var more = missing(day, "  Squat / 4x5 60kg\n  Bench Press / 2x8 40kg\n  Curl / 1x8 10kg\n");
        var ok = WorkoutTests.check(logger, same.equals(""), "corrected values and equipment");
        return WorkoutTests.check(logger, more.equals(""), "sets and exercises added on the phone") && ok;
    }

    (:test)
    function testMissingCounted(logger as Test.Logger) as Boolean {
        var day = [["Squat", 3], ["Bench Press", 2]];
        var short = missing(day, "  Squat / 1x5 60kg / target: 3x5 60kg\n");
        var ok = WorkoutTests.check(logger, short.equals("Missing: Squat 2, Bench Press 2"),
            "short and left out: " + short);
        var none = missing(day, "");
        ok = WorkoutTests.check(logger, none.equals("Missing: Squat 3, Bench Press 2"), "empty") && ok;
        var notice = LiftosaurLogic.missingNotice([["Squat", 2], ["Row", 1]]);
        return WorkoutTests.check(logger, notice.equals("3 sets missing in Liftosaur") &&
            LiftosaurLogic.missingNotice([["Row", 1]]).equals("1 set missing in Liftosaur"), notice) && ok;
    }

    (:test)
    function testSilentWhenNotCertain(logger as Test.Logger) as Boolean {
        var day = [["Squat", 3], ["Bench Press", 2]];
        // The squat was swapped: its sets are under a name the watch does not know.
        var swapped = missing(day, "  Leg Press / 3x5 60kg\n  Bench Press / 1x8 40kg\n");
        // Or swapped to an exercise of the same day.
        var merged = missing(day, "  Bench Press / 5x8 40kg\n");
        var odd = missing(day, "  Squat / many\n  Bench Press / 2x8 40kg\n");
        var ok = WorkoutTests.check(logger, swapped.equals("Missing: Bench Press 1"), "swap: " + swapped);
        ok = WorkoutTests.check(logger, merged.equals("") && odd.equals(""), "merged, unreadable line") && ok;
        var cut = LiveLogic.missingSets(history(day), "2026-10-01 / exercises: {\n  Squat / 1x5 60kg\n");
        return WorkoutTests.check(logger, cut.size() == 0 &&
            LiveLogic.missingSets(history(day), "nonsense").size() == 0, "no record to read") && ok;
    }

    (:test)
    function testRecordByStart(logger as Test.Logger) as Boolean {
        var at = 1790752141000l;
        var reply = SameDayTests.history([SameDayTests.record(at, "P", 1, 2)]);
        return WorkoutTests.check(logger, LiveLogic.recordText(reply, at) != null &&
            LiveLogic.recordText(reply, at + 1000) == null && LiveLogic.recordText(null, at) == null &&
            LiveLogic.records({"data" => {}}) == null, "by id");
    }

    (:test)
    function testStaleRecordMapsAsWithout(logger as Test.Logger) as Boolean {
        var day = LiveUploadTests.sentDay(2);
        var live = day[0] as Dictionary;
        var upload = LiveUploadTests.job(day[1] as Dictionary);
        // Deleted on the phone and started again: every id is new.
        var again = LiveLogicTests.reply("weight", "kg", false);
        var entry = LiveLogicTests.entryOf(again);
        var sets = entry["sets"] as Array;
        for (var i = 0; i < sets.size(); i++) {
            LiveLogicTests.put(sets[i] as Dictionary, "setId", "n-" + i.toString());
        }
        LiveLogicTests.put((entry["warmupSets"] as Array)[0] as Dictionary, "setId", "n-w");
        var mapped = UploadLogic.mapLive(upload, again, live);
        return WorkoutTests.check(logger, LiveUploadTests.rows(mapped).size() == 2 &&
            LiveLogicTests.same(mapped, UploadLogic.mapChecked(upload, again, true)), "all sets go");
    }

    // An open link with one set sent and a second the phone does not get.
    function running() as LiveLinkTests.Day {
        var day = new LiveLinkTests.Day(1);
        day.open();
        day.log(0);
        day.reply(200, null);
        day.log(1);
        return day;
    }

    function phone(day as LiveLinkTests.Day, ago as Number) as Dictionary {
        return SameDayTests.history([SameDayTests.record((day.now - ago).toLong() * 1000,
            "Test Program", 1, 2)]);
    }

    (:test)
    function testFinishedOnPhone(logger as Test.Logger) as Boolean {
        var day = running();
        day.reply(404, LiveLinkTests.refused(Liftosaur.ERR_NO_ACTIVE_WORKOUT));
        var asks = day.asks(Liftosaur.REQ_LIVE_ENDED) && day.state().equals("ended");
        day.sync().fakeScreen(true);
        day.reply(200, phone(day, 0));
        var waits = day.sync().fakeEnded().size() == 0 && day.sync().liveDue() != null;
        day.sync().fakeScreen(false);
        day.drive();
        var shown = day.sync().fakeEnded();
        var once = shown.size() == 1 && shown[0] == false && day.sync().liveDue() == null &&
            day.record()["asked"] == true;
        // Resume: the watch goes on without the link.
        day.log(2);
        var ok = WorkoutTests.check(logger, asks && waits, "one request, then a free screen");
        return WorkoutTests.check(logger, once && day.asks(null) && shown.size() == 1, "once") && ok;
    }

    (:test)
    function testDeletedOnPhone(logger as Test.Logger) as Boolean {
        var day = running();
        day.reply(404, LiveLinkTests.refused(Liftosaur.ERR_NO_ACTIVE_WORKOUT));
        day.reply(200, phone(day, 7200));
        var shown = day.sync().fakeEnded();
        var ok = WorkoutTests.check(logger, shown.size() == 1 && shown[0] == true, "discard offered");
        day.finish("completed");
        var job = day.job();
        return WorkoutTests.check(logger, job["linked"] == true && !job.hasKey("live") &&
            !job.hasKey("phoneDone") && !day.store.values().hasKey("live"), "saved as without it") && ok;
    }

    (:test)
    function testUnreadableHistoryCountsAsFinished(logger as Test.Logger) as Boolean {
        var day = running();
        day.reply(404, LiveLinkTests.refused(Liftosaur.ERR_NO_ACTIVE_WORKOUT));
        day.reply(500, null);
        var shown = day.sync().fakeEnded();
        return WorkoutTests.check(logger, shown.size() == 1 && shown[0] == false, "never Discard");
    }

    // The preview is skipped, the record is compared and nothing is added.
    (:test)
    function testSaveAfterPhoneFinished(logger as Test.Logger) as Boolean {
        var day = running();
        day.reply(404, LiveLinkTests.refused(Liftosaur.ERR_NO_ACTIVE_WORKOUT));
        day.reply(200, phone(day, 0));
        day.finish("completed");
        var marked = day.job()["phoneDone"] == true;
        day.sync().continueAsyncWork();
        var asks = day.asks(Liftosaur.REQ_UPLOAD_HISTORY);
        QueueTests.reply(day.controller, 200, phone(day, 0));
        var id = (day.controller.session() as Dictionary)["id"];
        // The routine refresh may be out already.
        var done = day.sync().pendingUploadCount() == 0 &&
            day.controller.errorCode() == Err.NONE;
        // The record has one set, the watch logged two.
        var note = Model.sameString(day.controller.infoNotice(), "1 set missing in Liftosaur") &&
            Model.sameString((day.controller.uploadSummary() as Dictionary)["text"],
                "1 set missing in Liftosaur") && day.store.loadLiveCheck() == null;
        var ok = WorkoutTests.check(logger, marked && asks, "straight to the history");
        return WorkoutTests.check(logger, done && note && id != null, "done and told") && ok;
    }

    // Saved without a connection while the same day is open from the phone.
    function offline(live as Number) as LiveLinkTests.Day {
        var day = new LiveLinkTests.Day(live);
        day.drive();
        day.controller.completeDraft(day.entry, 0, Time.now().value());
        day.finish("completed");
        day.sync().continueAsyncWork();
        QueueTests.reply(day.controller, 200, day.workout(0, 0));
        QueueTests.reply(day.controller, 200, SameDayTests.history([]));
        QueueTests.reply(day.controller, 409, LiveLinkTests.refused(Liftosaur.ERR_ALREADY_ACTIVE));
        return day;
    }

    (:test)
    function testJoinsAtUpload(logger as Test.Logger) as Boolean {
        var day = offline(1);
        var asks = day.asks(Liftosaur.REQ_UPLOAD_CURRENT);
        QueueTests.reply(day.controller, 200, day.workout(1, 3600));
        var start = (day.now - 3600).toLong() * 1000;
        var job = day.job();
        var joined = day.asks(Liftosaur.REQ_UPLOAD_START) && job["joinedStart"] == start &&
            job["live"] == true;
        QueueTests.reply(day.controller, 200, day.workout(1, 3600));
        return WorkoutTests.check(logger, asks && joined && day.asks(Liftosaur.REQ_UPLOAD_SETS),
            "the phone's start, then the sets");
    }

    (:test)
    function testOtherWorkoutBlocksAtUpload(logger as Test.Logger) as Boolean {
        var day = offline(1);
        QueueTests.reply(day.controller, 200, day.workout(0, 20000));
        var blocked = Model.sameString(day.job()["state"], Liftosaur.STATE_BLOCKED);
        var off = offline(0);
        var plain = off.asks(null) && Model.sameString(off.job()["state"], Liftosaur.STATE_BLOCKED);
        return WorkoutTests.check(logger, blocked && plain, "blocked as before; setting off never asks");
    }

    (:test)
    function testCheckAtNextLaunch(logger as Test.Logger) as Boolean {
        var day = new LiveLinkTests.Day(1);
        day.open();
        day.controller.completeDraft(day.entry, 0, Time.now().value());
        day.log(1);
        day.reply(200, null);
        day.finish("completed");
        day.upload(2);
        // Everything is there: straight to the finish.
        day.sync().continueAsyncWork();
        QueueTests.reply(day.controller, 200, null);
        var stored = day.sync().pendingUploadCount() == 0 &&
            day.store.loadLiveCheck() != null;
        // The next launch, without the routine refresh left over.
        day.store.deletePair("rsync");
        day.controller = QueueTests.fake(day.store);
        day.controller.resumeUploads();
        day.sync().continueAsyncWork();
        day.drive();
        var asks = day.asks(Liftosaur.REQ_LIVE_VERIFY);
        day.reply(200, phone(day, 0));
        var told = Model.sameString(day.controller.infoNotice(), "1 set missing in Liftosaur") &&
            day.store.loadLiveCheck() == null && day.asks(null) && day.sync().liveDue() == null;
        var ok = WorkoutTests.check(logger, stored, "marker after the finish");
        return WorkoutTests.check(logger, asks && told, "one request, then the note") && ok;
    }

    (:test)
    function testNoCheckWithSettingOff(logger as Test.Logger) as Boolean {
        var day = new LiveLinkTests.Day(0);
        day.store.saveLiveCheck("session-1", 1790752141000l);
        day.controller = QueueTests.fake(day.store);
        day.controller.resumeUploads();
        day.sync().continueAsyncWork();
        day.drive();
        return WorkoutTests.check(logger, day.asks(null) && day.sync().requestNumber() == 0, "no request");
    }
}
