import Toybox.Lang;
import Toybox.Test;

module ClockTests {

    function clockCheck(logger as Test.Logger, condition as Boolean, message as String) as Boolean {
        if (!condition) {
            logger.error(message);
            return false;
        }
        return true;
    }

    (:test)
    function testRestClockDeadlineExpiry(logger as Test.Logger) as Boolean {
        var rest = RestClock.create(4, "upper-row", 1, 100, 60) as Dictionary;
        var before = RestClock.expire(rest, 159);
        var expired = RestClock.expire(rest, 160) as Dictionary;
        return clockCheck(logger, rest["endsAt"] == 160 &&
                RestClock.remaining(rest, 100) == 60 &&
                RestClock.remaining(rest, 159) == 1 &&
                RestClock.remaining(rest, 160) == 0,
                "rest deadline and remaining clamp are wrong") &&
            clockCheck(logger, before == null &&
                Model.sameString(expired["state"], "expired") && expired["alertConsumed"] == true &&
                RestClock.expire(expired, 200) == null &&
                Model.sameString(rest["state"], "running"),
                "expiry must be returned once without mutating its input");
    }

    (:test)
    function testRestClockSkip(logger as Test.Logger) as Boolean {
        var rest = RestClock.create(8, "upper-row", 0, 100, 1780) as Dictionary;
        var skipped = RestClock.skip(rest);
        return clockCheck(logger, RestClock.create(1, "upper-row", 0, 100, 0) == null &&
                skipped["id"] == 8 && Model.sameString(skipped["state"], "dismissed") &&
                skipped["alertConsumed"] == true && Model.sameString(rest["state"], "running"),
                "zero-duration create or skip semantics are wrong");
    }

    (:test)
    function testRestClockPauseResume(logger as Test.Logger) as Boolean {
        var rest = RestClock.create(2, "upper-row", 1, 100, 60) as Dictionary;
        var paused = RestClock.pause(rest, 125) as Dictionary;
        var resumed = RestClock.resume(paused, 500) as Dictionary;
        return clockCheck(logger, Model.sameString(paused["state"], "paused") &&
                RestClock.remaining(paused, 300) == 35 && RestClock.pause(paused, 300) == null,
                "paused rest must preserve its remaining duration") &&
            clockCheck(logger, Model.sameString(resumed["state"], "running") &&
                resumed["endsAt"] == 535 && RestClock.remaining(resumed, 500) == 35 &&
                Model.sameString(rest["state"], "running"),
                "resuming rest must restart from its saved remaining duration without mutating source");
    }

    (:test)
    function testBuzzLogicSecondBuzzTiming(logger as Test.Logger) as Boolean {
        var at = BuzzLogic.repeatAt(10000);
        var early = BuzzLogic.repeatDue(at, 10200, false);
        var onTime = BuzzLogic.repeatDue(at, 10900, false);
        var blocked = BuzzLogic.repeatDue(at, 10900, true);
        var none = BuzzLogic.repeatDue(null, 10900, false);
        var late = BuzzLogic.repeatDue(at, 14000, false);
        var stale = BuzzLogic.repeatStale(at, 14000);
        var fresh = BuzzLogic.repeatStale(at, 11000);
        return clockCheck(logger, at == 10400 && !early && onTime && !blocked && !none,
                "second buzz must wait 400 ms, skip blocked ticks and ignore none") &&
            clockCheck(logger, !late && stale && !fresh && !BuzzLogic.repeatStale(null, 99999),
                "an old pending second buzz is dropped, not fired");
    }

    // System.getTimer() is negative after 24.8 days of uptime and wraps on the way.
    (:test)
    function testBuzzLogicNegativeAndWrappingTimer(logger as Test.Logger) as Boolean {
        var negative = BuzzLogic.repeatAt(-10000);
        var early = BuzzLogic.repeatDue(negative, -9800, false);
        var onTime = BuzzLogic.repeatDue(negative, -9500, false);
        var stale = BuzzLogic.repeatStale(negative, -6000);
        var wrapped = BuzzLogic.repeatAt(2147483447);
        var waiting = BuzzLogic.repeatDue(wrapped, 2147483547, false);
        var after = BuzzLogic.repeatDue(wrapped, -2147483000, false);
        var keep = BuzzLogic.repeatStale(wrapped, 2147483547);
        var until = -2147483000;
        var confirm = !LiftosaurLogic.isDue(until, 2147483000) && LiftosaurLogic.isDue(until, -2147482000) &&
            !LiftosaurLogic.isDue(null, -1);
        return clockCheck(logger, !early && onTime && stale, "negative times work") &&
            clockCheck(logger, wrapped < 0 && !waiting && after && !keep && confirm,
                "a due time behind the wrap works");
    }
}
