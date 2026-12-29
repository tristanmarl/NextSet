import Toybox.Lang;
import Toybox.System;
import Toybox.Test;

// No request hangs forever: a timeout frees it and its late reply changes nothing.
module RequestTimeoutTests {

    (:test)
    function testSyncDayTimeout(logger as Test.Logger) as Boolean {
        var store = SyncStageTests.stageStore(SyncStageTests.stageJournalFor("1cc9198d"));
        store.saveApiKey("lftsk_test_fake_0000");
        var controller = QueueTests.fake(store);
        var sync = controller.liftosaurSync();
        controller.retryUploads();
        var asked = QueueTests.asking(controller, Liftosaur.REQ_SYNC_DAY, null);
        var old = sync.requestNumber();
        sync.requestTimedOut();
        var freed = QueueTests.idle(controller) && controller.errorCode() == Err.NO_RESPONSE_WILL_RETRY;
        var retried = sync.retryAttempts() == 1;
        sync.onApiReply(200, Issue2Tests.issue2Day1(), old);
        var ignored = sync.pendingSteps() == 0 && controller.errorCode() == Err.NO_RESPONSE_WILL_RETRY;
        controller.retryUploads();
        var again = QueueTests.asking(controller, Liftosaur.REQ_SYNC_DAY, null) && sync.requestNumber() > old;
        sync.onApiReply(200, Issue2Tests.issue2Day1(), old);
        var stillOpen = QueueTests.asking(controller, Liftosaur.REQ_SYNC_DAY, null) && sync.pendingSteps() == 0;
        var ok = WorkoutTests.check(logger, asked && freed && retried, "a sync timeout is a retryable failure");
        ok = WorkoutTests.check(logger, ignored && stillOpen, "a late reply changes nothing") && ok;
        return WorkoutTests.check(logger, again, "the next request starts") && ok;
    }

    // cancelAllRequests() calls the pending callback with -1003 while the request is being closed
    // (the fake transport does the same): that reply must do nothing.
    (:test)
    function testCancelReplyDuringCloseDoesNothing(logger as Test.Logger) as Boolean {
        var store = SyncStageTests.stageStore(SyncStageTests.stageJournalFor("1cc9198d"));
        store.saveApiKey("lftsk_test_fake_0000");
        var controller = QueueTests.fake(store);
        var sync = controller.liftosaurSync();
        controller.retryUploads();
        controller.setErrorCode(Err.NONE);
        var asked = QueueTests.asking(controller, Liftosaur.REQ_SYNC_DAY, null);
        sync.pauseForWorkout();
        var journal = store.loadRoutineSync() as Dictionary;
        var untouched = controller.errorCode() == Err.NONE && sync.retryAttempts() == 0 &&
            journal["index"] == 0 && sync.pendingSteps() == 0;
        return WorkoutTests.check(logger, asked && untouched && QueueTests.idle(controller),
            "the cancel reply is ignored");
    }

    // One timer serves the deadline, the async step and the retry.
    (:test)
    function testOneTimerRunsWhatIsDue(logger as Test.Logger) as Boolean {
        var none = LiftosaurLogic.nextDelayMs([null, null], 1000) == null;
        var nearest = LiftosaurLogic.nextDelayMs([5000, null, 1400], 1000) == 400;
        var overdue = LiftosaurLogic.nextDelayMs([900], 1000) == 50;
        var wrapped = LiftosaurLogic.nextDelayMs([-2147483548], 2147483547) == 201 &&
            !LiftosaurLogic.isDue(-2147483548, 2147483547) && LiftosaurLogic.isDue(2147483547, -2147483548);
        var ok = WorkoutTests.check(logger, none && nearest && overdue && wrapped, "nearest due time");
        var store = QueueTests.queueStore([QueueTests.finishJob("s-one", "Push")]);
        var controller = QueueTests.fake(store);
        var sync = controller.liftosaurSync();
        controller.retryUploads();
        var sent = System.getTimer();
        sync.runDue(sent + LiftosaurLogic.REQUEST_TIMEOUT_MS - 5000);
        var waiting = !QueueTests.idle(controller);
        // The first retry waits as long as the deadline: in the same millisecond it would be due too.
        while (System.getTimer() == sent) {
        }
        sync.runDue(sent + LiftosaurLogic.REQUEST_TIMEOUT_MS);
        var timedOut = QueueTests.idle(controller) && sync.retryWaiting();
        sync.runDue(System.getTimer() + 120000);
        var retried = QueueTests.asking(controller, Liftosaur.REQ_UPLOAD_FINISH, "s-one") && !sync.retryWaiting();
        ok = WorkoutTests.check(logger, waiting && timedOut, "the deadline fires when due") && ok;
        ok = WorkoutTests.check(logger, retried, "then the retry") && ok;
        QueueTests.reply(controller, 503, null);
        var pending = sync.retryWaiting();
        sync.pauseForWorkout();
        return WorkoutTests.check(logger, pending && !sync.retryWaiting(), "no retry waits in a workout") && ok;
    }

    (:test)
    function testUploadTimeout(logger as Test.Logger) as Boolean {
        var store = QueueTests.queueStore([QueueTests.finishJob("s-one", "Push")]);
        var controller = QueueTests.fake(store);
        var sync = controller.liftosaurSync();
        controller.retryUploads();
        var old = sync.requestNumber();
        sync.requestTimedOut();
        var job = store.loadUpload("s-one") as Dictionary;
        var failed = controller.errorCode() == Err.NO_RESPONSE_WILL_RETRY &&
            Model.sameString(job["lastError"], "http--300") && sync.retryAttempts() == 1;
        sync.onApiReply(200, null, old);
        var kept = controller.pendingUploadCount() == 1;
        controller.retryUploads();
        QueueTests.reply(controller, 200, null);
        var done = controller.pendingUploadCount() == 0;
        var ok = WorkoutTests.check(logger, failed, "an upload timeout keeps the job and retries");
        return WorkoutTests.check(logger, kept && done, "the late reply is dropped; the retry uploads") && ok;
    }

    (:test)
    function testKeyTestTimeout(logger as Test.Logger) as Boolean {
        var store = QueueTests.queueStore([]);
        var controller = QueueTests.fake(store);
        var sync = controller.liftosaurSync();
        var started = controller.testKey() == null;
        var busy = controller.testKey() != null;
        var old = sync.requestNumber();
        sync.requestTimedOut();
        var freed = QueueTests.idle(controller) && sync.retryAttempts() == 0;
        sync.onApiReply(401, null, old);
        var quiet = controller.errorCode() == Err.NONE;
        var next = controller.testKey() == null && sync.requestNumber() > old;
        var ok = WorkoutTests.check(logger, started && busy && freed, "Test key times out and frees the request");
        return WorkoutTests.check(logger, quiet && next, "late reply ignored; next request starts") && ok;
    }
}
