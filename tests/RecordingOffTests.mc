import Toybox.Lang;
import Toybox.Test;

// "Save Garmin activity" off: nothing records, everything else works.
module RecordingOffTests {

    const NOW = 1790752141;

    function start(controller as SessionController) as Boolean {
        var id = (controller.routineDays()[0] as Dictionary)["id"] as String;
        return controller.prepareWorkoutStart(id, NOW) && controller.reserveWorkoutStart() &&
            controller.commitWorkoutStart(NOW);
    }

    function logFirst(controller as SessionController) as Boolean {
        var exercise = ((controller.session() as Dictionary)["exercises"] as Array)[0] as Dictionary;
        return controller.completeDraft(exercise["entryId"] as String, 0, NOW + 30);
    }

    function fitState(controller as SessionController) as Object? {
        return (controller.session() as Dictionary)["fitState"];
    }

    function finalizeAll(controller as SessionController) as Boolean {
        for (var i = 0; i < 10; i++) {
            if (controller.advanceFinalization()) {
                return true;
            }
        }
        return false;
    }

    (:test)
    function testOffSurvivesRestartAndCompletes(logger as Test.Logger) as Boolean {
        var store = RefreshTests.cachedStore();
        var controller = QueueTests.fake(store);
        Prefs.useTestStore({"saveGarminActivity" => false});
        var started = start(controller) && !controller.hasRecording();
        var off = Model.sameString(fitState(controller), "off");
        var logged = logFirst(controller);
        var ok = WorkoutTests.check(logger, started && off && logged, "no recording starts");
        var segment = !controller.saveRecordingSegment() && controller.ensureRecordingSegment();
        // The app restarts, and the switch is on again by then.
        Prefs.setValue("saveGarminActivity", true);
        var next = QueueTests.fake(SyncStageTests.relaunch(store));
        Prefs.useTestStore({});
        var resumed = next.ensureRecordingSegment() && !next.hasRecording() &&
            Model.sameString(fitState(next), "off");
        ok = WorkoutTests.check(logger, segment && resumed, "nor after a restart") && ok;
        var finished = next.finish("completed", NOW + 60) && Model.sameString(fitState(next), "off") &&
            finalizeAll(next);
        var clean = next.errorCode() == Err.NONE && !next.canRetryActivitySave();
        var history = next.historySessions();
        var archived = history.size() == 1 && Model.sameString((history[0] as Dictionary)["fitState"], "off");
        var queued = next.pendingUploadCount() == 1;
        return WorkoutTests.check(logger, finished && clean && archived && queued,
            "completed: history and upload, no activity problem") && ok;
    }

    (:test)
    function testOffAborted(logger as Test.Logger) as Boolean {
        var controller = QueueTests.fake(RefreshTests.cachedStore());
        Prefs.useTestStore({"saveGarminActivity" => false});
        var started = start(controller);
        var finished = controller.finish("aborted", NOW + 60) && finalizeAll(controller);
        return WorkoutTests.check(logger, started && finished && !controller.hasRecording() &&
            controller.errorCode() == Err.NONE, "cancelled without a discard step");
    }

    (:test)
    function testStartedWithRecordingKeepsIt(logger as Test.Logger) as Boolean {
        var controller = QueueTests.fake(RefreshTests.cachedStore());
        var started = start(controller);
        Prefs.setValue("saveGarminActivity", false);
        controller.settingsChanged();
        var kept = controller.hasRecording() && Model.sameString(fitState(controller), "recording") &&
            controller.ensureRecordingSegment();
        controller.finish("aborted", NOW + 60);
        var finished = finalizeAll(controller);
        return WorkoutTests.check(logger, started && kept && finished && !controller.hasRecording(),
            "switching off mid-workout changes nothing");
    }

    (:test)
    function testOffIsAValidState(logger as Test.Logger) as Boolean {
        var session = SessionLogic.copyDictionary(FuzzTests.FuzzKit.fuzzActiveSession());
        session["fitState"] = "off";
        var active = Model.validStoredSession(session, false);
        session["fitState"] = "nothing";
        return WorkoutTests.check(logger, active && !Model.validStoredSession(session, false),
            "the validator takes \"off\"");
    }
}
