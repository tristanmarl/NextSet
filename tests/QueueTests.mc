import Toybox.Lang;
import Toybox.Test;

// A permanently failed upload does not block the ones behind it, and an upload that left
// exercises out says so.
module QueueTests {

    // A queued job that only needs its finish request.
    function finishJob(id as String, name as String) as Dictionary {
        var job = UploadStoreTests.uploadStoreTestJob(id);
        var routine = job["routine"] as Dictionary;
        routine["name"] = name;
        job["state"] = "finish";
        job["setsBody"] = {"sets" => [{"entryId" => "exercise-1", "setId" => "set-1",
            "completed" => {"reps" => 8, "weight" => "55.5kg"}}]};
        return job;
    }

    function queueStore(jobs as Array) as UploadStoreTests.UploadMemoryStore {
        var store = new UploadStoreTests.UploadMemoryStore();
        var ids = [];
        for (var i = 0; i < jobs.size(); i++) {
            var job = jobs[i] as Dictionary;
            store.saveUpload(job);
            ids.add(job["sessionId"]);
        }
        store.saveUploadQueue(ids);
        store.saveApiKey("lftsk_test_fake_0000");
        return store;
    }

    // No network and no timers: requests are answered with reply().
    function fake(store as UploadStoreTests.UploadMemoryStore) as SessionController {
        var controller = new SessionController(store);
        controller.liftosaurSync().useFakeTransport();
        return controller;
    }

    // A preview or start reply is mapped by the next timer step, which runs here at once.
    function reply(controller as SessionController, code as Number, data as Dictionary?) as Void {
        var sync = controller.liftosaurSync();
        var purpose = sync.requestPurpose();
        sync.onApiReply(code, data, sync.requestNumber());
        if (purpose != null && !Model.sameString(purpose, Liftosaur.REQ_SYNC_NEXT) &&
            !Model.sameString(purpose, Liftosaur.REQ_SYNC_DAY)) {
            while (sync.pendingSteps() > 0) {
                sync.runPendingStep();
            }
        }
    }

    // What the 150 ms timer does on a watch.
    function drive(controller as SessionController) as Void {
        var sync = controller.liftosaurSync();
        do {
            sync.continueAsyncWork();
        } while (sync.pendingSteps() > 0);
    }

    // Answers a whole one-day routine sync, from its first request on.
    function syncOneDay(controller as SessionController) as Void {
        reply(controller, 200, ProbeTests.dayReply("Day A", 1, 1, "n"));
        drive(controller);
        reply(controller, 200, ProbeTests.dayReply("Day A", 1, 1, "d"));
        drive(controller);
        reply(controller, 404, ProbeTests.notFound());
        drive(controller);
    }

    function asking(controller as SessionController, purpose as String, uploadId as String?) as Boolean {
        var sync = controller.liftosaurSync();
        var samePurpose = Model.sameString(sync.requestPurpose(), purpose);
        var sameId = uploadId == null || Model.sameString(sync.requestUploadId(), uploadId);
        return samePurpose && sameId;
    }

    function idle(controller as SessionController) as Boolean {
        return controller.liftosaurSync().requestPurpose() == null;
    }

    function invalid() as Dictionary {
        return {"error" => {"code" => "invalid_input", "message" => "x"}};
    }

    // A job that still has to start: preview, history check, start, sets, finish.
    function startJob(id as String) as Dictionary {
        var job = UploadLogic.makeJob(Phase2Tests.phase2UploadSession("weight", false, 1790752141,
            1790752201)) as Dictionary;
        job["sessionId"] = id;
        return job;
    }

    // The preview or start reply that maps to startJob (a start reply must carry its start time).
    function matchingReply() as Dictionary {
        return Phase2Tests.phase2ApiWorkout("DayBx", 1790752141000l, "Row", false, false, "p");
    }

    // A started job: state "sets" with the ids of matchingReply().
    function setsJob(id as String) as Dictionary {
        return UploadMaps.withStartedWorkout(startJob(id), matchingReply()) as Dictionary;
    }

    function secondUntouched(store as UploadStoreTests.UploadMemoryStore) as Boolean {
        var job = store.loadUpload("s-two") as Dictionary;
        var stillStart = Model.sameString(job["state"], Liftosaur.STATE_START);
        return stillStart && job["lastError"] == null;
    }

    // A preview that does not map stops at the start of the job: the next one goes on. So does a
    // refused preview, and the refresh runs before the failed job's notice comes back.
    (:test)
    function testFailedPreviewDoesNotBlockTheNext(logger as Test.Logger) as Boolean {
        LiftosaurLogic.saveSyncProblem(null);
        var store = queueStore([startJob("s-one"), finishJob("s-two", "Pull")]);
        var controller = fake(store);
        controller.retryUploads();
        var first = asking(controller, Liftosaur.REQ_UPLOAD_PREVIEW, "s-one");
        reply(controller, 400, invalid());
        var second = asking(controller, Liftosaur.REQ_UPLOAD_FINISH, "s-two");
        reply(controller, 200, null);
        var refresh = asking(controller, Liftosaur.REQ_SYNC_NEXT, null);
        syncOneDay(controller);
        var ids = store.loadUploadQueue() as Array;
        var kept = ids.size() == 1 && Model.sameString(ids[0], "s-one");
        var shown = controller.errorCode() == Err.WORKOUT_UPLOAD_FAILED && idle(controller);
        var ok = WorkoutTests.check(logger, first && second, "the second job uploads in the same run");
        ok = WorkoutTests.check(logger, refresh && kept, "the refresh runs; the failed job stays queued") && ok;
        ok = WorkoutTests.check(logger, shown, "its notice is on Home at the end") && ok;
        // Every trigger tries the failed job again.
        controller.retryUploads();
        var again = asking(controller, Liftosaur.REQ_UPLOAD_PREVIEW, "s-one");
        reply(controller, 400, invalid());
        var still = controller.errorCode() == Err.WORKOUT_UPLOAD_FAILED && idle(controller);
        controller.syncRoutines();
        syncOneDay(controller);
        var manual = asking(controller, Liftosaur.REQ_UPLOAD_PREVIEW, "s-one");
        return WorkoutTests.check(logger, again && still && manual, "retry and manual sync try it again") && ok;
    }

    (:test)
    function testPreviewMismatchGoesOn(logger as Test.Logger) as Boolean {
        var store = queueStore([startJob("s-one"), finishJob("s-two", "Pull")]);
        var controller = fake(store);
        controller.retryUploads();
        reply(controller, 200, ProbeTests.dayReply("Other", 1, 1, "m"));
        var next = asking(controller, Liftosaur.REQ_UPLOAD_FINISH, "s-two");
        reply(controller, 400, invalid());
        var ids = store.loadUploadQueue() as Array;
        var ok = WorkoutTests.check(logger, next, "a changed program does not block the next job");
        // The finish failure stops the queue and is what Home shows.
        return WorkoutTests.check(logger, ids.size() == 2 && idle(controller) &&
            controller.errorCode() == Err.WORKOUT_UPLOAD_FAILED, "a finish failure stops the queue") && ok;
    }

    (:test)
    function testRefusedStartGoesOn(logger as Test.Logger) as Boolean {
        var store = queueStore([startJob("s-one"), finishJob("s-two", "Pull")]);
        var controller = fake(store);
        controller.retryUploads();
        reply(controller, 200, matchingReply());
        reply(controller, 200, SameDayTests.history([]));
        var started = asking(controller, Liftosaur.REQ_UPLOAD_START, "s-one");
        reply(controller, 422, {"error" => {"code" => "program_error", "message" => "x"}});
        var next = asking(controller, Liftosaur.REQ_UPLOAD_FINISH, "s-two");
        return WorkoutTests.check(logger, started && next, "a refused start does not block the next job");
    }

    (:test)
    function testUnreadableStartReplyStops(logger as Test.Logger) as Boolean {
        var store = queueStore([startJob("s-one"), startJob("s-two")]);
        var controller = fake(store);
        controller.retryUploads();
        reply(controller, 200, matchingReply());
        reply(controller, 200, SameDayTests.history([]));
        reply(controller, -402, null);
        var stopped = idle(controller) && controller.errorCode() == Err.WORKOUT_UPLOAD_RESPONSE_TOO_LARGE;
        return WorkoutTests.check(logger, stopped && secondUntouched(store),
            "the start may have succeeded: the queue stops");
    }

    (:test)
    function testSetsAndFinishFailuresStop(logger as Test.Logger) as Boolean {
        var states = [Liftosaur.STATE_SETS, Liftosaur.STATE_FINISH];
        var ok = true;
        for (var i = 0; i < states.size(); i++) {
            var first = setsJob("s-one");
            first["state"] = states[i];
            var store = queueStore([first, startJob("s-two")]);
            var controller = fake(store);
            controller.retryUploads();
            if (Model.sameString(states[i], Liftosaur.STATE_SETS)) {
                // The resume start reacquires the set ids, then the sets are refused.
                reply(controller, 200, matchingReply());
            }
            reply(controller, 422, {"error" => {"code" => "program_error", "message" => "x"}});
            var stopped = idle(controller) && controller.errorCode() == Err.WORKOUT_UPLOAD_PROGRAM_ERROR;
            ok = WorkoutTests.check(logger, stopped && secondUntouched(store),
                "program_error on " + (states[i] as String) + " stops; the next job is untouched") && ok;
        }
        var resume = setsJob("s-one");
        var refused = queueStore([resume, startJob("s-two")]);
        var controller = fake(refused);
        controller.retryUploads();
        var asked = asking(controller, Liftosaur.REQ_UPLOAD_RESUME_SETS, "s-one");
        reply(controller, 400, invalid());
        return WorkoutTests.check(logger, asked && idle(controller) && secondUntouched(refused),
            "a refused resume start stops the queue") && ok;
    }

    (:test)
    function testMismatchAfterStartStops(logger as Test.Logger) as Boolean {
        var store = queueStore([startJob("s-one"), startJob("s-two")]);
        var controller = fake(store);
        controller.retryUploads();
        reply(controller, 200, matchingReply());
        reply(controller, 200, SameDayTests.history([]));
        var started = asking(controller, Liftosaur.REQ_UPLOAD_START, "s-one");
        reply(controller, 200, ProbeTests.dayReply("Other", 1, 1, "m"));
        var stopped = idle(controller) && controller.errorCode() == Err.WORKOUT_UPLOAD_MAPPING;
        return WorkoutTests.check(logger, started && stopped && secondUntouched(store),
            "a mapping that fails after the start stops the queue");
    }

    (:test)
    function testKeyAndServerFailuresStopTheQueue(logger as Test.Logger) as Boolean {
        var codes = [401, 403, 503, -104, 409];
        var errors = [Err.LIFTOSAUR_UNAUTHORIZED, Err.LIFTOSAUR_UNAUTHORIZED, Err.NO_RESPONSE_WILL_RETRY,
            Err.PHONE_NOT_CONNECTED, Err.WORKOUT_UPLOAD_BLOCKED];
        var ok = true;
        for (var i = 0; i < codes.size(); i++) {
            var code = codes[i] as Number;
            var store = queueStore([finishJob("s-one", "Push"), finishJob("s-two", "Pull")]);
            var controller = fake(store);
            controller.retryUploads();
            reply(controller, code, code == 409 ?
                {"error" => {"code" => Liftosaur.ERR_ALREADY_ACTIVE, "message" => "x"}} : null);
            var stopped = idle(controller) && controller.errorCode() == errors[i];
            ok = WorkoutTests.check(logger, stopped, "stops the whole queue: " + code.toString()) && ok;
        }
        return ok;
    }

    (:test)
    function testNoticeAndSkipUseTheStuckJob(logger as Test.Logger) as Boolean {
        var stuck = finishJob("s-two", "Pull");
        stuck["lastError"] = "program_changed";
        var store = queueStore([finishJob("s-one", "Push"), stuck]);
        var controller = fake(store);
        var restored = controller.errorCode() == Err.WORKOUT_UPLOAD_MAPPING;
        var name = controller.stuckUploadName();
        var skipped = controller.skipUpload();
        var ids = store.loadUploadQueue() as Array;
        var ok = WorkoutTests.check(logger, restored, "launch shows the first job that has an error");
        ok = WorkoutTests.check(logger, Model.sameString(name, "Pull") && controller.stuckUploadName() == null,
            "the menu names the stuck workout") && ok;
        return WorkoutTests.check(logger, skipped && ids.size() == 1 && Model.sameString(ids[0], "s-one"),
            "skip retires the stuck job, not the head") && ok;
    }

    (:test)
    function testJobErrorCodes(logger as Test.Logger) as Boolean {
        var none = LiftosaurLogic.uploadErrorCode({"state" => "start"}) == Err.NONE;
        var tooLarge = LiftosaurLogic.uploadErrorCode({"state" => "start", "lastError" => "http--402"}) ==
            Err.WORKOUT_UPLOAD_RESPONSE_TOO_LARGE;
        var key = LiftosaurLogic.uploadErrorCode({"state" => "start", "lastError" => "http-401"}) ==
            Err.LIFTOSAUR_UNAUTHORIZED;
        var same = LiftosaurLogic.uploadErrorCode({"state" => "start", "lastError" => "same_day"}) ==
            Err.WORKOUT_UPLOAD_SAME_DAY;
        var blocked = LiftosaurLogic.uploadErrorCode({"state" => "blocked"}) == Err.WORKOUT_UPLOAD_BLOCKED;
        return WorkoutTests.check(logger, none && tooLarge && key && same && blocked, "job errors map to Err codes");
    }

    (:test)
    function testMissedExerciseTexts(logger as Test.Logger) as Boolean {
        var one = Model.sameString(LiftosaurLogic.missedNotice(1), "Uploaded · 1 exercise missing");
        var two = Model.sameString(LiftosaurLogic.missedNotice(2), "Uploaded · 2 exercises missing");
        var detail = Model.sameString(LiftosaurLogic.missedDetail(["Row", "Curl"]), "Not in Liftosaur: Row, Curl");
        var long = LiftosaurLogic.missedDetail([WorkoutTests.fixtureRepeat("x", 200)]).length() == 120;
        return WorkoutTests.check(logger, one && two && detail && long, "missed exercise texts");
    }

    (:test)
    function testMissedExerciseNoticeSurvivesRefresh(logger as Test.Logger) as Boolean {
        LiftosaurLogic.saveUploadProblem(null);
        var job = finishJob("s-one", "Push");
        job["missed"] = ["Row"];
        var store = queueStore([job]);
        var controller = fake(store);
        controller.retryUploads();
        reply(controller, 200, null);
        var refresh = asking(controller, Liftosaur.REQ_SYNC_NEXT, null);
        syncOneDay(controller);
        var notice = Model.sameString(controller.infoNotice(), "Uploaded · 1 exercise missing");
        var shown = controller.diagnostics().find("Last upload: Not in Liftosaur: Row") != null;
        var ok = WorkoutTests.check(logger, refresh && notice && controller.errorCode() == Err.NONE,
            "the notice survives the refresh sync");
        ok = WorkoutTests.check(logger, shown, "Diagnostics names the exercise") && ok;
        // A later complete upload clears it.
        var next = finishJob("s-two", "Pull");
        store.saveUpload(next);
        store.saveUploadQueue(["s-two"]);
        controller.retryUploads();
        reply(controller, 200, null);
        // Its own refresh is running by now, so no notice is left at all.
        var cleared = LiftosaurLogic.loadUploadProblem() == null && controller.infoNotice() == null;
        return WorkoutTests.check(logger, cleared, "a complete upload clears it") && ok;
    }

    // The job waits for a retry, also after a relaunch, and the queue neither skips nor moves on.
    function waitsForRetry(controller as SessionController,
                           store as UploadStoreTests.UploadMemoryStore) as Boolean {
        var job = store.loadUpload("s-one") as Dictionary;
        var retried = LiftosaurLogic.retryableError(job["lastError"]);
        var notice = controller.errorCode() == Err.NO_RESPONSE_WILL_RETRY;
        var held = idle(controller) && secondUntouched(store);
        return retried && notice && held;
    }

    (:test)
    function testUnreadableUploadReplyIsRetried(logger as Test.Logger) as Boolean {
        // Replies before the unreadable one, per case: preview, start, resume.
        var ok = true;
        var codes = [200, -400];
        for (var c = 0; c < codes.size(); c++) {
            for (var i = 0; i < 3; i++) {
                var first = i == 2 ? setsJob("s-one") : startJob("s-one");
                var store = queueStore([first, startJob("s-two")]);
                var controller = fake(store);
                controller.retryUploads();
                if (i == 1) {
                    reply(controller, 200, matchingReply());
                    reply(controller, 200, SameDayTests.history([]));
                }
                reply(controller, codes[c] as Number, null);
                ok = WorkoutTests.check(logger, waitsForRetry(controller, store),
                    "unreadable reply " + codes[c] + ", case " + i) && ok;
            }
        }
        // -400 to the two writes: retried, not applied and not final.
        var states = [Liftosaur.STATE_SETS, Liftosaur.STATE_FINISH];
        for (var i = 0; i < states.size(); i++) {
            var first = setsJob("s-one");
            first["state"] = states[i];
            var store = queueStore([first, startJob("s-two")]);
            var controller = fake(store);
            controller.retryUploads();
            if (i == 0) {
                reply(controller, 200, matchingReply());
            }
            reply(controller, -400, null);
            var kept = Model.sameString((store.loadUpload("s-one") as Dictionary)["state"], states[i]);
            ok = WorkoutTests.check(logger, kept && waitsForRetry(controller, store),
                "-400 on " + (states[i] as String)) && ok;
        }
        return ok;
    }
}
