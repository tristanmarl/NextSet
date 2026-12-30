import Toybox.Lang;
import Toybox.Test;

// A day at the 60-set limit (warmups included) to which the lifter added sets on the watch: the
// upload then carries more than 60 sets, because added sets count as working sets only.
module SetLimitTests {

    const START = 1790752141;

    // A day reply of `entries` exercises with `sets` working sets and `warmups` warmups each.
    function dayReply(entries as Number, sets as Number, warmups as Number, prefix as String) as Dictionary {
        var list = [];
        for (var e = 0; e < entries; e++) {
            var id = prefix + "-" + e.toString();
            var working = [];
            for (var s = 0; s < sets; s++) {
                working.add(Phase2Tests.phase2ApiSet(id + "-s" + s.toString(), s, "60kg", 10,
                    null, false, false));
            }
            var warm = [];
            for (var w = 0; w < warmups; w++) {
                warm.add(Phase2Tests.phase2ApiSet(id + "-w" + w.toString(), w, "20kg", 8,
                    null, false, true));
            }
            list.add({"entryId" => "entry_" + e.toString(), "exerciseId" => "exercise_" + e.toString(),
                "equipment" => "barbell", "name" => "Exercise " + e.toString(), "superset" => null,
                "warmupSets" => warm, "sets" => working});
        }
        return {"data" => {"workout" => {"programId" => "x0001xxx", "programName" => "Test Program",
            "dayName" => "Full Day", "dayData" => {"day" => 1, "week" => 1, "dayInWeek" => 1},
            "startTime" => START.toLong() * 1000, "entries" => list}}};
    }

    function session(reply as Dictionary) as Dictionary? {
        var routine = Catalog.parseRoutine(reply, 1, 1);
        if (routine == null) {
            return null;
        }
        var config = {"routines" => [routine], "settings" => {"defaultRestSec" => 90},
            "incrementOverrides" => {}};
        return Catalog.createSession((routine as Dictionary)["id"] as String, "limit-1", 1, START,
            null, config);
    }

    // Adds up to `count` sets, one exercise after the other, as hold UP on the Overview does.
    // Returns the session and how many sets canAddSet let through.
    function addSets(session as Dictionary, count as Number) as Array {
        var current = session;
        var exercises = session["exercises"] as Array;
        var added = 0;
        var refused = 0;
        for (var i = 0; added < count && refused < exercises.size(); i++) {
            var id = (exercises[i % exercises.size()] as Dictionary)["entryId"] as String;
            var next = SessionLogic.addSet(current, id);
            if (next == null) {
                refused++;
                continue;
            }
            refused = 0;
            added++;
            current = next as Dictionary;
        }
        return [current, added];
    }

    // Logs every warmup and working set and ends the workout.
    function logAll(session as Dictionary) as Dictionary? {
        var current = session;
        var exercises = session["exercises"] as Array;
        var now = START;
        for (var e = 0; e < exercises.size(); e++) {
            var id = (exercises[e] as Dictionary)["entryId"] as String;
            while (true) {
                var slot = SessionLogic.activeSlot(UiFormat.exercise(current, id) as Dictionary);
                if (slot < 0) {
                    break;
                }
                now += 10;
                var next = SessionLogic.completeSet(current, id, slot, {"load100" => 6000, "reps" => 10}, now);
                if (next == null) {
                    return null;
                }
                current = next as Dictionary;
            }
        }
        var ended = SessionLogic.copyDictionary(current);
        ended["status"] = "completed";
        ended["endedAt"] = now + 10;
        return ended;
    }

    // The queued job of a workout on that day with `extra` sets added and everything logged.
    function job(entries as Number, sets as Number, warmups as Number, extra as Number) as Dictionary? {
        var made = session(dayReply(entries, sets, warmups, "sync"));
        if (made == null) {
            return null;
        }
        var result = addSets(made as Dictionary, extra);
        var ended = result[1] == extra ? logAll(result[0] as Dictionary) : null;
        return ended == null ? null : UploadLogic.makeJob(ended as Dictionary);
    }

    // Uploads the job through the queue with faked replies; the sets sent, or null when it failed.
    function uploaded(logger as Test.Logger, job as Dictionary, reply as Dictionary) as Array? {
        var store = QueueTests.queueStore([job]);
        var controller = QueueTests.fake(store);
        var id = job["sessionId"] as String;
        controller.retryUploads();
        QueueTests.reply(controller, 200, reply);
        QueueTests.reply(controller, 200, SameDayTests.history([]));
        if (!QueueTests.asking(controller, Liftosaur.REQ_UPLOAD_START, id)) {
            logger.debug("no start request, error " + controller.errorCode().toString());
            return null;
        }
        QueueTests.reply(controller, 200, reply);
        if (!QueueTests.asking(controller, Liftosaur.REQ_UPLOAD_SETS, id)) {
            logger.debug("no sets request, error " + controller.errorCode().toString());
            return null;
        }
        // Read back by a new store, as after a relaunch.
        var fresh = new UploadStoreTests.UploadMemoryStore();
        fresh.shareValuesWith(store);
        var saved = fresh.loadUpload(id);
        if (saved == null) {
            logger.debug("the started job does not load again");
            return null;
        }
        QueueTests.reply(controller, 200, reply);
        if (!QueueTests.asking(controller, Liftosaur.REQ_UPLOAD_FINISH, id)) {
            logger.debug("no finish request, error " + controller.errorCode().toString());
            return null;
        }
        return ((saved as Dictionary)["setsBody"] as Dictionary)["sets"] as Array;
    }

    function appended(sets as Array) as Number {
        var count = 0;
        for (var i = 0; i < sets.size(); i++) {
            count += (sets[i] as Dictionary)["append"] == true ? 1 : 0;
        }
        return count;
    }

    (:test)
    function testSetAddedToAFullDayUploads(logger as Test.Logger) as Boolean {
        var plain = job(10, 4, 2, 0);
        var more = job(10, 4, 2, 1);
        if (plain == null || more == null) {
            return WorkoutTests.check(logger, false, "a day of 60 sets with warmups syncs, takes one more set and is queued");
        }
        var reply = dayReply(10, 4, 2, "live");
        var plainSets = uploaded(logger, plain as Dictionary, reply);
        var moreSets = uploaded(logger, more as Dictionary, reply);
        var ok = WorkoutTests.check(logger, plainSets != null && (plainSets as Array).size() == 60,
            "the planned 60 sets upload");
        return WorkoutTests.check(logger, moreSets != null && (moreSets as Array).size() == 61 &&
            appended(moreSets as Array) == 1, "61 sets upload, the added one as append") && ok;
    }

    // The most a workout can hold: 60 working sets and 4 warmups for each of 12 exercises.
    (:test)
    function testLargestWorkoutUploads(logger as Test.Logger) as Boolean {
        var made = job(12, 1, 4, 48);
        if (made == null) {
            return WorkoutTests.check(logger, false, "12 exercises take 48 more sets and are queued");
        }
        var sets = uploaded(logger, made as Dictionary, dayReply(12, 1, 4, "live"));
        return WorkoutTests.check(logger, sets != null && (sets as Array).size() == Model.MAX_MAPPED_SETS &&
            appended(sets as Array) == 48, "all 108 sets upload, 48 of them as append");
    }

    // One set more than a workout can hold is still refused.
    (:test)
    function testMappedSetLimit(logger as Test.Logger) as Boolean {
        var started = UploadMaps.withStartedWorkout(job(12, 1, 4, 48) as Dictionary,
            dayReply(12, 1, 4, "live")) as Dictionary;
        var sets = (started["setsBody"] as Dictionary)["sets"] as Array;
        var fits = Model.validUpload(started) && Model.validMappedJob(started);
        sets.add(sets[0]);
        var over = Model.validUpload(started) || Model.validMappedJob(started);
        return WorkoutTests.check(logger, fits && !over, "108 mapped sets are valid, 109 are not");
    }

    // Names and ids as long as they may be; Liftosaur's set ids have six letters.
    (:test)
    function testLargestStartedJobFitsStorage(logger as Test.Logger) as Boolean {
        var started = UploadMaps.withStartedWorkout(job(12, 1, 4, 48) as Dictionary,
            dayReply(12, 1, 4, "live")) as Dictionary;
        var exercises = started["exercises"] as Array;
        for (var i = 0; i < exercises.size(); i++) {
            var exercise = exercises[i] as Dictionary;
            exercise["name"] = WorkoutTests.fixtureRepeat("N", 64);
            exercise["liftosaurEntryId"] = WorkoutTests.fixtureRepeat("L", 64);
        }
        var sets = (started["setsBody"] as Dictionary)["sets"] as Array;
        for (var i = 0; i < sets.size(); i++) {
            var set = sets[i] as Dictionary;
            set["entryId"] = WorkoutTests.fixtureRepeat("L", 64);
            set["setId"] = "abcdef";
        }
        return WorkoutTests.check(logger, WorkoutTests.fixtureCommitSize(logger,
            new UploadStoreTests.UploadMemoryStore(), "upload.limit-1", started),
            "the largest started job stays under the 32 KB of one stored value");
    }

    // The sets reply is as large as the day itself: the job is loaded and saved by the step after
    // it, when the reply is no longer in memory.
    (:test)
    function testSetsReplyIsSavedInItsOwnStep(logger as Test.Logger) as Boolean {
        var store = QueueTests.queueStore([QueueTests.setsJob("s-one")]);
        var controller = QueueTests.fake(store);
        var sync = controller.liftosaurSync();
        controller.retryUploads();
        QueueTests.reply(controller, 200, QueueTests.matchingReply());
        var asked = QueueTests.asking(controller, Liftosaur.REQ_UPLOAD_SETS, "s-one");
        sync.onApiReply(200, QueueTests.matchingReply(), sync.requestNumber());
        var waiting = (store.loadUpload("s-one") as Dictionary)["state"];
        var steps = sync.pendingSteps();
        var quiet = QueueTests.idle(controller);
        sync.runPendingStep();
        var saved = (store.loadUpload("s-one") as Dictionary)["state"];
        var ok = WorkoutTests.check(logger, asked && Model.sameString(waiting, Liftosaur.STATE_SETS) &&
            steps == 1 && quiet, "the sets reply only stages the save");
        return WorkoutTests.check(logger, Model.sameString(saved, Liftosaur.STATE_FINISH) &&
            QueueTests.asking(controller, Liftosaur.REQ_UPLOAD_FINISH, "s-one"),
            "its step saves the job and asks to finish") && ok;
    }

    // A workout an older version refused is still queued with its error: the next launch sends it.
    (:test)
    function testRefusedJobUploadsAfterTheUpdate(logger as Test.Logger) as Boolean {
        var stuck = job(10, 4, 2, 1) as Dictionary;
        stuck["lastError"] = Liftosaur.ERR_PROGRAM_CHANGED;
        var store = QueueTests.queueStore([stuck]);
        var controller = QueueTests.fake(store);
        var reply = dayReply(10, 4, 2, "live");
        controller.resumeUploads();
        QueueTests.drive(controller);
        QueueTests.reply(controller, 200, reply);
        QueueTests.reply(controller, 200, SameDayTests.history([]));
        QueueTests.reply(controller, 200, reply);
        var sending = QueueTests.asking(controller, Liftosaur.REQ_UPLOAD_SETS, "limit-1");
        var saved = store.loadUpload("limit-1") as Dictionary;
        return WorkoutTests.check(logger, sending && saved["lastError"] == null &&
            ((saved["setsBody"] as Dictionary)["sets"] as Array).size() == 61,
            "a job refused for its 61 sets uploads without the lifter doing anything");
    }
}
