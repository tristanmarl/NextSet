import Toybox.Lang;
import Toybox.Test;

// Reads that do not validate a whole record, and what START and uploads do in steps.
module LightReadTests {

    function envelope(rev as Number, payload as Object?) as Dictionary {
        return {"v" => 1, "rev" => rev, "payload" => payload};
    }

    (:test)
    function testLoadPairValidatesTheNewerOnly(logger as Test.Logger) as Boolean {
        var store = new UploadStoreTests.UploadMemoryStore();
        var good = UploadStoreTests.uploadStoreTestJob("s-one");
        var values = store.values();
        values["upload.s-one.a"] = envelope(1, {"junk" => 1});
        values["upload.s-one.b"] = envelope(2, good);
        var newest = store.loadPair("upload.s-one");
        var clean = !store.hasCorruptRecord() && !store.recoveredEarlierGeneration();
        var ok = WorkoutTests.check(logger, newest != null && clean, "an older damaged one is not looked at");
        values["upload.s-one.a"] = envelope(3, good);
        values["upload.s-one.b"] = envelope(4, {"junk" => 1});
        store.forgetRevisions("upload.s-one");
        var fallback = store.loadPair("upload.s-one");
        ok = WorkoutTests.check(logger, fallback != null && Model.sameString(fallback["sessionId"], "s-one") &&
            store.recoveredEarlierGeneration(), "a damaged newer one falls back to the older") && ok;
        values["upload.s-one.a"] = envelope(5, {"junk" => 1});
        store.forgetRevisions("upload.s-one");
        var none = store.loadPair("upload.s-one");
        return WorkoutTests.check(logger, none == null && store.hasCorruptRecord(), "both damaged") && ok;
    }

    (:test)
    function testPeeks(logger as Test.Logger) as Boolean {
        var store = new UploadStoreTests.UploadMemoryStore();
        var routine = WorkoutTests.workoutFixtureRoutine(1) as Dictionary;
        var id = routine["id"] as String;
        var values = store.values();
        var missing = store.peekRoutine(id) == null && !store.hasCorruptRecord() &&
            !store.hasUnsupportedRecord() && store.peekUpload("s-one") == null;
        var ok = WorkoutTests.check(logger, missing, "nothing stored");
        values["routine." + id + ".a"] = envelope(1, routine);
        values["upload.s-one.a"] = envelope(1, UploadStoreTests.uploadStoreTestJob("s-one"));
        var day = store.peekRoutine(id) as Dictionary;
        var job = store.peekUpload("s-one") as Dictionary;
        ok = WorkoutTests.check(logger, day["exercises"] == (routine["entries"] as Array).size() &&
            day["empty"] == false && Model.sameString(day["name"], routine["name"]), "the routine head") && ok;
        ok = WorkoutTests.check(logger, Model.sameString(job["state"], "start") &&
            Model.sameString(job["name"], "Fake Day") && job["lastError"] == null, "the job state") && ok;
        values["routine." + id + ".b"] = envelope(2, {"id" => id});
        values["upload.s-one.b"] = "junk";
        var older = store.peekRoutine(id) != null && store.hasCorruptRecord() &&
            store.peekUpload("s-one") != null && store.hasCorruptRecord();
        ok = WorkoutTests.check(logger, older, "a damaged newer one is flagged, the older one shown") && ok;
        values["routine." + id + ".b"] = {"v" => 2, "rev" => 3, "payload" => routine};
        var future = store.peekRoutine(id) != null && store.hasUnsupportedRecord();
        ok = WorkoutTests.check(logger, future, "a newer version is flagged") && ok;
        values["routine." + id + ".a"] = "junk";
        values["upload.s-one.a"] = envelope(1, {"sessionId" => "other"});
        return WorkoutTests.check(logger, store.peekRoutine(id) == null &&
            store.peekUpload("s-one") == null && store.hasCorruptRecord(), "nothing usable") && ok;
    }

    (:test)
    function testDayListLeavesOutADamagedRoutine(logger as Test.Logger) as Boolean {
        var store = new UploadStoreTests.UploadMemoryStore();
        HomeDaysTests.pivot(new SessionController(store), store, 2, ["A", "B"], 1);
        var damaged = Catalog.routineId(2, 1);
        store.values()["routine." + damaged + ".a"] = "junk";
        store.forgetRevisions("routine." + damaged);
        var controller = new SessionController(store);
        var days = controller.routineDays();
        var one = days.size() == 1 && Model.sameString((days[0] as Dictionary)["name"], "B") &&
            controller.errorCode() == Err.SAVED_SETTINGS_ARE_DAMAGED;
        var ok = WorkoutTests.check(logger, one, "the other day stays");
        return WorkoutTests.check(logger, !controller.prepareWorkoutStart(damaged, 1790752141) &&
            controller.errorCode() == Err.ROUTINE_NOT_FOUND, "it cannot be started") && ok;
    }

    function startStore() as UploadStoreTests.UploadMemoryStore {
        var store = new UploadStoreTests.UploadMemoryStore();
        SyncTests.syncSeedStore(store, HomeDaysTests.routine(1, 1, "A"));
        return store;
    }

    (:test)
    function testStartFailuresInTheSecondStep(logger as Test.Logger) as Boolean {
        var id = HomeDaysTests.routine(1, 1, "A")["id"] as String;
        var store = startStore();
        var controller = QueueTests.fake(store);
        var unprepared = !controller.reserveWorkoutStart() &&
            controller.errorCode() == Err.WORKOUT_COULD_NOT_BE_CREATED;
        var ok = WorkoutTests.check(logger, unprepared, "reserve without prepare");
        var prepared = controller.prepareWorkoutStart(id, 1790752141);
        var twice = !controller.prepareWorkoutStart(id, 1790752141) &&
            controller.errorCode() == Err.WORKOUT_IS_ALREADY_STARTING;
        store.failNextWrite("config.b");
        var failed = !controller.reserveWorkoutStart() &&
            controller.errorCode() == Err.COULD_NOT_RESERVE_WORKOUT_ID;
        ok = WorkoutTests.check(logger, prepared && twice && failed, "the sequence number is not saved") && ok;
        var again = controller.prepareWorkoutStart(id, 1790752141) && controller.reserveWorkoutStart() &&
            controller.commitWorkoutStart(1790752141);
        return WorkoutTests.check(logger, again && controller.hasActiveSession(), "START works again") && ok;
    }

    function startWorkout(controller as SessionController, id as String) as Boolean {
        if (!controller.prepareWorkoutStart(id, 1790752141)) {
            return false;
        }
        while (controller.continueWorkoutStart()) {
        }
        return controller.reserveWorkoutStart() && controller.commitWorkoutStart(1790752141);
    }

    // The cache is rebuilt from the history, one record per callback, in START and finalization.
    (:test)
    function testLostLastWeightsCache(logger as Test.Logger) as Boolean {
        var id = HomeDaysTests.routine(1, 1, "A")["id"] as String;
        var store = startStore();
        var controller = QueueTests.fake(store);
        var started = startWorkout(controller, id);
        var entry = (controller.session()["exercises"] as Array)[0] as Dictionary;
        var logged = controller.completeDraft(entry["entryId"] as String, 0, 1790752200);
        var finished = controller.finish("completed", 1790752300) && controller.retryFinalization();
        for (var i = 0; i < 20 && controller.hasPendingFinalization(); i++) {
            controller.advanceFinalization();
        }
        var ok = WorkoutTests.check(logger, started && logged && finished &&
            !controller.hasPendingFinalization(), "a finished workout");
        store.deletePair("last");
        var steps = 0;
        var prepared = controller.prepareWorkoutStart(id, 1790753000);
        while (controller.continueWorkoutStart()) {
            steps++;
        }
        var again = controller.reserveWorkoutStart() && controller.commitWorkoutStart(1790753000);
        var next = (controller.session()["exercises"] as Array)[0] as Dictionary;
        return WorkoutTests.check(logger, prepared && steps > 1 && again && next["last"] != null,
            "rebuilt over " + steps.toString() + " callbacks") && ok;
    }

    // A preview reply waits for the timer step; starting a workout does not drop it.
    (:test)
    function testUploadReplyIsMappedInTheNextStep(logger as Test.Logger) as Boolean {
        var store = QueueTests.queueStore([QueueTests.startJob("s-one")]);
        var controller = QueueTests.fake(store);
        controller.retryUploads();
        var sync = controller.liftosaurSync();
        sync.onApiReply(200, QueueTests.matchingReply(), sync.requestNumber());
        var waiting = sync.pendingSteps() == 1 && sync.requestPurpose() == null;
        var busy = !controller.clearUploadQueue();
        controller.retryUploads();
        var still = sync.requestPurpose() == null;
        sync.pauseForWorkout();
        var kept = sync.pendingSteps() == 1;
        sync.continueAsyncWork();
        var checks = QueueTests.asking(controller, Liftosaur.REQ_UPLOAD_HISTORY, "s-one");
        QueueTests.reply(controller, 200, SameDayTests.history([]));
        var job = UploadMaps.withStartedWorkout(QueueTests.startJob("s-two"), QueueTests.matchingReply());
        var valid = WorkoutTests.check(logger, Model.validUpload(job), "a mapped job is a valid job");
        return valid && WorkoutTests.check(logger, waiting && busy && still && kept && checks &&
            QueueTests.asking(controller, Liftosaur.REQ_UPLOAD_START, "s-one"),
            "mapped by the step, then the history and the start request");
    }
}
