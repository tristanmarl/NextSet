import Toybox.Lang;
import Toybox.System;
import Toybox.Test;

// Setting "Send and receive": LiveLink's looks and LiveReceive's steps, with the fake transport.
module LiveReceiveTests {

    // Keeps the laps a reply writes.
    class LapController extends SessionController {
        public var laps as Array = [];

        function initialize(store as Store) {
            SessionController.initialize(store);
        }

        public function recordLap(payload as Dictionary) as Void {
            laps.add(payload);
        }
    }

    // The app started again on the same storage.
    function relaunch(day as LiveLinkTests.Day) as LapController {
        var controller = new LapController(day.store);
        controller.liftosaurSync().useFakeTransport();
        day.controller = controller;
        controller.resumeUploads();
        return controller;
    }

    // Looks the link sends by itself during a rest, each answered with the same workout.
    function polls(day as LiveLinkTests.Day, response as Dictionary) as Number {
        var count = 0;
        for (var i = 0; i < 60 && day.sync().liveDue() != null && count < 10; i++) {
            day.sync().runDue(day.sync().liveDue() as Number);
            if (day.asks(Liftosaur.REQ_LIVE_LOOK)) {
                count++;
                day.sync().onApiReply(200, response, day.sync().requestNumber());
            }
        }
        return count;
    }

    // At most 6 looks without a change; a change or a new rest starts again.
    (:test)
    function testLookCap(logger as Test.Logger) as Boolean {
        var day = opened(2);
        send(day, 0);
        answer(day, 200, workout(day, 1));
        Test.assertEqual(6, polls(day, workout(day, 1)));
        look(day);
        answer(day, 200, workout(day, 2));
        Test.assertEqual(6, polls(day, workout(day, 2)));
        send(day, 2);
        answer(day, 200, workout(day, 3));
        Test.assertEqual(0, polls(day, workout(day, 3)));
        return true;
    }

    // A new rest starts the count again.
    (:test)
    function testLookCapPerRest(logger as Test.Logger) as Boolean {
        var day = opened(2);
        send(day, 0);
        answer(day, 200, workout(day, 1));
        Test.assertEqual(6, polls(day, workout(day, 1)));
        send(day, 1);
        answer(day, 200, workout(day, 2));
        Test.assertEqual(6, polls(day, workout(day, 2)));
        return true;
    }

    // A running workout with set 2 logged on the watch, and a look whose reply ticks set 0, run
    // `steps` steps into taking it over.
    function midway(steps as Number) as LiveLinkTests.Day {
        var day = opened(2);
        relaunch(day);
        settle(day);
        send(day, 2);
        var logged = workout(day, 0);
        var sets = LiveLogicTests.entryOf(logged)["sets"] as Array;
        LiveLogicTests.put(sets[2] as Dictionary, "completed", {"reps" => 10, "weight" => "60kg"});
        answer(day, 200, logged);
        look(day);
        LiveLogicTests.put(sets[0] as Dictionary, "completed", {"reps" => 10, "weight" => "60kg"});
        day.sync().onApiReply(200, logged, day.sync().requestNumber());
        for (var i = 0; i < steps && day.sync().liveDue() != null &&
                (day.sync().liveDue() as Number) - System.getTimer() < 5000; i++) {
            day.sync().runDue(day.sync().liveDue() as Number);
        }
        return day;
    }

    function laps(day as LiveLinkTests.Day) as Number {
        return (day.controller as LapController).laps.size();
    }

    // Whether the record knows what Liftosaur has for set 0.
    function recorded(day as LiveLinkTests.Day) as Boolean {
        return day.confirmed(0) != null;
    }

    const STEPS = 9;

    (:test)
    function testSaveInEveryStage(logger as Test.Logger) as Boolean {
        var committed = 0;
        for (var k = 0; k < STEPS; k++) {
            var day = midway(k);
            var done = slot(day, 0)["completed"] != null;
            committed += done ? 1 : 0;
            day.finish("completed");
            var history = day.store.loadPair("history0") as Dictionary;
            var slots = (history["exercises"] as Array)[0]["slots"] as Array;
            logger.debug("step " + k.toString() + " committed " + done.toString());
            Test.assert(slots[2]["completed"] != null);
            Test.assertEqual(done, slots[0]["completed"] != null);
            Test.assertEqual(done, recorded(day));
            Test.assertEqual(done ? 1 : 0, laps(day));
        }
        Test.assert(committed > 0 && committed < STEPS);
        return true;
    }

    (:test)
    function testDiscardInEveryStage(logger as Test.Logger) as Boolean {
        for (var k = 0; k < STEPS; k++) {
            var day = midway(k);
            day.finish("aborted");
            day.drive();
            Test.assertEqual("discard", day.state());
            Test.assert(!day.controller.isWorkoutRunning());
        }
        return true;
    }

    // The app closes, then starts again: what was committed has its record and lap, the rest
    // comes with the next reply.
    (:test)
    function testStopInEveryStage(logger as Test.Logger) as Boolean {
        for (var k = 0; k < STEPS; k++) {
            var day = midway(k);
            var done = slot(day, 0)["completed"] != null;
            day.controller.stopLive();
            Test.assertEqual(done ? 1 : 0, laps(day));
            Test.assertEqual(done, recorded(day));
            relaunch(day);
            Test.assertEqual(done, slot(day, 0)["completed"] != null);
            Test.assert(slot(day, 2)["completed"] != null);
            var again = workout(day, 1);
            var sets = LiveLogicTests.entryOf(again)["sets"] as Array;
            LiveLogicTests.put(sets[2] as Dictionary, "completed", {"reps" => 10, "weight" => "60kg"});
            look(day);
            answer(day, 200, again);
            Test.assert(slot(day, 0)["completed"] != null);
            Test.assert(recorded(day));
            Test.assertEqual(done ? 0 : 1, laps(day));
        }
        return true;
    }

    // Runs what the link has to do now, not the looks it plans for later.
    function settle(day as LiveLinkTests.Day) as Void {
        var sync = day.sync();
        for (var i = 0; i < 40 && sync.requestPurpose() == null && sync.liveDue() != null &&
                (sync.liveDue() as Number) - System.getTimer() < 5000; i++) {
            sync.runDue(sync.liveDue() as Number);
        }
    }

    function opened(mode as Number) as LiveLinkTests.Day {
        getApp().keyAt = null;
        var day = new LiveLinkTests.Day(mode);
        day.open();
        settle(day);
        return day;
    }

    function slot(day as LiveLinkTests.Day, number as Number) as Dictionary {
        var session = day.controller.session() as Dictionary;
        return ((session["exercises"] as Array)[0]["slots"] as Array)[number] as Dictionary;
    }

    // The workout in Liftosaur with the first `done` sets completed as planned.
    function workout(day as LiveLinkTests.Day, done as Number) as Dictionary {
        var response = day.workout(0, 0);
        var sets = LiveLogicTests.entryOf(response)["sets"] as Array;
        for (var i = 0; i < done; i++) {
            LiveLogicTests.put(sets[i] as Dictionary, "completed", {"reps" => 10, "weight" => "60kg"});
        }
        return response;
    }

    // Logs a set and runs the link until its write is out.
    function send(day as LiveLinkTests.Day, number as Number) as Void {
        day.log(number);
        for (var i = 0; i < 6 && !day.asks(Liftosaur.REQ_LIVE_SETS); i++) {
            day.sync().runDue(day.sync().liveDue() as Number);
        }
    }

    function answer(day as LiveLinkTests.Day, code as Number, data as Dictionary?) as Void {
        day.sync().onApiReply(code, data, day.sync().requestNumber());
        settle(day);
    }

    function look(day as LiveLinkTests.Day) as Void {
        day.sync().fakeOverview(true);
        day.sync().live().lookSoon();
        for (var i = 0; i < 4 && !day.asks(Liftosaur.REQ_LIVE_LOOK); i++) {
            day.sync().runDue(day.sync().liveDue() as Number);
        }
    }

    (:test)
    function testOpenStampsIds(logger as Test.Logger) as Boolean {
        var day = opened(2);
        Test.assertEqual(true, day.record()["receive"]);
        Test.assertEqual("p-0", slot(day, 0)["sid"]);
        return true;
    }

    // Rule R6: with "Send sets" nothing of it runs.
    (:test)
    function testSendOnly(logger as Test.Logger) as Boolean {
        var day = opened(1);
        Test.assert(!day.record().hasKey("receive"));
        Test.assert(slot(day, 0)["sid"] == null);
        look(day);
        Test.assert(day.asks(null));
        send(day, 0);
        answer(day, 200, workout(day, 2));
        Test.assert(slot(day, 1)["completed"] == null);
        Test.assert(!day.record().hasKey("omitted"));
        return true;
    }

    (:test)
    function testLookTakesTick(logger as Test.Logger) as Boolean {
        var day = opened(2);
        look(day);
        Test.assert(day.asks(Liftosaur.REQ_LIVE_LOOK));
        answer(day, 200, workout(day, 1));
        Test.assertEqual(true, (slot(day, 0)["completed"] as Dictionary)["phone"]);
        Test.assert(day.sync().fakeNotes().indexOf("Changed on phone") >= 0);
        return true;
    }

    // Under another screen the reply is dropped.
    (:test)
    function testBadMoment(logger as Test.Logger) as Boolean {
        var day = opened(2);
        look(day);
        day.sync().fakeScreen(true);
        answer(day, 200, workout(day, 1));
        Test.assert(slot(day, 0)["completed"] == null);
        day.sync().fakeScreen(false);
        // A key in what the link takes as now (the test runs ahead of the clock).
        getApp().keyAt = System.getTimer() + 10000;
        look(day);
        answer(day, 200, workout(day, 1));
        Test.assert(slot(day, 0)["completed"] == null);
        getApp().keyAt = null;
        return true;
    }

    // The reply to a sent set is used, and does not count as having shown that set.
    (:test)
    function testSentReply(logger as Test.Logger) as Boolean {
        var day = opened(2);
        send(day, 0);
        answer(day, 200, workout(day, 2));
        Test.assertEqual(true, (slot(day, 1)["completed"] as Dictionary)["phone"]);
        Test.assert(!day.record().hasKey("omitted"));
        // Open there 60 s later would be an un-tick, had this reply counted.
        look(day);
        answer(day, 200, workout(day, 0));
        Test.assert(slot(day, 0)["completed"] != null);
        return true;
    }

    // Sent without values and the reply not taken over: noted until a later one is.
    (:test)
    function testOmittedKept(logger as Test.Logger) as Boolean {
        var day = opened(2);
        send(day, 0);
        answer(day, 200, null);
        Test.assertEqual("[p-0]", day.record()["omitted"].toString());
        look(day);
        answer(day, 200, workout(day, 1));
        Test.assert(!day.record().hasKey("omitted"));
        return true;
    }

    (:test)
    function testPollsDuringRest(logger as Test.Logger) as Boolean {
        var day = opened(2);
        send(day, 0);
        answer(day, 200, workout(day, 1));
        for (var i = 0; i < 8 && day.sync().requestPurpose() == null && day.sync().liveDue() != null; i++) {
            logger.debug("due in " + ((day.sync().liveDue() as Number) - System.getTimer()).toString());
            day.sync().runDue(day.sync().liveDue() as Number);
        }
        Test.assert(day.asks(Liftosaur.REQ_LIVE_LOOK));
        return true;
    }

    // A weight changed before the ids are known is the lifter's own: a new target leaves it.
    (:test)
    function testEditBeforeOpen(logger as Test.Logger) as Boolean {
        getApp().keyAt = null;
        var day = new LiveLinkTests.Day(2);
        var entry = (day.controller.session() as Dictionary)["exercises"][0]["entryId"] as String;
        Test.assert(day.controller.updateDraft(entry, 0, "load100", 6500));
        Test.assertEqual(true, (slot(day, 0)["draft"] as Dictionary)["ownLoad"]);
        return true;
    }

    (:test)
    function testNoRoom(logger as Test.Logger) as Boolean {
        var day = opened(2);
        send(day, 0);
        answer(day, -402, null);
        Test.assertEqual(true, day.record()["noLooks"]);
        Test.assertEqual("10|6000|||", day.confirmed(0));
        send(day, 1);
        answer(day, 200, workout(day, 3));
        Test.assert(slot(day, 2)["completed"] == null);
        look(day);
        Test.assert(day.asks(null));
        var count = 0;
        var notes = day.sync().fakeNotes();
        for (var i = 0; i < notes.size(); i++) {
            count += notes[i].equals("Phone change not shown") ? 1 : 0;
        }
        Test.assertEqual(1, count);
        return true;
    }

    (:test)
    function testFloor(logger as Test.Logger) as Boolean {
        Test.assert(LiveLogic.replyUsable(LiveLogic.REPLY_FLOOR, 200));
        Test.assert(!LiveLogic.replyUsable(LiveLogic.REPLY_FLOOR - 1, 200));
        Test.assert(!LiveLogic.replyUsable(500000, -402));
        Test.assert(!LiveLogic.replyUsable(500000, -403));
        Test.assert(LiveLogic.replyUsable(500000, -104));
        return true;
    }

    // Save before the reply was taken over: the upload sends the watch's values.
    (:test)
    function testOmittedAtSave(logger as Test.Logger) as Boolean {
        var body = {"sets" => [{"setId" => "a", "completed" => {"reps" => 5}},
            {"setId" => "b", "completed" => {"reps" => 5, "weight" => "60kg"}},
            {"setId" => "c", "completed" => null}]};
        Test.assertEqual("[a]", LiveLogic.omittedIds(body).toString());
        var record = LiveLogic.addOmitted({"sets" => {"e|0" => ["a", "5|6000|||"],
            "e|1" => ["b", "5|6000|||"]}}, ["a"]);
        var closed = LiveLogic.closeOmitted(record);
        Test.assertEqual(Liftosaur.LIVE_UNKNOWN, ((closed["sets"] as Dictionary)["e|0"] as Array)[1]);
        Test.assertEqual("5|6000|||", ((closed["sets"] as Dictionary)["e|1"] as Array)[1]);
        Test.assert(!closed.hasKey("omitted"));
        return true;
    }

    (:test)
    function testMoveKeys(logger as Test.Logger) as Boolean {
        var before = {"sets" => {"e|0" => ["a", null], "e|1" => ["b", null], "e|2" => ["c", null]}};
        var after = {"sets" => {"e|0" => ["b", null], "e|1" => ["a", null]}};
        Test.assertEqual("[e|1, e|0]", LiveLogic.moveKeys(["e|0", "e|1", "e|2"], before, after).toString());
        return true;
    }
}
