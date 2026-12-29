import Toybox.Communications;
import Toybox.Lang;
import Toybox.Test;
import Toybox.Time;

// The sync webhook: the address rules and the one call after the uploads.
module WebhookTests {

    const URL = "https://example.invalid/hook?t=fake&limit=4";

    (:test)
    function testUrlRules(logger as Test.Logger) as Boolean {
        var good = WebhookLogic.validUrl(URL) && WebhookLogic.validUrl("https://a") &&
            WebhookLogic.validUrl("https://[::1]:8443/x") &&
            WebhookLogic.validUrl("https://" + WorkoutTests.fixtureRepeat("a", 504));
        var scheme = !WebhookLogic.validUrl("http://example.invalid") && !WebhookLogic.validUrl("example.invalid") &&
            !WebhookLogic.validUrl("https:/example.invalid");
        var chars = !WebhookLogic.validUrl("https://exa mple.invalid") &&
            !WebhookLogic.validUrl("https://example.invalid/a b") &&
            !WebhookLogic.validUrl("https://exämple.invalid") && !WebhookLogic.validUrl("https://a/\n");
        var sizes = !WebhookLogic.validUrl("") && !WebhookLogic.validUrl(null) &&
            !WebhookLogic.validUrl("https://" + WorkoutTests.fixtureRepeat("a", 505));
        var noHost = !WebhookLogic.validUrl("https://") && !WebhookLogic.validUrl("https:///path") &&
            !WebhookLogic.validUrl("https://?q=1") && !WebhookLogic.validUrl("https://user@") &&
            !WebhookLogic.validUrl("https://:443") && !WebhookLogic.validUrl("https://[]");
        return WorkoutTests.check(logger, good && scheme && chars && sizes && noHost, "address rules");
    }

    (:test)
    function testHostOnly(logger as Test.Logger) as Boolean {
        var plain = Model.sameString(WebhookLogic.host(URL), "example.invalid");
        var full = Model.sameString(WebhookLogic.host("https://user:pw@example.invalid:8443/p?k=1#f"),
            "example.invalid");
        var query = Model.sameString(WebhookLogic.host("https://example.invalid?k=a@b"), "example.invalid");
        var v6 = Model.sameString(WebhookLogic.host("https://[::1]:8443/x"), "[::1]");
        return WorkoutTests.check(logger, plain && full && query && v6, "host without the rest");
    }

    (:test)
    function testHeadersAndOutcomes(logger as Test.Logger) as Boolean {
        var headers = WebhookLogic.headers();
        var one = headers.size() == 1 &&
            headers["Content-Type"] == Communications.REQUEST_CONTENT_TYPE_JSON;
        var done = [200, 202, 204, 299, -400, -1002, -402, -403];
        var retry = [408, 429, 500, 503, -104, -300, -2, -1003];
        var final = [301, 401, 403, 404, 412, 422, -200, -1001];
        var ok = one;
        for (var i = 0; i < done.size(); i++) {
            ok = ok && WebhookLogic.outcome(done[i] as Number) == WebhookLogic.DONE;
        }
        for (var i = 0; i < retry.size(); i++) {
            ok = ok && WebhookLogic.outcome(retry[i] as Number) == WebhookLogic.RETRY;
        }
        for (var i = 0; i < final.size(); i++) {
            ok = ok && WebhookLogic.outcome(final[i] as Number) == WebhookLogic.FINAL;
        }
        var texts = Model.sameString(WebhookLogic.testText(202), "Webhook OK") &&
            Model.sameString(WebhookLogic.testText(412), "Webhook failed · HTTP 412") &&
            Model.sameString(WebhookLogic.testText(-300), "No response · CIQ -300") &&
            Model.sameString(WebhookLogic.testText(-104), "Phone not connected");
        return WorkoutTests.check(logger, ok && texts, "one header, outcomes and texts");
    }

    // Queued finish jobs, the address set (or not) and Save Garmin activity as given.
    function hookStore(jobs as Array, url as String, record as Boolean) as UploadStoreTests.UploadMemoryStore {
        LiftosaurLogic.saveHookProblem(null);
        LiftosaurLogic.saveSyncTime(null);
        var store = QueueTests.queueStore(jobs);
        Prefs.useTestStore({"webhookUrl" => url, "saveGarminActivity" => record});
        return store;
    }

    function two() as Array {
        return [QueueTests.finishJob("s-one", "Push"), QueueTests.finishJob("s-two", "Pull")];
    }

    function one() as Array {
        return [QueueTests.finishJob("s-one", "Push")];
    }

    // Uploads the one job; the webhook request is then open.
    function uploaded(store as UploadStoreTests.UploadMemoryStore) as SessionController {
        var controller = QueueTests.fake(store);
        controller.retryUploads();
        QueueTests.reply(controller, 200, null);
        return controller;
    }

    function calling(controller as SessionController) as Boolean {
        return QueueTests.asking(controller, Liftosaur.REQ_WEBHOOK, null);
    }

    (:test)
    function testNoUrlNoRequestNoWrite(logger as Test.Logger) as Boolean {
        var ok = true;
        var urls = ["", "http://example.invalid/hook"];
        for (var i = 0; i < urls.size(); i++) {
            var store = hookStore(one(), urls[i] as String, true);
            var controller = uploaded(store);
            var next = QueueTests.asking(controller, Liftosaur.REQ_SYNC_NEXT, null);
            var clean = store.writes.indexOf("hook.due") < 0 &&
                controller.liftosaurSync().fakeRequest() == null;
            ok = WorkoutTests.check(logger, next && clean, "no valid address: nothing") && ok;
        }
        return ok;
    }

    (:test)
    function testOneCallAfterAllUploadsBeforeRefresh(logger as Test.Logger) as Boolean {
        var store = hookStore(two(), URL, true);
        var controller = uploaded(store);
        var second = QueueTests.asking(controller, Liftosaur.REQ_UPLOAD_FINISH, "s-two");
        QueueTests.reply(controller, 200, null);
        var call = calling(controller) && store.loadRoutineSync() == null;
        var request = controller.liftosaurSync().fakeRequest() as Dictionary;
        var sent = Model.sameString(request["url"], URL) && (request["body"] as Dictionary).size() == 0;
        var headers = request["headers"] as Dictionary;
        var bare = headers.size() == 1 && headers.hasKey("Content-Type") && headers["Authorization"] == null;
        var silent = controller.activityLabel() == null &&
            request["responseType"] == Communications.HTTP_RESPONSE_CONTENT_TYPE_TEXT_PLAIN;
        var ok = WorkoutTests.check(logger, second && call && sent && bare && silent,
            "one call, body {}, one header, before the refresh");
        QueueTests.reply(controller, 202, null);
        var refresh = QueueTests.asking(controller, Liftosaur.REQ_SYNC_NEXT, null);
        QueueTests.syncOneDay(controller);
        var done = store.loadHook() == null && QueueTests.idle(controller);
        return WorkoutTests.check(logger, refresh && done, "cleared, then the refresh; no second call") && ok;
    }

    (:test)
    function testFinalFailureClearsAndShows(logger as Test.Logger) as Boolean {
        var ok = true;
        var records = [false, true];
        for (var i = 0; i < records.size(); i++) {
            var record = records[i] as Boolean;
            var store = hookStore(one(), URL, record);
            var controller = uploaded(store);
            QueueTests.reply(controller, 412, null);
            var cleared = store.loadHook() == null;
            QueueTests.syncOneDay(controller);
            var shown = record ? controller.errorCode() == Err.NONE :
                controller.errorCode() == Err.WEBHOOK_FAILED &&
                Model.sameString(controller.webhookFailedNotice(), "Garmin sync failed · HTTP 412");
            var diag = controller.diagnostics().find(" · Webhook: HTTP 412") != null;
            var secret = controller.diagnostics().find("example") == null;
            ok = WorkoutTests.check(logger, cleared && shown && diag && secret,
                record ? "activity on: Diagnostics only" : "activity off: Home after the refresh") && ok;
        }
        LiftosaurLogic.saveHookProblem(null);
        return ok;
    }

    (:test)
    function testFailureSurvivesFailedRefresh(logger as Test.Logger) as Boolean {
        var controller = uploaded(hookStore(one(), URL, false));
        QueueTests.reply(controller, 401, null);
        QueueTests.reply(controller, 400, null);
        var sync = controller.errorCode() == Err.ROUTINE_SYNC_REQUEST_FAILED;
        LiftosaurLogic.saveHookProblem(null);
        LiftosaurLogic.saveSyncProblem(null);
        return WorkoutTests.check(logger, sync, "a failed refresh is reported first");
    }

    (:test)
    function testRetryKeepsAttemptsThenSucceeds(logger as Test.Logger) as Boolean {
        var store = hookStore(one(), URL, false);
        var controller = uploaded(store);
        var since = (store.loadHook() as Array)[0];
        QueueTests.reply(controller, 503, null);
        var due = store.loadHook() as Array;
        var kept = due[0] == since && due[1] == 1 && controller.liftosaurSync().retryWaiting();
        QueueTests.syncOneDay(controller);
        var quiet = controller.errorCode() == Err.NONE && QueueTests.idle(controller);
        controller.liftosaurSync().retryNow();
        var again = calling(controller);
        QueueTests.reply(controller, -104, null);
        var offline = (store.loadHook() as Array)[1] == 1;
        controller.retryUploads();
        QueueTests.reply(controller, -400, null);
        var done = store.loadHook() == null && LiftosaurLogic.loadHookProblem() == null;
        return WorkoutTests.check(logger, kept && quiet && again && offline && done,
            "retry keeps the flag; -104 is no attempt; a later success clears");
    }

    (:test)
    function testRelaunchSendsThenRefreshes(logger as Test.Logger) as Boolean {
        var store = hookStore([], URL, true);
        store.saveHook(Time.now().value() - 100, 2);
        var controller = QueueTests.fake(store);
        controller.retryUploads();
        controller.launchRefresh(Time.now().value());
        QueueTests.drive(controller);
        var call = calling(controller);
        QueueTests.reply(controller, 200, null);
        return WorkoutTests.check(logger, call && QueueTests.asking(controller, Liftosaur.REQ_SYNC_NEXT, null),
            "launch: the call, then the refresh");
    }

    (:test)
    function testGivesUpAfterSevenDays(logger as Test.Logger) as Boolean {
        var ok = true;
        var offsets = [-WebhookLogic.MAX_AGE_SEC - 10, 1000];
        for (var i = 0; i < offsets.size(); i++) {
            var store = hookStore([], URL, false);
            store.saveHook(Time.now().value() + (offsets[i] as Number), 5);
            var controller = QueueTests.fake(store);
            controller.retryUploads();
            ok = WorkoutTests.check(logger, QueueTests.idle(controller) && store.loadHook() == null &&
                Model.sameString(LiftosaurLogic.loadHookProblem(), "gave up after 7 days") &&
                controller.errorCode() == Err.WEBHOOK_FAILED &&
                Model.sameString(controller.webhookFailedNotice(), "Garmin sync failed"),
                "dropped with a note") && ok;
        }
        LiftosaurLogic.saveHookProblem(null);
        return ok;
    }

    (:test)
    function testBadFlagAndRemovedUrl(logger as Test.Logger) as Boolean {
        var store = hookStore([], URL, true);
        var values = [7, "x", [1], [1, 2, 3], ["1", 2], [-1, 0], [1, null]];
        var ok = true;
        for (var i = 0; i < values.size(); i++) {
            store.writeKey("hook.due", values[i]);
            ok = ok && store.loadHook() == null;
        }
        ok = WorkoutTests.check(logger, ok, "a damaged flag counts as none");
        store.saveHook(Time.now().value(), 0);
        Prefs.useTestStore({});
        var controller = QueueTests.fake(store);
        controller.retryUploads();
        return WorkoutTests.check(logger, QueueTests.idle(controller) && store.loadHook() == null,
            "a removed address drops the call") && ok;
    }

    (:test)
    function testFailedUploadDoesNotHoldBack(logger as Test.Logger) as Boolean {
        var codes = [422, 401, 409];
        var ok = true;
        for (var i = 0; i < codes.size(); i++) {
            var store = hookStore(two(), URL, false);
            var controller = uploaded(store);
            var code = codes[i] as Number;
            QueueTests.reply(controller, code, code == 409 ?
                {"error" => {"code" => Liftosaur.ERR_ALREADY_ACTIVE, "message" => "x"}} : null);
            var sent = calling(controller);
            var error = controller.errorCode();
            QueueTests.reply(controller, 412, null);
            var kept = controller.errorCode() == error && error != Err.WEBHOOK_FAILED &&
                QueueTests.idle(controller);
            ok = WorkoutTests.check(logger, sent && kept,
                "sent although the queue stopped; the upload notice wins " + code.toString()) && ok;
        }
        // A failed preview lets the queue go on: the call follows at its end.
        var store = hookStore([QueueTests.finishJob("s-one", "Push"), QueueTests.startJob("s-two")], URL, true);
        var controller = uploaded(store);
        QueueTests.reply(controller, 400, QueueTests.invalid());
        ok = WorkoutTests.check(logger, calling(controller), "sent after a failed preview") && ok;
        LiftosaurLogic.saveHookProblem(null);
        return ok;
    }

    (:test)
    function testRetryableUploadFailureWaits(logger as Test.Logger) as Boolean {
        var store = hookStore(two(), URL, true);
        var controller = uploaded(store);
        QueueTests.reply(controller, 503, null);
        var waits = QueueTests.idle(controller) && store.loadHook() != null;
        controller.liftosaurSync().retryNow();
        QueueTests.reply(controller, 200, null);
        return WorkoutTests.check(logger, waits && calling(controller), "the call waits for the retry");
    }

    (:test)
    function testTimeoutAndWorkoutStart(logger as Test.Logger) as Boolean {
        var store = RefreshTests.cachedStore();
        Prefs.useTestStore({"webhookUrl" => URL});
        store.saveHook(Time.now().value(), 0);
        var controller = QueueTests.fake(store);
        controller.retryUploads();
        var id = (controller.routineDays()[0] as Dictionary)["id"] as String;
        controller.prepareWorkoutStart(id, 1790752141);
        controller.reserveWorkoutStart();
        controller.commitWorkoutStart(1790752141);
        var stays = calling(controller);
        controller.liftosaurSync().requestTimedOut();
        var counted = (store.loadHook() as Array)[1] == 1;
        var noRetry = !controller.liftosaurSync().retryWaiting();
        controller.retryUploads();
        var none = QueueTests.idle(controller);
        controller.finish("aborted", 1790752150);
        RecordingOffTests.finalizeAll(controller);
        return WorkoutTests.check(logger, stays && counted && noRetry && none,
            "in flight survives a start; nothing new while busy");
    }

    (:test)
    function testRetryDuringSyncIsNotLost(logger as Test.Logger) as Boolean {
        var controller = uploaded(hookStore(one(), URL, true));
        QueueTests.reply(controller, 503, null);
        var syncing = QueueTests.asking(controller, Liftosaur.REQ_SYNC_NEXT, null);
        controller.liftosaurSync().retryNow();
        QueueTests.syncOneDay(controller);
        return WorkoutTests.check(logger, syncing && calling(controller),
            "the running sync sends it when it ends");
    }

    // A store after a failed call, as the next launch finds it.
    function failedStore(record as Boolean, url as String) as UploadStoreTests.UploadMemoryStore {
        var store = hookStore([], url, record);
        LiftosaurLogic.saveHookProblem("HTTP 412");
        return store;
    }

    function launch(store as UploadStoreTests.UploadMemoryStore) as SessionController {
        var controller = QueueTests.fake(store);
        controller.restoreWebhookNotice();
        controller.retryUploads();
        return controller;
    }

    function shows(controller as SessionController) as Boolean {
        return controller.errorCode() == Err.WEBHOOK_FAILED &&
            Model.sameString(controller.webhookFailedNotice(), "Garmin sync failed · HTTP 412");
    }

    (:test)
    function testFailureIsShownAfterRelaunch(logger as Test.Logger) as Boolean {
        var store = hookStore(one(), URL, false);
        var controller = uploaded(store);
        QueueTests.reply(controller, 412, null);
        var again = Prefs.override as Dictionary;
        var next = SyncStageTests.relaunch(store);
        Prefs.useTestStore(again);
        var restored = shows(launch(next));
        var ok = WorkoutTests.check(logger, restored, "back on Home at the next launch");
        // A refresh sync does not hide it.
        var refreshed = launch(failedStore(false, URL));
        refreshed.syncRoutines();
        QueueTests.syncOneDay(refreshed);
        ok = WorkoutTests.check(logger, shows(refreshed), "a sync brings it back") && ok;
        LiftosaurLogic.saveHookProblem(null);
        return ok;
    }

    (:test)
    function testRestoreRules(logger as Test.Logger) as Boolean {
        var on = launch(failedStore(true, URL));
        var ok = WorkoutTests.check(logger, on.errorCode() == Err.NONE, "switch on: nothing");
        var noUrl = launch(failedStore(false, ""));
        ok = WorkoutTests.check(logger, noUrl.errorCode() == Err.NONE, "no address: nothing") && ok;
        var store = failedStore(false, URL);
        store.saveHook(Time.now().value(), 0);
        var due = launch(store);
        ok = WorkoutTests.check(logger, due.errorCode() == Err.NONE, "a call is still due: nothing") && ok;
        var job = QueueTests.finishJob("s-one", "Push");
        job["lastError"] = "program_changed";
        var stuck = QueueTests.queueStore([job]);
        Prefs.useTestStore({"webhookUrl" => URL, "saveGarminActivity" => false});
        var upload = QueueTests.fake(stuck);
        upload.restoreWebhookNotice();
        ok = WorkoutTests.check(logger, upload.errorCode() == Err.WORKOUT_UPLOAD_MAPPING,
            "a failed upload wins") && ok;
        var switched = launch(failedStore(false, URL));
        Prefs.setValue("saveGarminActivity", true);
        switched.settingsChanged();
        ok = WorkoutTests.check(logger, switched.errorCode() == Err.NONE, "switched on: gone") && ok;
        LiftosaurLogic.saveHookProblem(null);
        return ok;
    }

    (:test)
    function testDeliveredCallClearsTheNotice(logger as Test.Logger) as Boolean {
        var controller = launch(failedStore(false, URL));
        controller.testWebhook();
        QueueTests.reply(controller, 412, null);
        var kept = shows(controller) && LiftosaurLogic.loadHookProblem() != null;
        controller.testWebhook();
        QueueTests.reply(controller, 200, null);
        var cleared = controller.errorCode() == Err.NONE && LiftosaurLogic.loadHookProblem() == null;
        var ok = WorkoutTests.check(logger, kept && cleared, "a successful test clears it");
        var store = failedStore(false, URL);
        var next = launch(store);
        store.saveHook(Time.now().value(), 0);
        next.retryUploads();
        QueueTests.reply(next, 202, null);
        return WorkoutTests.check(logger, next.errorCode() == Err.NONE &&
            LiftosaurLogic.loadHookProblem() == null, "so does the next delivered call") && ok;
    }

    (:test)
    function testTestWebhook(logger as Test.Logger) as Boolean {
        var store = hookStore([], URL, false);
        var controller = QueueTests.fake(store);
        var started = controller.testWebhook() == null &&
            QueueTests.asking(controller, Liftosaur.REQ_WEBHOOK_TEST, null);
        var busy = Model.sameString(controller.testWebhook(), "Busy, try again");
        var headers = (controller.liftosaurSync().fakeRequest() as Dictionary)["headers"] as Dictionary;
        var untouched = store.loadHook() == null && store.writes.indexOf("hook.due") < 0;
        return WorkoutTests.check(logger, started && busy && headers.size() == 1 && untouched,
            "same request; the flag is left alone");
    }
}
