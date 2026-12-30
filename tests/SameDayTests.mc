import Toybox.Lang;
import Toybox.Test;

// The check before a workout is opened in Liftosaur: the day may already be there, ticked on the
// phone while the watch logged it without a connection.
module SameDayTests {
    // QueueTests.startJob: "Test Program", week 1, day 2.
    const START = 1790752141000l;
    const END = 1790752201000l;

    function record(id as Object?, program as String, week as Number, day as Number) as Dictionary {
        return {"id" => id, "text" => "2026-09-30 09:09:01 +02:00 / program: \"" + program +
            "\" / dayName: \"DayBx\" / week: " + week.toString() + " / dayInWeek: " + day.toString() +
            " / duration: 1800s / exercises: {\n  Row / 1x8 60kg / target: 2x10 60kg\n}"};
    }

    function history(records as Array) as Dictionary {
        return {"data" => {"records" => records, "hasMore" => false}};
    }

    // The day as the phone recorded it, ten minutes before the watch's START.
    function phoneRecord() as Dictionary {
        return record(START - 600000, "Test Program", 1, 2);
    }

    function matches(one as Object?) as Boolean {
        return UploadLogic.sameDayRecorded(QueueTests.startJob("s-one"), "Test Program", {"records" => [one]});
    }

    function errorOf(store as UploadStoreTests.UploadMemoryStore, id as String) as Object? {
        return (store.loadUpload(id) as Dictionary)["lastError"];
    }

    // Preview and history reply of the next job.
    function check(controller as SessionController, reply as Dictionary?) as Void {
        QueueTests.reply(controller, 200, QueueTests.matchingReply());
        QueueTests.reply(controller, 200, reply);
    }

    // One queued job whose day the history reply just reported.
    function askedStore() as UploadStoreTests.UploadMemoryStore {
        return QueueTests.queueStore([QueueTests.startJob("s-one")]);
    }

    function asked(store as UploadStoreTests.UploadMemoryStore) as SessionController {
        var controller = QueueTests.fake(store);
        controller.retryUploads();
        check(controller, history([phoneRecord()]));
        return controller;
    }

    (:test)
    function testSameDayTimeWindow(logger as Test.Logger) as Boolean {
        var first = START - UploadLogic.SAME_DAY_BEFORE_MS;
        var inside = [first, START - 1, START + 1, END];
        var outside = [first - 1, START, END + 1, null, "x", -5];
        var ok = true;
        for (var i = 0; i < inside.size(); i++) {
            ok = WorkoutTests.check(logger, matches(record(inside[i], "Test Program", 1, 2)),
                "the same training: " + inside[i].toString()) && ok;
        }
        for (var i = 0; i < outside.size(); i++) {
            ok = WorkoutTests.check(logger, !matches(record(outside[i], "Test Program", 1, 2)),
                "not (or our own upload): " + (outside[i] == null ? "null" : outside[i].toString())) && ok;
        }
        return ok;
    }

    (:test)
    function testSameDayNeedsProgramWeekAndDay(logger as Test.Logger) as Boolean {
        var at = START - 600000;
        var others = !matches(record(at, "Other", 1, 2)) && !matches(record(at, "Test Program 2", 1, 2)) &&
            !matches(record(at, "Test Program", 11, 2)) && !matches(record(at, "Test Program", 1, 21)) &&
            !matches(record(at, "Test Program", 2, 1));
        var adhoc = !matches({"id" => at, "text" => "2026-09-30 09:09:01 +02:00 / exercises: {\n}"});
        var noted = phoneRecord();
        noted["text"] = "// felt heavy\n// week: 9\n" + (noted["text"] as String);
        var ok = WorkoutTests.check(logger, others, "another program, week or day is another training");
        ok = WorkoutTests.check(logger, adhoc, "a workout without a program never matches") && ok;
        ok = WorkoutTests.check(logger, matches(noted), "notes above the record do not hide it") && ok;
        var job = QueueTests.startJob("s-one");
        var quoted = record(at, "My \"5/3/1\" / Lü", 1, 2);
        var name = UploadLogic.sameDayRecorded(job, "My \"5/3/1\" / Lü", {"records" => [quoted]});
        var unnamed = UploadLogic.sameDayRecorded(job, null, {"records" => [quoted]});
        return WorkoutTests.check(logger, name && unnamed, "any program name; without one week and day decide") && ok;
    }

    (:test)
    function testSameDayReadsEveryRecord(logger as Test.Logger) as Boolean {
        var job = QueueTests.startJob("s-one");
        var later = record(START + 5000, "Test Program", 1, 3);
        var found = UploadLogic.sameDayRecorded(job, "Test Program", {"records" => [later, null, phoneRecord()]});
        var broken = [null, {}, {"records" => null}, {"records" => "x"}, {"records" => [1, "x", {}, {"id" => 5}]},
            {"records" => [{"id" => START - 1, "text" => 7}]}];
        var none = true;
        for (var i = 0; i < broken.size(); i++) {
            none = !UploadLogic.sameDayRecorded(job, "Test Program", broken[i] as Dictionary?) && none;
        }
        var query = UploadLogic.historyQuery(job);
        var asks = Model.sameString(query["cursor"], "1790752201001") && query["limit"] == 3;
        var ok = WorkoutTests.check(logger, found, "a later record does not hide the day");
        ok = WorkoutTests.check(logger, none, "an unreadable reply is no match") && ok;
        return WorkoutTests.check(logger, asks, "only records started before the workout ended are asked for") && ok;
    }

    (:test)
    function testNoRecordStartsTheWorkout(logger as Test.Logger) as Boolean {
        // Nothing there, our own record, an unreadable reply and final failures: as before.
        var replies = [history([]), history([record(START, "Test Program", 1, 2)]), null, null, null, null];
        var codes = [200, 200, 200, 404, -402, -400];
        var ok = true;
        for (var i = 0; i < codes.size(); i++) {
            var controller = QueueTests.fake(askedStore());
            controller.retryUploads();
            QueueTests.reply(controller, 200, QueueTests.matchingReply());
            var checked = QueueTests.asking(controller, Liftosaur.REQ_UPLOAD_HISTORY, "s-one");
            QueueTests.reply(controller, codes[i] as Number, replies[i] as Dictionary?);
            ok = WorkoutTests.check(logger, checked &&
                QueueTests.asking(controller, Liftosaur.REQ_UPLOAD_START, "s-one"),
                "checked, then started: case " + i.toString()) && ok;
        }
        return ok;
    }

    (:test)
    function testSameDayWaitsForTheUser(logger as Test.Logger) as Boolean {
        var store = QueueTests.queueStore([QueueTests.startJob("s-one"), QueueTests.finishJob("s-two", "Pull")]);
        var controller = asked(store);
        var next = QueueTests.asking(controller, Liftosaur.REQ_UPLOAD_FINISH, "s-two");
        QueueTests.reply(controller, 200, null);
        QueueTests.syncOneDay(controller);
        var job = store.loadUpload("s-one") as Dictionary;
        var kept = controller.pendingUploadCount() == 1 && Model.sameString(job["state"], Liftosaur.STATE_START) &&
            Model.sameString(job["lastError"], Liftosaur.ERR_SAME_DAY);
        var shown = QueueTests.idle(controller) && controller.errorCode() == Err.WORKOUT_UPLOAD_SAME_DAY &&
            Model.sameString(controller.sameDayUpload(), "s-one");
        var relaunched = QueueTests.fake(store);
        var restored = relaunched.errorCode() == Err.WORKOUT_UPLOAD_SAME_DAY &&
            Model.sameString(relaunched.stuckUploadName(), "DayBx");
        var text = LiftosaurLogic.withoutMenuHint(Err.shortMessage(Err.WORKOUT_UPLOAD_SAME_DAY) as String);
        var ok = WorkoutTests.check(logger, kept, "the job stays queued and is not started");
        ok = WorkoutTests.check(logger, next && shown, "the next job uploads, then Home shows the question") && ok;
        ok = WorkoutTests.check(logger, restored, "the next launch shows it again") && ok;
        return WorkoutTests.check(logger, Model.sameString(text, "Already in Liftosaur") &&
            Err.message(Err.WORKOUT_UPLOAD_SAME_DAY) != null, "both texts exist") && ok;
    }

    // Each queued job is compared with its own time, so none hides behind a later one.
    (:test)
    function testTwoSameDaysAreAskedOneByOne(logger as Test.Logger) as Boolean {
        var store = QueueTests.queueStore([QueueTests.startJob("s-one"), QueueTests.startJob("s-two")]);
        var controller = asked(store);
        var second = QueueTests.asking(controller, Liftosaur.REQ_UPLOAD_PREVIEW, "s-two");
        check(controller, history([phoneRecord()]));
        var both = Model.sameString(errorOf(store, "s-one"), Liftosaur.ERR_SAME_DAY) &&
            Model.sameString(errorOf(store, "s-two"), Liftosaur.ERR_SAME_DAY);
        var skipped = controller.answerSameDay("s-one", false);
        return WorkoutTests.check(logger, second && both && skipped &&
            Model.sameString(controller.sameDayUpload(), "s-two"), "the second question follows the first answer");
    }

    (:test)
    function testSameDaySkip(logger as Test.Logger) as Boolean {
        var store = askedStore();
        var controller = asked(store);
        var skipped = controller.answerSameDay("s-one", false);
        var gone = controller.pendingUploadCount() == 0 && controller.errorCode() == Err.NONE &&
            controller.sameDayUpload() == null &&
            Model.sameString(controller.uploadStatuses()["s-one"], Liftosaur.STATUS_SKIPPED);
        QueueTests.drive(controller);
        var ok = WorkoutTests.check(logger, skipped && gone, "skip retires the upload");
        ok = WorkoutTests.check(logger, QueueTests.idle(controller), "and sends nothing") && ok;
        return WorkoutTests.check(logger, !controller.answerSameDay("s-one", true),
            "a second answer changes nothing") && ok;
    }

    (:test)
    function testSameDayAddAgain(logger as Test.Logger) as Boolean {
        var store = askedStore();
        var controller = asked(store);
        var added = controller.answerSameDay("s-one", true);
        var clean = controller.errorCode() == Err.NONE && errorOf(store, "s-one") == null;
        QueueTests.drive(controller);
        QueueTests.reply(controller, 200, QueueTests.matchingReply());
        var started = QueueTests.asking(controller, Liftosaur.REQ_UPLOAD_START, "s-one");
        // A lost start reply: the answer is stored, so the retry does not ask again.
        QueueTests.reply(controller, -300, null);
        var later = QueueTests.fake(store);
        later.retryUploads();
        QueueTests.reply(later, 200, QueueTests.matchingReply());
        var again = QueueTests.asking(later, Liftosaur.REQ_UPLOAD_START, "s-one");
        QueueTests.reply(later, 200, QueueTests.matchingReply());
        QueueTests.reply(later, 200, null);
        QueueTests.reply(later, 200, null);
        var ok = WorkoutTests.check(logger, added && clean && started, "add again starts it without another check");
        return WorkoutTests.check(logger, again && later.pendingUploadCount() == 0,
            "also after a retry in the next launch, until it is uploaded") && ok;
    }

    // Retryable failures of the check wait like those of the preview and start nothing.
    (:test)
    function testHistoryFailureIsRetried(logger as Test.Logger) as Boolean {
        var codes = [503, 429, -300, -104];
        var ok = true;
        for (var i = 0; i < codes.size(); i++) {
            var store = askedStore();
            var controller = QueueTests.fake(store);
            var sync = controller.liftosaurSync();
            controller.retryUploads();
            QueueTests.reply(controller, 200, QueueTests.matchingReply());
            if (codes[i] == -300) {
                sync.requestTimedOut();
            } else {
                QueueTests.reply(controller, codes[i] as Number, null);
            }
            var waits = QueueTests.idle(controller) && sync.retryWaiting() &&
                controller.errorCode() == LiftosaurLogic.transportError(codes[i] as Number) &&
                controller.pendingUploadCount() == 1 && controller.sameDayUpload() == null;
            sync.retryNow();
            var preview = QueueTests.asking(controller, Liftosaur.REQ_UPLOAD_PREVIEW, "s-one");
            check(controller, history([]));
            var started = QueueTests.asking(controller, Liftosaur.REQ_UPLOAD_START, "s-one");
            ok = WorkoutTests.check(logger, waits && preview && started,
                "retried from the preview: " + codes[i].toString()) && ok;
        }
        return ok;
    }

    // The record was deleted in Liftosaur meanwhile: the next try uploads without a question.
    (:test)
    function testSameDayIsCheckedAgain(logger as Test.Logger) as Boolean {
        var store = askedStore();
        var controller = asked(store);
        controller.retryUploads();
        check(controller, history([]));
        QueueTests.reply(controller, 200, QueueTests.matchingReply());
        var job = store.loadUpload("s-one") as Dictionary;
        return WorkoutTests.check(logger, Model.sameString(job["state"], Liftosaur.STATE_SETS) &&
            job["lastError"] == null, "the question is gone and the sets go out");
    }

    (:test)
    function testAnswerNeedsAnIdleQueue(logger as Test.Logger) as Boolean {
        var store = askedStore();
        var controller = asked(store);
        controller.retryUploads();
        var busy = !controller.answerSameDay("s-one", true) && !controller.answerSameDay("s-one", false);
        var unknown = !controller.answerSameDay("s-nine", false);
        return WorkoutTests.check(logger, busy && unknown && controller.pendingUploadCount() == 1 &&
            Model.sameString(errorOf(store, "s-one"), Liftosaur.ERR_SAME_DAY),
            "no answer while a request is out, none for another job");
    }
}
