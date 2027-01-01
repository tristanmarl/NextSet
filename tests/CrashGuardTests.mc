import Toybox.Application;
import Toybox.Lang;
import Toybox.Test;
import Toybox.Time;

// Work that stopped the app is not started again by itself.
module CrashGuardTests {

    const NOW = 1790752141;
    const VERSION = 700;

    function cleanUp() as Void {
        Application.Storage.deleteValue(Breadcrumb.KEY);
        Application.Storage.deleteValue(Breadcrumb.KEY_LAST);
        LiftosaurLogic.saveSyncProblem(null);
        LiftosaurLogic.saveHookProblem(null);
    }

    // The previous run died in `step` (0: it did not), then the app starts as NextSetApp.onStart does.
    function launch(store as UploadStoreTests.UploadMemoryStore, step as Number,
                    version as Number) as SessionController {
        if (step != 0) {
            Breadcrumb.enter(step, 1, 1);
        }
        Breadcrumb.onLaunch(version);
        var controller = QueueTests.fake(store);
        controller.holdAfterCrash(Breadcrumb.hold(Breadcrumb.last(), version));
        controller.restoreWebhookNotice();
        controller.resumeUploads();
        controller.launchRefresh(NOW);
        QueueTests.drive(controller);
        return controller;
    }

    // A fresh start of the scenario: no old record, no last sync, default settings.
    function reset() as Void {
        cleanUp();
        LiftosaurLogic.saveSyncTime(null);
        Prefs.useTestStore({});
    }

    function syncStore() as UploadStoreTests.UploadMemoryStore {
        var store = RefreshTests.cachedStore();
        store.commitPair("rsync", SyncStageTests.stageJournalFor("1cc9198d"));
        return store;
    }

    function twoJobs() as UploadStoreTests.UploadMemoryStore {
        return QueueTests.queueStore([QueueTests.finishJob("s-one", "Push"),
            QueueTests.finishJob("s-two", "Pull")]);
    }

    (:test)
    function testHoldPerStep(logger as Test.Logger) as Boolean {
        var expected = [0, 1, 1, 1, 1, 1, 1, 2, 2, 2, 3, 0, 0, 4, 4, 4, 4, 0];
        var ok = true;
        for (var step = 0; step < expected.size(); step++) {
            var held = Breadcrumb.hold([step, 1, 1, 40, 3, VERSION], VERSION);
            ok = WorkoutTests.check(logger, held == expected[step], "step " + step.toString()) && ok;
        }
        var bad = [null, 7, "crumb", [], {}, [3, 1, 1, 40, 3], ["3", 1, 1, 40, 3, VERSION],
            [3, 1, 1, null, 3, VERSION], [3, 1, 1, 40, 3, "700"], [3, 1, 1, 40, 3, null],
            [-1, 1, 1, 40, 3, VERSION], [3, 1, 1, 40, 3, VERSION - 1]];
        for (var i = 0; i < bad.size(); i++) {
            ok = WorkoutTests.check(logger, Breadcrumb.hold(bad[i], VERSION) == Breadcrumb.HOLD_NONE,
                "no hold for record " + i.toString()) && ok;
        }
        return ok;
    }

    (:test)
    function testSyncCrashHoldsTheSync(logger as Test.Logger) as Boolean {
        reset();
        var store = syncStore();
        var controller = launch(store, Breadcrumb.STEP_SYNC_DAY, VERSION);
        var sync = controller.liftosaurSync();
        var quiet = QueueTests.idle(controller) && store.loadRoutineSync() != null && sync.pendingSteps() == 0;
        var shown = controller.errorCode() == Err.ROUTINE_SYNC_STOPPED_APP;
        var ok = WorkoutTests.check(logger, quiet && shown, "no request; the journal stays; 57 on Home");
        sync.retryNow();
        sync.pauseForWorkout();
        sync.resumeAfterFailedStart();
        QueueTests.drive(controller);
        ok = WorkoutTests.check(logger, QueueTests.idle(controller) && !sync.retryWaiting(),
            "neither a retry nor a failed start resumes it") && ok;
        // The pivot died and its journal is gone: no refresh either.
        reset();
        var bare = RefreshTests.cachedStore();
        var after = launch(bare, Breadcrumb.STEP_SYNC_PIVOT, VERSION);
        ok = WorkoutTests.check(logger, QueueTests.idle(after) && bare.loadRoutineSync() == null,
            "no launch refresh") && ok;
        cleanUp();
        return ok;
    }

    (:test)
    function testManualSyncLiftsTheHold(logger as Test.Logger) as Boolean {
        reset();
        var store = syncStore();
        launch(store, Breadcrumb.STEP_SYNC_NEXT, VERSION).syncRoutines();
        // Left before it succeeded: the next launch holds again.
        var controller = launch(SyncStageTests.relaunch(store), 0, VERSION);
        var again = QueueTests.idle(controller) && controller.errorCode() == Err.ROUTINE_SYNC_STOPPED_APP;
        var ok = WorkoutTests.check(logger, again, "held until a sync succeeds");
        controller.syncRoutines();
        var asked = QueueTests.asking(controller, Liftosaur.REQ_SYNC_NEXT, null);
        QueueTests.syncOneDay(controller);
        ok = WorkoutTests.check(logger, asked && controller.errorCode() == Err.NONE &&
            Breadcrumb.last() == null, "the manual sync runs; success clears the record") && ok;
        cleanUp();
        return ok;
    }

    (:test)
    function testUploadCrashHoldsTheQueue(logger as Test.Logger) as Boolean {
        reset();
        var store = twoJobs();
        Prefs.useTestStore({"webhookUrl" => WebhookTests.URL});
        store.saveHook(Time.now().value(), 0);
        var controller = launch(store, Breadcrumb.STEP_UPLOAD_FINISH, VERSION);
        var hook = QueueTests.asking(controller, Liftosaur.REQ_WEBHOOK, null);
        QueueTests.reply(controller, 200, null);
        var refresh = QueueTests.asking(controller, Liftosaur.REQ_SYNC_NEXT, null);
        QueueTests.syncOneDay(controller);
        var ok = WorkoutTests.check(logger, hook && refresh, "the webhook and the refresh still run");
        var shown = controller.errorCode() == Err.WORKOUT_UPLOAD_STOPPED_APP;
        ok = WorkoutTests.check(logger, QueueTests.idle(controller) && shown &&
            controller.pendingUploadCount() == 2, "nothing is uploaded; 58 on Home") && ok;
        ok = WorkoutTests.check(logger, Breadcrumb.last() != null, "a sync keeps the record") && ok;
        controller.liftosaurSync().retryNow();
        controller.syncRoutines();
        QueueTests.syncOneDay(controller);
        ok = WorkoutTests.check(logger, QueueTests.idle(controller) &&
            controller.errorCode() == Err.WORKOUT_UPLOAD_STOPPED_APP,
            "neither the retry timer nor a manual sync lifts it") && ok;
        cleanUp();
        return ok;
    }

    (:test)
    function testFinishingDoesNotUploadWhileHeld(logger as Test.Logger) as Boolean {
        reset();
        var store = RefreshTests.cachedStore();
        store.saveUpload(QueueTests.finishJob("s-one", "Push"));
        store.saveUploadQueue(["s-one"]);
        LiftosaurLogic.saveSyncTime(NOW);
        var controller = launch(store, Breadcrumb.STEP_UPLOAD_SETS, VERSION);
        var done = RecordingOffTests.start(controller) && RecordingOffTests.logFirst(controller) &&
            controller.finish("completed", NOW + 60) && RecordingOffTests.finalizeAll(controller);
        controller.resumeUploads();
        QueueTests.drive(controller);
        var ok = WorkoutTests.check(logger, done && controller.pendingUploadCount() == 2 &&
            QueueTests.idle(controller), "the new workout waits in the queue");
        var summary = controller.uploadSummary() as Dictionary;
        ok = WorkoutTests.check(logger, controller.syncActionable() &&
            Model.sameString(summary["icon"], "cross") &&
            Model.sameString(summary["text"], Err.shortMessage(Err.WORKOUT_UPLOAD_STOPPED_APP)),
            "the summary says why and offers the sync") && ok;
        controller.retryUploads();
        ok = WorkoutTests.check(logger, !QueueTests.idle(controller), "START on the summary uploads") && ok;
        cleanUp();
        return ok;
    }

    (:test)
    function testManualRetryUploadsAndClears(logger as Test.Logger) as Boolean {
        reset();
        var store = twoJobs();
        LiftosaurLogic.saveSyncTime(NOW);
        var controller = launch(store, Breadcrumb.STEP_UPLOAD_START, VERSION);
        controller.retryUploads();
        QueueTests.reply(controller, 500, null);
        var ok = WorkoutTests.check(logger, Breadcrumb.last() != null, "a failed retry keeps the record");
        controller.retryUploads();
        var asked = QueueTests.asking(controller, Liftosaur.REQ_UPLOAD_FINISH, "s-one");
        QueueTests.reply(controller, 200, null);
        ok = WorkoutTests.check(logger, asked && Breadcrumb.last() == null &&
            QueueTests.asking(controller, Liftosaur.REQ_UPLOAD_FINISH, "s-two"),
            "the retry uploads; success clears the record") && ok;
        cleanUp();
        return ok;
    }

    (:test)
    function testSkipAndClearLiftTheHold(logger as Test.Logger) as Boolean {
        var ok = true;
        for (var i = 0; i < 2; i++) {
            reset();
            var store = twoJobs();
            LiftosaurLogic.saveSyncTime(NOW);
            var controller = launch(store, Breadcrumb.STEP_UPLOAD_START, VERSION);
            var stuck = Model.sameString(controller.stuckUploadName(), "Push");
            var done = i == 0 ? controller.skipUpload() : controller.clearUploadQueue();
            ok = WorkoutTests.check(logger, stuck && done && Breadcrumb.last() == null &&
                controller.errorCode() == Err.NONE, "skip / clear " + i.toString()) && ok;
            controller.resumeUploads();
            QueueTests.drive(controller);
            var next = i == 0 ? QueueTests.asking(controller, Liftosaur.REQ_UPLOAD_FINISH, "s-two") :
                QueueTests.idle(controller);
            ok = WorkoutTests.check(logger, next, "the queue is free again " + i.toString()) && ok;
        }
        reset();
        var empty = QueueTests.queueStore([]);
        LiftosaurLogic.saveSyncTime(NOW);
        var idle = launch(empty, Breadcrumb.STEP_UPLOAD_FINISH, VERSION);
        ok = WorkoutTests.check(logger, Breadcrumb.last() == null && idle.errorCode() == Err.NONE,
            "an empty queue holds nothing") && ok;
        cleanUp();
        return ok;
    }

    (:test)
    function testMoreSeriousErrorIsKept(logger as Test.Logger) as Boolean {
        reset();
        var store = QueueTests.queueStore([]);
        store.saveUploadQueue(["gone"]);
        Breadcrumb.enter(Breadcrumb.STEP_UPLOAD_START, 0, 0);
        Breadcrumb.onLaunch(VERSION);
        var controller = QueueTests.fake(store);
        var damaged = controller.errorCode() == Err.UPLOAD_QUEUE_DAMAGED;
        controller.holdAfterCrash(Breadcrumb.HOLD_UPLOAD);
        var kept = controller.errorCode() == Err.UPLOAD_QUEUE_DAMAGED;
        controller.holdAfterCrash(Breadcrumb.HOLD_SYNC);
        var still = controller.errorCode() == Err.UPLOAD_QUEUE_DAMAGED;
        cleanUp();
        return WorkoutTests.check(logger, damaged && kept && still, "the damaged queue stays on Home");
    }

    (:test)
    function testFinalizeCrashSkipsLastWeights(logger as Test.Logger) as Boolean {
        reset();
        // No Garmin recording: the abandoned controller would leave it open for later tests.
        Prefs.useTestStore({"saveGarminActivity" => false});
        var store = RefreshTests.cachedStore();
        var controller = QueueTests.fake(store);
        var started = RecordingOffTests.start(controller) && RecordingOffTests.logFirst(controller) &&
            controller.finish("completed", NOW + 60);
        Breadcrumb.enter(Breadcrumb.STEP_FINALIZE, 0, 0);
        Breadcrumb.onLaunch(VERSION);
        var next = SyncStageTests.relaunch(store);
        var resumed = QueueTests.fake(next);
        resumed.holdAfterCrash(Breadcrumb.hold(Breadcrumb.last(), VERSION));
        var pending = resumed.retryFinalization();
        var finished = RecordingOffTests.finalizeAll(resumed);
        Prefs.useTestStore({});
        var untouched = next.writes.indexOf("last.a") < 0 &&
            next.writes.indexOf("last.b") < 0 && next.loadPair("last") == null;
        cleanUp();
        return WorkoutTests.check(logger, started && pending && finished && untouched &&
            resumed.pendingUploadCount() == 1, "finished without the last weights, upload queued");
    }

    (:test)
    function testUpdateEndsTheHold(logger as Test.Logger) as Boolean {
        reset();
        var store = syncStore();
        launch(store, Breadcrumb.STEP_SYNC_DAY, VERSION);
        var updated = launch(SyncStageTests.relaunch(store), 0, VERSION + 1);
        var resumed = !QueueTests.idle(updated) && updated.errorCode() == Err.NONE;
        cleanUp();
        return WorkoutTests.check(logger, resumed, "a new version resumes the journal");
    }
}
