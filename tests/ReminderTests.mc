import Toybox.Lang;
import Toybox.Test;

// The reminder for an upload that is still waiting when the app closes.
module ReminderTests {

    const NOW = 1790752141;

    function decide(until as Object?, phone as Boolean, quiet as Boolean, busy as Boolean) as Number {
        return Reminder.decide(until, NOW, phone, quiet, busy);
    }

    function jobStore(job as Dictionary) as UploadStoreTests.UploadMemoryStore {
        return QueueTests.queueStore([job]);
    }

    function failedJob(id as String, error as String) as Dictionary {
        var job = QueueTests.finishJob(id, "Push");
        job["lastError"] = error;
        return job;
    }

    function waiting(store as UploadStoreTests.UploadMemoryStore) as Boolean {
        return QueueTests.fake(store).uploadWaiting();
    }

    (:test)
    function testDecisionAsksOrWaits(logger as Test.Logger) as Boolean {
        var ask = decide(NOW + 60, true, false, false);
        var noPhone = decide(NOW + 60, false, false, false);
        var quiet = decide(NOW + 60, true, true, false);
        var busy = decide(NOW + 60, true, false, true);
        var ok = WorkoutTests.check(logger, ask == Reminder.ASK, "phone connected and nothing in the way: ask");
        return WorkoutTests.check(logger, noPhone == Reminder.LATER && quiet == Reminder.LATER &&
            busy == Reminder.LATER, "no phone, do not disturb or an activity: later") && ok;
    }

    (:test)
    function testDecisionWindow(logger as Test.Logger) as Boolean {
        var last = decide(NOW + 1, true, false, false);
        var over = decide(NOW, true, false, false);
        var past = decide(NOW - 1, false, false, false);
        var full = decide(NOW + Reminder.WINDOW_SEC, true, false, false);
        var tooFar = decide(NOW + Reminder.WINDOW_SEC + 1, true, false, false);
        var ok = WorkoutTests.check(logger, last == Reminder.ASK && full == Reminder.ASK, "inside the window");
        return WorkoutTests.check(logger, over == Reminder.STOP && past == Reminder.STOP &&
            tooFar == Reminder.STOP, "expired, or further away than a window: stop") && ok;
    }

    (:test)
    function testDecisionDamagedKey(logger as Test.Logger) as Boolean {
        var bad = [null, "1790752141", 1790752200.0, 1790752200l, true, [], {}, -5];
        var ok = true;
        for (var i = 0; i < bad.size(); i++) {
            ok = WorkoutTests.check(logger, decide(bad[i], true, false, false) == Reminder.STOP,
                "stop for value " + i.toString()) && ok;
        }
        return ok;
    }

    (:test)
    function testWaitingForAPendingJob(logger as Test.Logger) as Boolean {
        var finish = waiting(jobStore(QueueTests.finishJob("s-one", "Push")));
        var start = waiting(jobStore(QueueTests.startJob("s-one")));
        var sets = waiting(jobStore(QueueTests.setsJob("s-one")));
        return WorkoutTests.check(logger, finish && start && sets, "a queued job in any state waits");
    }

    (:test)
    function testNothingWaiting(logger as Test.Logger) as Boolean {
        var empty = waiting(QueueTests.queueStore([]));
        var noKey = jobStore(QueueTests.finishJob("s-one", "Push"));
        noKey.deleteApiKey();
        var keyless = waiting(noKey);
        var blockedJob = QueueTests.finishJob("s-one", "Push");
        blockedJob["state"] = Liftosaur.STATE_BLOCKED;
        var blocked = waiting(jobStore(blockedJob));
        var ok = WorkoutTests.check(logger, !empty && !keyless, "empty queue or no key");
        ok = WorkoutTests.check(logger, !blocked, "a blocked job") && ok;
        var errors = ["program_changed", "program_error", "invalid_input", "http-400", "http-401",
            "http-403", "http--402", "http--403", "http-", "http-x"];
        for (var i = 0; i < errors.size(); i++) {
            ok = WorkoutTests.check(logger, !waiting(jobStore(failedJob("s-one", errors[i] as String))),
                "a job stuck with " + errors[i]) && ok;
        }
        return ok;
    }

    (:test)
    function testTransientFailureStillWaits(logger as Test.Logger) as Boolean {
        var errors = ["http--104", "http--300", "http--2", "http-503", "http-429", "http-408"];
        var ok = true;
        for (var i = 0; i < errors.size(); i++) {
            ok = WorkoutTests.check(logger, waiting(jobStore(failedJob("s-one", errors[i] as String))),
                "still waiting after " + errors[i]) && ok;
        }
        return ok;
    }

    // What uploadFailed leaves in the job: a retry is still to come, whatever the server called it.
    (:test)
    function testFailedRequestsFromTheServer(logger as Test.Logger) as Boolean {
        var server = jobStore(QueueTests.finishJob("s-one", "Push"));
        var controller = QueueTests.fake(server);
        controller.retryUploads();
        QueueTests.reply(controller, 503, {"error" => {"code" => "unavailable", "message" => "x"}});
        var afterServer = controller.uploadWaiting();
        var link = jobStore(QueueTests.finishJob("s-one", "Push"));
        controller = QueueTests.fake(link);
        controller.retryUploads();
        QueueTests.reply(controller, -104, null);
        var afterLink = controller.uploadWaiting();
        var refused = jobStore(QueueTests.finishJob("s-one", "Push"));
        controller = QueueTests.fake(refused);
        controller.retryUploads();
        QueueTests.reply(controller, 400, QueueTests.invalid());
        var afterRefusal = controller.uploadWaiting();
        var ok = WorkoutTests.check(logger, afterServer, "a 503 with an error code still waits");
        ok = WorkoutTests.check(logger, afterLink, "a lost phone link still waits") && ok;
        return WorkoutTests.check(logger, !afterRefusal, "a refused request does not") && ok;
    }

    (:test)
    function testStuckJobBeforeAGoodOne(logger as Test.Logger) as Boolean {
        var store = QueueTests.queueStore([failedJob("s-one", "program_changed"),
            QueueTests.finishJob("s-two", "Pull")]);
        return WorkoutTests.check(logger, waiting(store), "the second job still waits");
    }

    (:test)
    function testHeldAfterACrashDoesNotWait(logger as Test.Logger) as Boolean {
        var controller = QueueTests.fake(jobStore(QueueTests.finishJob("s-one", "Push")));
        controller.holdAfterCrash(Breadcrumb.HOLD_UPLOAD);
        var held = controller.uploadWaiting();
        controller.retryUploads();
        var lifted = controller.uploadWaiting();
        return WorkoutTests.check(logger, !held && lifted, "not while the queue is held");
    }

    (:test)
    function testActiveWorkoutDoesNotWait(logger as Test.Logger) as Boolean {
        var store = RefreshTests.cachedStore();
        var job = QueueTests.finishJob("s-one", "Push");
        store.saveUpload(job);
        store.saveUploadQueue(["s-one"]);
        var controller = QueueTests.fake(store);
        var before = controller.uploadWaiting();
        var prepared = controller.prepareWorkoutStart(controller.routineIds()[0] as String, NOW);
        var starting = controller.uploadWaiting();
        while (controller.continueWorkoutStart()) {
        }
        var started = controller.reserveWorkoutStart() && controller.commitWorkoutStart(NOW);
        store.reads = [];
        var active = controller.uploadWaiting();
        var untouched = store.reads.size() == 0;
        controller.finish("completed", NOW + 60);
        var saving = controller.uploadWaiting();
        var ok = WorkoutTests.check(logger, before && prepared && started, "set up");
        ok = WorkoutTests.check(logger, !starting && !active && !saving, "not during start, workout or saving") && ok;
        return WorkoutTests.check(logger, untouched, "no storage read during a workout") && ok;
    }
}
