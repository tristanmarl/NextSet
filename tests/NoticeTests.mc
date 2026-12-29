import Toybox.Lang;
import Toybox.Test;

module NoticeTests {

    (:test)
    function testNoticeSplitsOnlyWhenTooWide(logger as Test.Logger) as Boolean {
        var m = new SyncProblemTests.FixedMeasure();
        var fits = TextWrap.notice("Queue damaged · MENU clear", m, 260, 200);
        var oneLine = fits.size() == 1 && Model.sameString(fits[0], "Queue damaged · MENU clear");
        var dot = TextWrap.notice("Queue damaged · MENU clear", m, 180, 160);
        var atDot = dot.size() == 2 && Model.sameString(dot[0], "Queue damaged") &&
            Model.sameString(dot[1], "MENU clear");
        var words = TextWrap.notice("Finish open Liftosaur workout", m, 220, 200);
        var atSpace = words.size() == 2 && Model.sameString(words[0], "Finish open Liftosaur") &&
            Model.sameString(words[1], "workout");
        // A part after the dot that does not fit the lower line: wrapped by words instead.
        var wide = TextWrap.notice("Sync failed · a much longer part", m, 170, 170);
        var wrapped = wide.size() == 2 && Model.sameString(wide[0], "Sync failed · a") &&
            Model.sameString(wide[1], "much longer part");
        var ok = WorkoutTests.check(logger, oneLine, "a text that fits stays one line");
        ok = WorkoutTests.check(logger, atDot, "a long text breaks at the dot and drops it") && ok;
        ok = WorkoutTests.check(logger, atSpace, "without a dot the first line takes the words that fit") && ok;
        return WorkoutTests.check(logger, wrapped, "a part too wide for a line is wrapped by words") && ok;
    }

    (:test)
    function testSummaryDropsMenuHint(logger as Test.Logger) as Boolean {
        var pending = LiftosaurLogic.withoutMenuHint(Err.shortMessage(Err.WORKOUT_UPLOAD_FAILED) as String);
        var large = LiftosaurLogic.withoutMenuHint(Err.shortMessage(Err.WORKOUT_UPLOAD_RESPONSE_TOO_LARGE) as String);
        var changed = LiftosaurLogic.withoutMenuHint(Err.shortMessage(Err.WORKOUT_UPLOAD_MAPPING) as String);
        var damaged = LiftosaurLogic.withoutMenuHint(Err.shortMessage(Err.UPLOAD_QUEUE_DAMAGED) as String);
        var ok = WorkoutTests.check(logger, Model.sameString(pending, "Upload pending"), "pending without hint");
        ok = WorkoutTests.check(logger, Model.sameString(large, "Reply too large"), "large without hint") && ok;
        ok = WorkoutTests.check(logger, Model.sameString(changed, "Program changed"), "changed without hint") && ok;
        ok = WorkoutTests.check(logger, Model.sameString(damaged, "Queue damaged"), "damaged without hint") && ok;
        return WorkoutTests.check(logger, Model.sameString(LiftosaurLogic.withoutMenuHint("Sync failed · HTTP 404"),
            "Sync failed · HTTP 404"), "a code stays") && ok;
    }
}
