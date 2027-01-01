import Toybox.Lang;
import Toybox.System;
import Toybox.Test;
import Toybox.Time;

// The live link with the fake transport: LiveLink and its hooks. The timer is run by hand.
module LiveLinkTests {

    // A running workout of the day in LiveLogicTests.reply, started through START.
    class Day {
        public var store as UploadStoreTests.UploadMemoryStore;
        public var controller as SessionController;
        public var now as Number;
        public var entry as String = "";

        function initialize(live as Number) {
            store = new UploadStoreTests.UploadMemoryStore();
            Prefs.useTestStore({"liveSync" => live, "saveGarminActivity" => false});
            store.saveApiKey("lftsk_test_fake_0000");
            var routine = Catalog.parseRoutine(LiveLogicTests.reply("weight", "kg", false), 1, 1) as Dictionary;
            SyncTests.syncSeedStore(store, routine);
            controller = QueueTests.fake(store);
            now = Time.now().value();
            controller.prepareWorkoutStart(routine["id"] as String, now);
            while (controller.continueWorkoutStart()) {
            }
            controller.reserveWorkoutStart();
            controller.commitWorkoutStart(now);
            var session = controller.session() as Dictionary;
            entry = (session["exercises"] as Array)[0]["entryId"] as String;
        }

        function sync() as LiftosaurSync {
            return controller.liftosaurSync();
        }

        // Runs the link until a request is out or it has nothing to do.
        function drive() as Void {
            for (var i = 0; i < 12 && sync().requestPurpose() == null && sync().liveDue() != null; i++) {
                sync().runDue(sync().liveDue() as Number);
            }
        }

        // Runs the link until its next run is at or after time (it may wait out a commit first).
        function until(time as Number) as Void {
            for (var i = 0; i < 12 && sync().liveDue() != null && (sync().liveDue() as Number) < time; i++) {
                sync().runDue(sync().liveDue() as Number);
            }
        }

        function asks(purpose as String?) as Boolean {
            return Model.sameString(sync().requestPurpose(), purpose) ||
                (purpose == null && sync().requestPurpose() == null);
        }

        function reply(code as Number, data as Dictionary?) as Void {
            sync().onApiReply(code, data, sync().requestNumber());
            drive();
        }

        // The workout in Liftosaur, `done` of its sets completed, started `ago` seconds before.
        function workout(done as Number, ago as Number) as Dictionary {
            var response = LiveLogicTests.reply("weight", "kg", false);
            var value = (response["data"] as Dictionary)["workout"] as Dictionary;
            LiveLogicTests.put(value, "startTime", (now - ago).toLong() * 1000);
            var sets = LiveLogicTests.entryOf(response)["sets"] as Array;
            for (var i = 0; i < done; i++) {
                LiveLogicTests.put(sets[i] as Dictionary, "completed", {"reps" => 10});
            }
            return response;
        }

        function open() as Void {
            drive();
            reply(200, workout(0, 0));
            reply(200, SameDayTests.history([]));
            reply(200, workout(0, 0));
        }

        function log(slot as Number) as Void {
            controller.completeDraft(entry, slot, Time.now().value());
            drive();
        }

        function record() as Dictionary {
            return store.loadAnyLive() as Dictionary;
        }

        function state() as String {
            return record()["state"] as String;
        }

        function confirmed(slot as Number) as Object? {
            return ((record()["sets"] as Dictionary)[LiveLogic.slotKey(entry, slot)] as Array)[1];
        }

        function rows() as Array {
            return (sync().fakeRequest() as Dictionary)["body"]["sets"] as Array;
        }

        function finish(outcome as String) as Void {
            controller.finish(outcome, Time.now().value());
            for (var i = 0; i < 20 && !controller.advanceFinalization(); i++) {
            }
            controller.resumeUploads();
        }

        // Preview, history and start of the final upload.
        function upload(done as Number) as Void {
            sync().continueAsyncWork();
            QueueTests.reply(controller, 200, workout(0, 0));
            QueueTests.reply(controller, 200, SameDayTests.history([]));
            QueueTests.reply(controller, 200, workout(done, 0));
        }

        function job() as Dictionary {
            return store.loadUpload((controller.session() as Dictionary)["id"] as String) as Dictionary;
        }
    }

    function refused(code as String) as Dictionary {
        return {"error" => {"code" => code, "message" => "x"}};
    }

    (:test)
    function testStartToOpen(logger as Test.Logger) as Boolean {
        var day = new Day(1);
        var quiet = day.asks(null) && day.store.loadAnyLive() == null;
        day.drive();
        var preview = day.asks(Liftosaur.REQ_LIVE_PREVIEW) && day.state().equals("waiting");
        day.reply(200, day.workout(0, 0));
        var history = day.asks(Liftosaur.REQ_LIVE_HISTORY);
        day.reply(200, SameDayTests.history([]));
        var start = day.asks(Liftosaur.REQ_LIVE_START) && day.state().equals("opening");
        day.reply(200, day.workout(0, 0));
        var open = day.asks(null) && day.state().equals("open") && day.sync().liveDue() == null &&
            day.controller.errorCode() == Err.NONE && day.controller.activityLabel() == null;
        var ok = WorkoutTests.check(logger, quiet, "nothing at START itself");
        ok = WorkoutTests.check(logger, preview && history, "preview, then history") && ok;
        return WorkoutTests.check(logger, start && open, "start, then open") && ok;
    }

    (:test)
    function testSameDayRecordedStaysOff(logger as Test.Logger) as Boolean {
        var day = new Day(1);
        day.drive();
        day.reply(200, day.workout(0, 0));
        day.reply(200, SameDayTests.history([SameDayTests.record((day.now - 600).toLong() * 1000,
            "Test Program", 1, 2)]));
        return WorkoutTests.check(logger, day.asks(null) && day.state().equals("off") &&
            Model.sameString(day.record()["reason"], Liftosaur.ERR_SAME_DAY), "no second day");
    }

    (:test)
    function testSettingOff(logger as Test.Logger) as Boolean {
        var day = new Day(0);
        day.drive();
        day.log(0);
        var during = day.asks(null) && day.sync().liveDue() == null && day.sync().requestNumber() == 0;
        day.finish("completed");
        var job = day.job();
        var plain = !job.hasKey("live") && !job.hasKey("joinedStart") &&
            !day.store.values().hasKey("live");
        day.sync().continueAsyncWork();
        var asks = day.asks(Liftosaur.REQ_UPLOAD_PREVIEW) && day.sync().requestNumber() == 1;
        var ok = WorkoutTests.check(logger, during, "no request, no timer");
        return WorkoutTests.check(logger, plain && asks, "no record, the upload as before") && ok;
    }

    (:test)
    function testJoinsPhoneWorkout(logger as Test.Logger) as Boolean {
        var day = new Day(1);
        day.drive();
        day.reply(200, day.workout(0, 0));
        day.reply(200, SameDayTests.history([]));
        day.reply(409, refused(Liftosaur.ERR_ALREADY_ACTIVE));
        var asked = day.asks(Liftosaur.REQ_LIVE_CURRENT);
        day.reply(200, day.workout(1, 3600));
        var joined = day.state().equals("joined") &&
            (day.record()["startTime"] as Long) == (day.now - 3600).toLong() * 1000;
        day.log(0);
        var sends = day.asks(Liftosaur.REQ_LIVE_SETS) && day.rows().size() == 1;
        day.reply(200, null);
        day.finish("completed");
        var job = day.job();
        var start = (day.now - 3600).toLong() * 1000;
        var body = UploadLogic.finishBody(job);
        var carried = job["live"] == true && (job["joinedStart"] as Long) == start &&
            (job["startTime"] as Long) == day.now.toLong() * 1000 &&
            (body["startTime"] as Long) == start && (UploadLogic.startBody(job)["startTime"] as Long) == start &&
            body["notes"] == null && Model.validUpload(job);
        var ok = WorkoutTests.check(logger, asked && joined && sends, "joined and sending");
        return WorkoutTests.check(logger, carried, "the job goes by the phone's start") && ok;
    }

    (:test)
    function testOtherWorkoutOpen(logger as Test.Logger) as Boolean {
        var day = new Day(1);
        day.drive();
        day.reply(200, day.workout(0, 0));
        day.reply(200, SameDayTests.history([]));
        day.reply(409, refused(Liftosaur.ERR_ALREADY_ACTIVE));
        var from = System.getTimer();
        day.sync().onApiReply(200, day.workout(0, 20000), day.sync().requestNumber());
        day.until(from + 300000);
        var waits = day.state().equals("waiting") && day.asks(null) &&
            (day.sync().liveDue() as Number) - from >= 300000;
        // A logged set does not shorten the wait.
        day.controller.completeDraft(day.entry, 0, Time.now().value());
        day.sync().runDue(day.sync().liveDue() as Number);
        var still = day.asks(null);
        day.drive();
        var again = day.asks(Liftosaur.REQ_LIVE_START);
        var ok = WorkoutTests.check(logger, waits && still, "five minutes");
        return WorkoutTests.check(logger, again, "without the preview again") && ok;
    }

    (:test)
    function testRefusedBatchGoesOneByOne(logger as Test.Logger) as Boolean {
        var day = new Day(1);
        day.open();
        day.controller.completeDraft(day.entry, 0, Time.now().value());
        day.log(1);
        var batch = day.asks(Liftosaur.REQ_LIVE_SETS) && day.rows().size() == 2;
        day.reply(404, refused(Liftosaur.ERR_SET_NOT_FOUND));
        var first = day.asks(Liftosaur.REQ_LIVE_SETS) && day.rows().size() == 1;
        day.reply(200, null);
        var second = day.asks(Liftosaur.REQ_LIVE_SETS) && day.rows().size() == 1;
        day.reply(404, refused(Liftosaur.ERR_SET_NOT_FOUND));
        var left = day.asks(null) && day.state().equals("open");
        var ok = WorkoutTests.check(logger, batch && first && second, "one by one");
        return WorkoutTests.check(logger, left, "the refused set waits for the upload") && ok;
    }

    (:test)
    function testLostReplyIsSentAgain(logger as Test.Logger) as Boolean {
        var day = new Day(1);
        day.open();
        day.log(0);
        var from = System.getTimer();
        day.sync().requestTimedOut();
        day.until(from + 30000);
        var unknown = Model.sameString(day.confirmed(0), Liftosaur.LIVE_UNKNOWN) &&
            (day.sync().liveDue() as Number) - from >= 30000;
        day.drive();
        var again = day.asks(Liftosaur.REQ_LIVE_SETS) && day.rows().size() == 1;
        day.reply(200, null);
        var settled = !Model.sameString(day.confirmed(0), Liftosaur.LIVE_UNKNOWN) && day.asks(null);
        var ok = WorkoutTests.check(logger, unknown, "unknown, retried after 30 s");
        return WorkoutTests.check(logger, again && settled, "resent") && ok;
    }

    (:test)
    function testCorrectionAndDeleteWhileOut(logger as Test.Logger) as Boolean {
        var day = new Day(1);
        day.open();
        day.log(0);
        day.controller.correctSet(day.entry, 0, {"load100" => 6500, "reps" => 7}, Time.now().value());
        day.reply(200, null);
        var corrected = day.asks(Liftosaur.REQ_LIVE_SETS) && day.rows()[0]["completed"]["reps"] == 7;
        day.reply(200, null);
        day.controller.undoSet(day.entry, 0);
        day.drive();
        var deleted = day.asks(Liftosaur.REQ_LIVE_SETS) && day.rows()[0]["completed"] == null;
        var ok = WorkoutTests.check(logger, corrected, "the correction follows");
        return WorkoutTests.check(logger, deleted, "a deleted set is opened") && ok;
    }

    (:test)
    function testHeldSetWaits(logger as Test.Logger) as Boolean {
        var day = new Day(1);
        day.open();
        day.controller.holdSet(LiveLogic.slotKey(day.entry, 0));
        day.log(0);
        var held = day.asks(null);
        day.controller.releaseSets();
        day.drive();
        return WorkoutTests.check(logger, held && day.asks(Liftosaur.REQ_LIVE_SETS),
            "sent once the question is closed");
    }

    (:test)
    function testSaveWithAllConfirmed(logger as Test.Logger) as Boolean {
        var day = new Day(1);
        day.open();
        day.log(0);
        day.reply(200, null);
        day.finish("completed");
        day.upload(1);
        var skipped = day.asks(null) && (day.job()["setsBody"]["sets"] as Array).size() == 0;
        day.sync().continueAsyncWork();
        var finishes = day.asks(Liftosaur.REQ_UPLOAD_FINISH);
        var shown = day.controller.diagnostics().find("Live: open, 1 sets sent") != null;
        QueueTests.reply(day.controller, 200, null);
        var ok = WorkoutTests.check(logger, skipped && finishes, "no sets request");
        return WorkoutTests.check(logger, shown && !day.store.values().hasKey("live"),
            "Diagnostics keeps the line, the record is gone") && ok;
    }

    (:test)
    function testSaveWithOneMissing(logger as Test.Logger) as Boolean {
        var day = new Day(1);
        day.open();
        day.log(0);
        day.reply(200, null);
        day.controller.completeDraft(day.entry, 1, Time.now().value());
        day.finish("completed");
        day.upload(1);
        var posts = day.asks(Liftosaur.REQ_UPLOAD_SETS) && (day.job()["setsBody"]["sets"] as Array).size() == 1;
        return WorkoutTests.check(logger, posts, "only the unsent set");
    }

    (:test)
    function testSaveWhileSending(logger as Test.Logger) as Boolean {
        var day = new Day(1);
        day.open();
        day.log(0);
        day.finish("completed");
        var closed = Model.sameString(day.confirmed(0), Liftosaur.LIVE_UNKNOWN);
        day.sync().continueAsyncWork();
        return WorkoutTests.check(logger, closed && day.asks(Liftosaur.REQ_UPLOAD_PREVIEW),
            "the upload does not wait for the live request");
    }

    (:test)
    function testDiscardSurvivesRestart(logger as Test.Logger) as Boolean {
        var day = new Day(1);
        day.open();
        day.finish("aborted");
        var stored = day.state().equals("discard");
        day.controller = QueueTests.fake(day.store);
        day.controller.resumeUploads();
        day.sync().continueAsyncWork();
        day.drive();
        var deletes = day.asks(Liftosaur.REQ_LIVE_DISCARD) &&
            ((day.sync().fakeRequest() as Dictionary)["body"]["startTime"] as Long) == day.now.toLong() * 1000;
        day.reply(404, refused(Liftosaur.ERR_NO_ACTIVE_WORKOUT));
        var gone = !day.store.values().hasKey("live") && day.asks(null);
        var ok = WorkoutTests.check(logger, stored && deletes, "DELETE with the start time");
        return WorkoutTests.check(logger, gone, "404 counts as done") && ok;
    }

    (:test)
    function testDiscardGoesBeforeUploads(logger as Test.Logger) as Boolean {
        var day = new Day(1);
        day.open();
        day.store.saveUpload(QueueTests.finishJob("s-old", "Pull"));
        day.store.saveUploadQueue(["s-old"]);
        day.finish("aborted");
        day.sync().continueAsyncWork();
        var waits = day.asks(null);
        day.drive();
        var first = day.asks(Liftosaur.REQ_LIVE_DISCARD);
        day.reply(200, null);
        day.sync().continueAsyncWork();
        return WorkoutTests.check(logger, waits && first && day.asks(Liftosaur.REQ_UPLOAD_FINISH),
            "DELETE first, then the queue");
    }

    (:test)
    function testOffAfterUnauthorized(logger as Test.Logger) as Boolean {
        var day = new Day(1);
        day.open();
        day.log(0);
        day.reply(401, null);
        var off = day.state().equals("off") && day.controller.errorCode() == Err.NONE;
        day.log(1);
        return WorkoutTests.check(logger, off && day.asks(null) && day.sync().liveDue() == null &&
            !day.sync().retryWaiting(), "off, nothing shown, no more requests");
    }

    (:test)
    function testStoppedInLiveStep(logger as Test.Logger) as Boolean {
        var day = new Day(1);
        day.open();
        day.controller = QueueTests.fake(day.store);
        day.controller.holdAfterCrash(Breadcrumb.HOLD_LIVE);
        day.controller.resumeUploads();
        day.drive();
        var held = Breadcrumb.hold([Breadcrumb.STEP_LIVE_SEND, 0, 0, 10, 0, 900], 900) == Breadcrumb.HOLD_LIVE;
        return WorkoutTests.check(logger, held && day.state().equals("off") && day.asks(null),
            "the workout resumes with the link off");
    }

    (:test)
    function testCommitWaitsTwoSeconds(logger as Test.Logger) as Boolean {
        var day = new Day(1);
        day.open();
        day.controller.completeDraft(day.entry, 0, Time.now().value());
        day.sync().runDue(System.getTimer() + 500);
        var early = day.asks(null);
        day.drive();
        return WorkoutTests.check(logger, early && day.asks(Liftosaur.REQ_LIVE_SETS), "not before 2 s");
    }

    (:test)
    function testQuietTimes(logger as Test.Logger) as Boolean {
        var rest = {"status" => "active", "rest" => {"state" => "running", "endsAt" => 1000,
            "durationSec" => 90}};
        // The warning at 990 and the end at 1000, each from 3 s before to 3 s after.
        var free = LiveLogic.quietWaitMs(rest, 986, null, null) == 0 &&
            LiveLogic.quietWaitMs(rest, 994, null, null) == 0;
        var after = LiveLogic.quietWaitMs(rest, 1004, null, null) == 0;
        var warning = LiveLogic.quietWaitMs(rest, 987, null, null) == 7000;
        var end = LiveLogic.quietWaitMs(rest, 1003, null, null) == 1000;
        var timed = LiveLogic.quietWaitMs({"status" => "active", "timedRun" => {}}, 0, null, null) == 5000;
        var commit = LiveLogic.quietWaitMs(null, 0, 500, null) == 2700;
        var alert = LiveLogic.quietWaitMs(null, 0, null, 1000) == 2000;
        var ok = WorkoutTests.check(logger, free && after, "allowed outside the windows");
        ok = WorkoutTests.check(logger, warning && end, "around the rest alerts") && ok;
        return WorkoutTests.check(logger, timed && commit && alert, "timed set, commit, alert") && ok;
    }

    (:test)
    function testOlderRecordIsKept(logger as Test.Logger) as Boolean {
        var day = new Day(1);
        day.open();
        day.log(0);
        day.reply(200, null);
        var old = day.record();
        var other = SessionLogic.copyDictionary(old);
        other["id"] = "session-0";
        day.store.saveLive(other);
        day.store.saveUploadQueue(["session-0"]);
        // A new link of the running workout must not take the place of a waiting upload's record.
        day.sync().live().started(day.controller.session() as Dictionary);
        day.drive();
        return WorkoutTests.check(logger, day.asks(null) && Model.sameString(day.record()["id"], "session-0"),
            "kept");
    }
}
