import Toybox.Lang;
import Toybox.Test;

// Routines are refreshed at launch, quietly, and no sync runs around a workout.
module RefreshTests {

    const NOW = 1790752141;

    // Key, one cached routine and config; no journal.
    function cachedStore() as UploadStoreTests.UploadMemoryStore {
        var store = new UploadStoreTests.UploadMemoryStore();
        var seed = Catalog.parseRoutine(ProbeTests.dayReply("Seed", 1, 1, "s"), 1, 1) as Dictionary;
        SyncTests.syncSeedStore(store, seed);
        store.saveApiKey("lftsk_test_fake_0000");
        return store;
    }

    // A controller after launch with a due refresh whose first request is open.
    function launched(store as UploadStoreTests.UploadMemoryStore) as SessionController {
        LiftosaurLogic.saveSyncTime(null);
        var controller = QueueTests.fake(store);
        controller.retryUploads();
        controller.launchRefresh(NOW);
        QueueTests.drive(controller);
        return controller;
    }

    (:test)
    function testRefreshDue(logger as Test.Logger) as Boolean {
        var never = LiftosaurLogic.refreshDue(null, NOW);
        var old = LiftosaurLogic.refreshDue(NOW - 21601, NOW);
        var fresh = !LiftosaurLogic.refreshDue(NOW - 21600, NOW) && !LiftosaurLogic.refreshDue(NOW, NOW);
        var future = LiftosaurLogic.refreshDue(NOW + 60, NOW);
        return WorkoutTests.check(logger, never && old && fresh && future, "refresh after 6 hours");
    }

    (:test)
    function testRefreshRunsAfterUploads(logger as Test.Logger) as Boolean {
        LiftosaurLogic.saveSyncTime(null);
        var store = QueueTests.queueStore([QueueTests.finishJob("s-one", "Push")]);
        var controller = QueueTests.fake(store);
        controller.retryUploads();
        controller.launchRefresh(NOW);
        QueueTests.drive(controller);
        var uploadFirst = QueueTests.asking(controller, Liftosaur.REQ_UPLOAD_FINISH, "s-one") &&
            store.loadRoutineSync() == null;
        QueueTests.reply(controller, 200, null);
        var then = QueueTests.asking(controller, Liftosaur.REQ_SYNC_NEXT, null);
        return WorkoutTests.check(logger, uploadFirst && then, "upload first, then the refresh");
    }

    (:test)
    function testRefreshNotDueDoesNothing(logger as Test.Logger) as Boolean {
        var store = cachedStore();
        LiftosaurLogic.saveSyncTime(NOW - 100);
        var controller = QueueTests.fake(store);
        controller.retryUploads();
        var writes = store.writes.size();
        controller.launchRefresh(NOW);
        QueueTests.drive(controller);
        var nothing = QueueTests.idle(controller) && store.loadRoutineSync() == null;
        return WorkoutTests.check(logger, nothing && store.writes.size() == writes,
            "not due: no journal, no write, no request");
    }

    (:test)
    function testQuietSuccessAndSyncTime(logger as Test.Logger) as Boolean {
        var controller = launched(cachedStore());
        var asked = QueueTests.asking(controller, Liftosaur.REQ_SYNC_NEXT, null);
        QueueTests.syncOneDay(controller);
        var silent = controller.infoNotice() == null && controller.errorCode() == Err.NONE;
        var stamped = LiftosaurLogic.loadSyncTime() != null;
        return WorkoutTests.check(logger, asked && silent && stamped,
            "a quiet sync shows no notice and records its time");
    }

    (:test)
    function testQuietFailure(logger as Test.Logger) as Boolean {
        var codes = [500, -104, 400, 200];
        var ok = true;
        for (var i = 0; i < codes.size(); i++) {
            LiftosaurLogic.saveSyncProblem(null);
            var store = cachedStore();
            var controller = launched(store);
            QueueTests.reply(controller, codes[i] as Number, {});
            QueueTests.drive(controller);
            var silent = controller.errorCode() == Err.NONE && controller.infoNotice() == null;
            var noRetry = controller.liftosaurSync().retryAttempts() == 0 && QueueTests.idle(controller);
            var dropped = store.loadRoutineSync() == null && controller.routineDays().size() == 1;
            var reason = LiftosaurLogic.loadSyncProblem() != null;
            ok = WorkoutTests.check(logger, silent && noRetry && dropped && reason,
                "quiet failure " + codes[i].toString()) && ok;
        }
        var rejected = launched(cachedStore());
        QueueTests.reply(rejected, 401, null);
        ok = WorkoutTests.check(logger, rejected.errorCode() == Err.LIFTOSAUR_UNAUTHORIZED,
            "a rejected key is still shown") && ok;
        var empty = new UploadStoreTests.UploadMemoryStore();
        empty.saveApiKey("lftsk_test_fake_0000");
        var bare = launched(empty);
        QueueTests.reply(bare, 500, null);
        ok = WorkoutTests.check(logger, bare.errorCode() == Err.NO_RESPONSE_WILL_RETRY &&
            bare.liftosaurSync().retryAttempts() == 1, "without routines the error shows") && ok;
        LiftosaurLogic.saveSyncProblem(null);
        return ok;
    }

    // Home has shown the days and the config was released or is still loaded: quiet either way.
    (:test)
    function testQuietWithAndWithoutLoadedConfig(logger as Test.Logger) as Boolean {
        var ok = true;
        for (var i = 0; i < 2; i++) {
            LiftosaurLogic.saveSyncTime(null);
            var controller = QueueTests.fake(cachedStore());
            if (i == 0) {
                controller.routineDays();
            }
            controller.launchRefresh(NOW);
            QueueTests.drive(controller);
            var asked = QueueTests.asking(controller, Liftosaur.REQ_SYNC_NEXT, null);
            QueueTests.reply(controller, 500, null);
            ok = WorkoutTests.check(logger, asked && controller.errorCode() == Err.NONE &&
                controller.routineDays().size() == 1,
                i == 0 ? "quiet with the config loaded" : "quiet before anything was read") && ok;
        }
        LiftosaurLogic.saveSyncProblem(null);
        return ok;
    }

    (:test)
    function testManualSyncIsNeverQuiet(logger as Test.Logger) as Boolean {
        var controller = launched(cachedStore());
        controller.syncRoutines();
        var restarted = QueueTests.asking(controller, Liftosaur.REQ_SYNC_NEXT, null);
        QueueTests.reply(controller, 400, null);
        return WorkoutTests.check(logger, restarted && controller.errorCode() == Err.ROUTINE_SYNC_REQUEST_FAILED,
            "a manual sync during a quiet one reports its errors");
    }

    (:test)
    function testInterruptedQuietSyncResumesQuietly(logger as Test.Logger) as Boolean {
        var store = cachedStore();
        launched(store);
        // The app is left while the request is open.
        var relaunched = QueueTests.fake(SyncStageTests.relaunch(store));
        relaunched.retryUploads();
        var resumed = QueueTests.asking(relaunched, Liftosaur.REQ_SYNC_NEXT, null);
        QueueTests.reply(relaunched, 500, null);
        return WorkoutTests.check(logger, resumed && relaunched.errorCode() == Err.NONE,
            "the resumed automatic sync stays quiet");
    }

    (:test)
    function testWorkoutStartPausesSync(logger as Test.Logger) as Boolean {
        var store = SyncStageTests.stageStore(SyncStageTests.stageJournalFor("1cc9198d"));
        store.saveApiKey("lftsk_test_fake_0000");
        var controller = QueueTests.fake(store);
        var sync = controller.liftosaurSync();
        var id = (controller.routineDays()[0] as Dictionary)["id"] as String;
        controller.retryUploads();
        QueueTests.reply(controller, 200, Issue2Tests.issue2Day1());
        var staged = sync.pendingSteps() == 3;
        var prepared = controller.prepareWorkoutStart(id, NOW);
        sync.runPendingStep();
        sync.continueAsyncWork();
        var journal = store.loadRoutineSync() as Dictionary;
        var stopped = sync.pendingSteps() == 0 && QueueTests.idle(controller) && journal["index"] == 0 &&
            store.loadPair("routine.sync-2-d1") == null;
        controller.handleApiResponse(Liftosaur.REQ_SYNC_DAY, null, 200, Issue2Tests.issue2Day1());
        var dropped = sync.pendingSteps() == 0;
        // The start fails: the sync goes on.
        controller.cancelWorkoutStart();
        QueueTests.drive(controller);
        var resumed = QueueTests.asking(controller, Liftosaur.REQ_SYNC_DAY, null);
        var ok = WorkoutTests.check(logger, staged && prepared && stopped, "no step runs once a workout starts");
        ok = WorkoutTests.check(logger, dropped, "a reply during the workout is dropped") && ok;
        return WorkoutTests.check(logger, resumed, "a failed start resumes the sync") && ok;
    }

    (:test)
    function testUploadGoesFirstAfterWorkout(logger as Test.Logger) as Boolean {
        var store = QueueTests.queueStore([QueueTests.finishJob("s-one", "Push")]);
        store.commitPair("rsync", SyncStageTests.stageJournalFor("1cc9198d"));
        var controller = QueueTests.fake(store);
        controller.liftosaurSync().pauseForWorkout();
        controller.retryUploads();
        var uploadFirst = QueueTests.asking(controller, Liftosaur.REQ_UPLOAD_FINISH, "s-one");
        QueueTests.reply(controller, 200, null);
        var oneSync = QueueTests.asking(controller, Liftosaur.REQ_SYNC_NEXT, null);
        QueueTests.syncOneDay(controller);
        var done = QueueTests.idle(controller) && store.loadRoutineSync() == null;
        return WorkoutTests.check(logger, uploadFirst && oneSync && done, "upload first, then one sync");
    }

    (:test)
    function testStartAfterPivotUsesTheNewRoutine(logger as Test.Logger) as Boolean {
        var store = cachedStore();
        var controller = QueueTests.fake(store);
        var oldId = (controller.routineDays()[0] as Dictionary)["id"] as String;
        controller.syncRoutines();
        QueueTests.syncOneDay(controller);
        var newId = (controller.routineDays()[0] as Dictionary)["id"] as String;
        var replaced = !Model.sameString(oldId, newId);
        var started = controller.prepareWorkoutStart(oldId, NOW);
        controller.cancelWorkoutStart();
        var unknown = !controller.prepareWorkoutStart("sync-9-d1", NOW) &&
            controller.errorCode() == Err.ROUTINE_NOT_FOUND;
        return WorkoutTests.check(logger, replaced && started && unknown,
            "a superseded routine id starts its successor");
    }
}
