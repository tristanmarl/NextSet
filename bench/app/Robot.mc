// The robot of the bench (bench/README.md). build.py copies this file into the patched throwaway
// copy of NextSet; it is never part of the store app.
import Toybox.Application;
import Toybox.Attention;
import Toybox.Communications;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.System;
import Toybox.Timer;
import Toybox.WatchUi;

// Stands in for Timer.Timer in the copy. An app may run only three timers and NextSet uses all
// three, so one real timer drives these and the robot.
class BenchTimer {
    var callback = null;
    var due as Number = 0;
    var period as Number = 0;
    var repeats as Boolean = false;

    function start(method, ms, repeat) as Void {
        stop();
        callback = method;
        period = ms;
        repeats = repeat;
        due = System.getTimer() + ms;
        Bench.timers.add(self);
        if (Bench.timers.size() > 3) {
            Bench.line("@timers", {"n" => Bench.timers.size()});
        }
    }

    function stop() as Void {
        Bench.timers.remove(self);
    }
}

// What a real key release hands to ExerciseDelegate.onKeyReleased.
class BenchKeyEvent {
    function getKey() {
        return WatchUi.KEY_ENTER;
    }

    function getType() {
        return WatchUi.PRESS_TYPE_UP;
    }
}

class BenchView extends WatchUi.View {
    function initialize() {
        View.initialize();
    }

    function onUpdate(dc) {
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_BLACK);
        dc.clear();
        dc.drawText(dc.getWidth() / 2, dc.getHeight() / 2, Graphics.FONT_SMALL, "bench",
            Graphics.TEXT_JUSTIFY_CENTER);
    }
}

module Bench {
    var timers as Array = [] as Array;
    var robot = null;
    // Used by broken/forgetset.json only.
    var lastWorking = null;

    function start() as Void {
        robot = new BenchRobot();
        robot.run();
    }

    // Lines held back while the lifter's START runs, so that @logged follows its @press.
    var held = null;

    // The crash the script asked for, not happened yet: [what, n, points seen, again after so many or
    // null, and then the first n].
    var crash = null;
    // The fields of what the running press logs, corrects or deletes, for @trying.
    var trying = null;
    // Lowest free memory of the run: [KB, where].
    var low = null;
    // Replies the app has seen, for ["until", "reply"].
    var replies as Number = 0;
    // Storage writes seen so far, so the robot notices a saved "live" record.
    var storedCount as Number = 0;

    // One of the points a crash can be asked for: "stored", "asked", "answered".
    function point(what) as Void {
        if ("answered".equals(what)) {
            replies++;
        } else if ("stored".equals(what)) {
            storedCount++;
        }
        if (crash == null || !what.equals(crash[0])) {
            return;
        }
        crash[2]++;
        if (crash[2] >= crash[1]) {
            die();
        }
    }

    // Like a watch out of memory: no exception NextSet could catch, no onStop.
    function die() as Void {
        release();
        if (trying != null) {
            line("@trying", trying);
        }
        line("@crash", {"what" => crash[0], "n" => crash[1]});
        var crashes = Application.Storage.getValue("bench.crashes");
        Application.Storage.setValue("bench.crashes", crashes == null ? 1 : crashes + 1);
        if (crash[3] == null) {
            Application.Storage.deleteValue("bench.crash");
        } else {
            // Dead twice without getting on (a sync starts again from the beginning): wait longer.
            // first + every, first + 2 * every, ... so that the runs of a sweep, one for each
            // first n, still end at every point between them.
            var at = robot.progress();
            var last = Application.Storage.getValue("bench.death");
            var deaths = last != null && at.equals(last[0]) ? last[1] + 1 : 1;
            Application.Storage.setValue("bench.death", [at, deaths]);
            var next = deaths == 1 ? crash[3] : crash[4] + crash[3] * (deaths - 1);
            Application.Storage.setValue("bench.crash", [crash[0], next, 0, crash[3], crash[4]]);
        }
        robot.again();
        var nothing = null;
        (nothing as Lang.Dictionary).size();
    }

    function sample(at) as Void {
        var kb = System.getSystemStats().freeMemory / 1024;
        if (low == null || kb < low[0]) {
            low = [kb, at];
            Application.Storage.setValue("bench.low", low);
        }
    }

    // One @name {json} line.
    function line(name, fields) as Void {
        var text = name + " " + json(fields);
        if (held != null) {
            held.add(text);
        } else {
            System.println(text);
        }
    }

    function release() as Void {
        var lines = held;
        held = null;
        for (var i = 0; lines != null && i < lines.size(); i++) {
            System.println(lines[i]);
        }
    }

    function commit(domain) as Void {
        line("@commit", {"domain" => domain, "t" => System.getTimer()});
        point("stored");
    }

    function vibrate(profiles) as Void {
        line("@buzz", {"t" => System.getTimer()});
        Attention.vibrate(profiles);
    }

    function json(value) as String {
        if (value == null) {
            return "null";
        }
        if (value instanceof String) {
            return quoted(value);
        }
        if (value instanceof Array) {
            var text = "[";
            for (var i = 0; i < value.size(); i++) {
                text += (i == 0 ? "" : ",") + json(value[i]);
            }
            return text + "]";
        }
        if (value instanceof Dictionary) {
            var keys = value.keys();
            var text = "{";
            for (var i = 0; i < keys.size(); i++) {
                text += (i == 0 ? "" : ",") + quoted(keys[i].toString()) + ":" + json(value[keys[i]]);
            }
            return text + "}";
        }
        return value.toString();
    }

    function quoted(text) as String {
        if (text.find("\"") == null && text.find("\\") == null && text.find("\n") == null &&
            text.find("\r") == null && text.find("\t") == null) {
            return "\"" + text + "\"";
        }
        var chars = text.toCharArray();
        var out = "\"";
        for (var i = 0; i < chars.size(); i++) {
            var c = chars[i];
            if (c == '"' || c == '\\') {
                out += "\\" + c.toString();
            } else if (c == '\n' || c == '\r' || c == '\t') {
                // Not \n: monkeydo turns that back into a line break.
                out += "\\u00" + c.toNumber().format("%02x");
            } else {
                out += c.toString();
            }
        }
        return out + "\"";
    }
}

class BenchRobot {
    const URL = "http://127.0.0.1:@PORT@/_bench/";
    const TICK_MS = 50;
    // Between two presses, so the screen the first one opened is there for the second.
    const PRESS_GAP_MS = 150;
    // Longer than NextSet's guards after a logged set or an opened screen (200 ms in this copy).
    const GUARD_MS = 250;
    const TIMED_HOLD_SEC = 2;
    const MAX_CRASHES = 20;

    private var _timer = null;
    private var _script = null;
    private var _fetchTries as Number = 0;
    private var _fetchDue = null;
    private var _launched as Boolean = false;
    private var _steps as Array = [] as Array;
    private var _index as Number = 0;
    private var _begun as Boolean = false;
    private var _since as Number = 0;
    private var _count as Number = 0;
    private var _pressAt as Number = 0;
    private var _view = null;
    private var _viewAt as Number = 0;
    private var _ticks as Number = 0;
    private var _beatAt as Number = 0;
    // "do": 0 to send, 1 sent, 2 done.
    private var _doState as Number = 0;
    private var _doDue as Number = 0;
    private var _doError = null;
    // "dump": also the last thing before @done and @fail.
    private var _end = null;
    private var _dumpPhase as Number = 0;
    private var _dumpRecord = null;
    private var _dumpExercise as Number = 0;
    private var _dumpSlot as Number = 0;
    private var _dumpItem as Number = 0;
    private var _failure = null;
    // Lifter steps: how far this one got, and whether "maybe" may skip it.
    private var _phase as Number = 0;
    private var _phaseAt as Number = 0;
    private var _maybe as Boolean = false;
    private var _queued as Number = 0;
    private var _queuedAt as Number = -1000;
    private var _correction = null;
    // Setting "liveSync" 2: the session as last looked at, to see what a phone change did to it.
    private var _receive as Boolean = false;
    private var _seen = null;
    private var _print = null;
    private var _keyAt as Number = 0;
    private var _repliesAt as Number = 0;
    // "agrees": when it last made the app look at Liftosaur.
    private var _lookedAt as Number = 0;
    // Liftosaur's entry id per session entryId, cached from "live" and bench.lifts.<session>.
    private var _liftsSession = null;
    private var _liftsStored as Number = -1;
    private var _lifts as Dictionary = {};

    // How far the script and the workout are.
    function progress() as String {
        var controller = getApp().controller();
        var done = controller.hasActiveSession() ? SessionLogic.totals(controller.session())["done"] : 0;
        return _index.toString() + ":" + done.toString();
    }

    function run() as Void {
        _timer = new Timer.Timer();
        _timer.start(method(:tick), TICK_MS, true);
        fetch();
    }

    // One thing per real callback, so each app step gets its own watchdog budget as in the app.
    function tick() as Void {
        var now = System.getTimer();
        _ticks++;
        if (now - _beatAt > 10000) {
            _beatAt = now;
            System.println("bench waiting");
        }
        var next = null;
        for (var i = 0; i < Bench.timers.size(); i++) {
            var timer = Bench.timers[i];
            if (timer.due - now <= 0 && (next == null || timer.due - next.due < 0)) {
                next = timer;
            }
        }
        if (next != null) {
            if (next.repeats) {
                next.due += next.period;
                if (next.due - now <= 0) {
                    next.due = now + next.period;
                }
            } else {
                Bench.timers.remove(next);
            }
            next.callback.invoke();
            Bench.sample("timer");
            // Right after the app's step, so that a crash "merged" falls between what it writes.
            look(true);
            return;
        }
        step(now);
    }

    function fetch() as Void {
        _fetchTries++;
        _fetchDue = null;
        Communications.makeWebRequest(URL + "script", null, {
                :method => Communications.HTTP_REQUEST_METHOD_GET,
                :responseType => Communications.HTTP_RESPONSE_CONTENT_TYPE_JSON
            }, method(:onScript));
    }

    function onScript(code as Number, data as Dictionary or String or Null) as Void {
        if (code == 200 && data instanceof Dictionary) {
            _script = data;
            return;
        }
        if (_fetchTries >= 10) {
            System.println("@fail " + Bench.json({"step" => 0, "why" => "no script: " + code.toString(),
                "view" => "Other"}));
            _timer.stop();
            return;
        }
        _fetchDue = System.getTimer() + 500;
    }

    private function launch() as Void {
        var run = _script["run"];
        _steps = _script["steps"];
        if (!Bench.quoted(run).equals(Bench.quoted(stored("bench.run", "")))) {
            Application.Storage.clearValues();
            Application.Storage.setValue("bench.run", run);
        }
        _index = stored("bench.step", 0);
        // The simulator does not reclaim the storage of an app that crashes: after about 30 crashes
        // without an exit every write fails with "File Not Found Error", however little is stored.
        // So now and then a normal exit, before NextSet has done anything.
        if (stored("bench.crashes", 0) >= MAX_CRASHES) {
            Application.Storage.deleteValue("bench.crashes");
            again();
            // NextSet's onStop says nothing before its launch.
            System.println("benchclosed");
            System.exit();
        }
        Bench.crash = stored("bench.crash", null);
        Bench.low = stored("bench.low", null);
        Bench.line("@launch", {"run" => run, "step" => _index,
            "freeKb" => System.getSystemStats().freeMemory / 1024});
        var prefs = {"saveGarminActivity" => false, "vibration" => true,
            "liftosaurKey" => _script["key"]};
        var more = _script["prefs"];
        if (more instanceof Dictionary) {
            var keys = more.keys();
            for (var i = 0; i < keys.size(); i++) {
                prefs[keys[i]] = more[keys[i]];
            }
        }
        _script = null;
        _receive = prefs["liveSync"] == 2;
        Prefs.useTestStore(prefs);
        _launched = true;
        // Home and Finishing both come with a delegate.
        var first = getApp().benchFirstView() as [Views, InputDelegates];
        WatchUi.switchToView(first[0], first[1], WatchUi.SLIDE_IMMEDIATE);
    }

    private function stored(key, fallback) {
        var value = Application.Storage.getValue(key);
        return value == null ? fallback : value;
    }

    private function step(now as Number) as Void {
        if (!_launched) {
            if (_script != null) {
                launch();
            } else if (_fetchDue != null && now - _fetchDue >= 0) {
                fetch();
            }
            return;
        }
        var current = WatchUi.getCurrentView() as Array;
        if (current[0] != _view) {
            _view = current[0];
            _viewAt = now;
        }
        if (_end != null) {
            dump();
            return;
        }
        look(true);
        if (_index >= _steps.size()) {
            var last = _steps.size() > 0 ? _steps[_steps.size() - 1][0] : "";
            _end = "@done";
            if (last.equals("dump")) {
                finish();
            }
            return;
        }
        var item = _steps[_index];
        if (!_begun) {
            _begun = true;
            _since = now;
            _count = 0;
            _doState = 0;
            _doDue = now;
            _doError = null;
            _phase = 0;
            _phaseAt = now;
            _correction = null;
            _queuedAt = -1000;
            _repliesAt = Bench.replies;
            _lookedAt = now;
            Bench.line("@step", {"i" => _index, "step" => item, "t" => now});
            return;
        }
        // A screen opened by the last press needs a moment.
        if (now - _pressAt < PRESS_GAP_MS) {
            return;
        }
        var name = item[0];
        if (name.equals("key")) {
            keyStep(item, current, now);
        } else if (name.equals("item")) {
            itemStep(item, current, now);
        } else if (name.equals("until")) {
            untilStep(item, now);
        } else if (name.equals("log")) {
            _leaveQuestion = false;
            _maybe = false;
            logStep(item[1], current, now);
        } else if (name.equals("lifter") || name.equals("maybe")) {
            _maybe = name.equals("maybe");
            lifterStep(item, current, now);
        } else if (name.equals("crash")) {
            unreached();
            Bench.crash = item.size() > 2 ? [item[1], item[2], 0, item.size() > 3 ? item[3] : null, item[2]] : null;
            Application.Storage.deleteValue("bench.death");
            advance();
        } else if (name.equals("wait")) {
            if (now - _since >= item[1]) {
                advance();
            }
        } else if (name.equals("do")) {
            doStep(item, current, now);
        } else if (name.equals("die")) {
            leave();
            // Uncaught: the app ends like after a crash, without onStop.
            throw new Lang.OperationNotAllowedException("bench die");
        } else if (name.equals("quit")) {
            leave();
            System.exit();
        } else if (name.equals("dump")) {
            _end = "step";
        } else {
            fail("unknown step " + name);
        }
    }

    private function advance() as Void {
        _index++;
        _begun = false;
    }

    // "die" and "quit": the next launch goes on with the next step, the crash asked for stays.
    private function leave() as Void {
        Application.Storage.setValue("bench.crash", Bench.crash);
        _index++;
        again();
        _index--;
    }

    // The next launch goes on with step _index.
    function again() as Void {
        Application.Storage.setValue("bench.step", _index);
        System.println("@again {}");
    }

    // seen: how many such points there were, to size the sweeps.
    private function unreached() as Void {
        var crash = Bench.crash;
        if (crash != null) {
            Bench.crash = null;
            Bench.line("@unreached", {"what" => crash[0], "n" => crash[1], "seen" => crash[2]});
        }
    }

    private function fail(why) as Void {
        _failure = {"step" => _index, "why" => why, "view" => viewName(_view)};
        _end = "@fail";
        _dumpPhase = 0;
    }

    private function finish() as Void {
        unreached();
        if (_end.equals("@fail")) {
            Bench.line("@fail", _failure);
        } else {
            System.println("@done {}");
        }
        // No System.exit(): after it the simulator does not start the next program. The next push
        // replaces the running app.
        _timer.stop();
    }

    private function viewName(view) as String {
        if (view instanceof HomeView) { return "Home"; }
        if (view instanceof StartingWorkoutView) { return "Starting"; }
        if (view instanceof OverviewView) { return "Overview"; }
        if (view instanceof ExerciseView) { return "Exercise"; }
        if (view instanceof SetEditView) { return "SetEdit"; }
        if (view instanceof NumberEditView) { return "NumberEdit"; }
        if (view instanceof QuestionView) { return "Question"; }
        if (view instanceof FinishChoiceView) { return "FinishChoice"; }
        if (view instanceof ConfirmView) { return "Confirm"; }
        if (view instanceof FinishingWorkoutView) { return "Finishing"; }
        if (view instanceof SummaryView) { return "Summary"; }
        if (view instanceof HistoryView) { return "History"; }
        if (view instanceof FeedbackView) { return "Feedback"; }
        if (view instanceof WatchUi.Menu2) { return "Menu"; }
        return "Other";
    }

    // Screens that ignore a START right after they opened: the lifter looks first.
    private function guarded(view, now as Number) as Boolean {
        return (view instanceof FinishChoiceView || view instanceof ConfirmView ||
            view instanceof QuestionView || view instanceof SetEditView) && now - _viewAt < GUARD_MS;
    }

    // hold: keep what the app prints during the press until Bench.release().
    private function press(key, current, now as Number, hold as Boolean) as Boolean {
        look(true);
        var done = pressKey(key, current, now, hold);
        // What the key changed is the lifter's.
        _keyAt = now;
        look(false);
        return done;
    }

    private function pressKey(key, current, now as Number, hold as Boolean) as Boolean {
        var view = current[0];
        var delegate = current.size() > 1 ? current[1] : null;
        if (delegate == null) {
            return false;
        }
        Bench.line("@press", {"key" => key, "view" => viewName(view), "t" => now});
        _pressAt = now;
        if (hold) {
            Bench.held = [];
        }
        if (view instanceof WatchUi.Menu2) {
            if (key.equals("back")) {
                delegate.onBack();
                return true;
            }
            return false;
        }
        if (!(delegate has :onStartKey)) {
            return false;
        }
        // KeyDelegate.onKey sets this on a real watch; the robot calls onXxxKey directly.
        getApp().keyAt = System.getTimer();
        if (key.equals("start")) {
            delegate.onStartKey();
            if (delegate has :onKeyReleased) {
                delegate.onKeyReleased(new BenchKeyEvent());
            }
        } else if (key.equals("back")) {
            delegate.onBackKey();
        } else if (key.equals("up")) {
            delegate.onUpKey();
        } else if (key.equals("down")) {
            delegate.onDownKey();
        } else if (key.equals("menu")) {
            delegate.onMenuKey();
        } else {
            return false;
        }
        Bench.sample("press " + key);
        return true;
    }

    private function keyStep(item, current, now as Number) as Void {
        if (item[1].equals("start") && guarded(current[0], now)) {
            return;
        }
        if (!press(item[1], current, now, false)) {
            fail("key " + item[1] + " not possible here");
            return;
        }
        _count++;
        if (_count >= (item.size() > 2 ? item[2] : 1)) {
            advance();
        }
    }

    private function itemStep(item, current, now as Number) as Void {
        var view = current[0];
        if (!(view instanceof WatchUi.Menu2)) {
            if (now - _since > 20000) {
                fail("no menu for item " + item[1]);
            }
            return;
        }
        var index = view.findItemById(item[1]);
        if (index < 0) {
            fail("no menu item " + item[1]);
            return;
        }
        Bench.line("@press", {"key" => "item " + item[1], "view" => "Menu", "t" => now});
        _pressAt = now;
        _keyAt = now;
        advance();
        current[1].onSelect(view.getItem(index));
        look(false);
    }

    // ["until", "set", exercise, slot, {done, phone, reps, weight}, limit]: a done set's values, an
    // open set's draft. ["until", "exercise", exercise, name, limit], ["until", "sets" or
    // "warmups", exercise, count, limit], ["until", "exercises", count, limit],
    // ["until", "shown", name, limit], ["until", "phone", text, limit], ["until", "reply", limit].
    private function watchShows(item) as Boolean {
        var what = item[1];
        if (what.equals("reply")) {
            return Bench.replies > _repliesAt;
        }
        var session = getApp().controller().session();
        if (session == null) {
            return false;
        }
        if (what.equals("exercises")) {
            return session["exercises"].size() == item[2];
        }
        if (what.equals("shown")) {
            if (!(_view instanceof ExerciseView)) {
                return false;
            }
            var shown = UiFormat.exercise(session, _view.entryId());
            return shown != null && item[2].equals(shown["name"]);
        }
        if (what.equals("phone")) {
            var id = "";
            if (_view instanceof ExerciseView) {
                id = _view.entryId();
            } else if (_view instanceof OverviewView) {
                var selected = _view.benchSelected();
                if (selected >= 0 && selected < session["exercises"].size()) {
                    id = session["exercises"][selected]["entryId"];
                }
            }
            return item[2].equals(getApp().phoneText(id));
        }
        if (item[2] >= session["exercises"].size()) {
            return false;
        }
        var exercise = session["exercises"][item[2]];
        if (what.equals("exercise")) {
            return item[3].equals(exercise["name"]);
        }
        if (!what.equals("set")) {
            var list = exercise[what.equals("sets") ? "slots" : "warmupSlots"];
            return (list == null ? 0 : list.size()) == item[3];
        }
        var slot = Model.slotAt(exercise, item[3]);
        if (slot == null) {
            return false;
        }
        var done = slot["completed"];
        var values = done == null ? slot["draft"] : done;
        var want = item[4];
        var keys = want.keys();
        for (var i = 0; i < keys.size(); i++) {
            var key = keys[i];
            var met = false;
            if (key.equals("done")) {
                met = (done != null) == want[key];
            } else if (key.equals("phone")) {
                met = (done != null && done["phone"] == true) == want[key];
            } else if (key.equals("weight")) {
                var shown = weight(exercise, values["load100"]);
                met = shown != null && want[key].equals(shown);
            } else {
                met = values[key] == want[key];
            }
            if (!met) {
                return false;
            }
        }
        return true;
    }

    private function untilStep(item, now as Number) as Void {
        var what = item[1];
        if (what.equals("set") || what.equals("exercise") || what.equals("sets") ||
            what.equals("warmups") || what.equals("reply") || what.equals("exercises") ||
            what.equals("shown") || what.equals("phone")) {
            var at = what.equals("set") ? 5 : (what.equals("reply") ? 2 :
                (what.equals("exercises") || what.equals("shown") || what.equals("phone") ? 3 : 4));
            if (watchShows(item)) {
                advance();
            } else if (now - _since > (item.size() > at ? item[at] : 45000)) {
                fail("timeout: until " + item.toString());
            }
            return;
        }
        // "idle" has no value: what follows is the time limit.
        var idle = what.equals("idle");
        var value = !idle && item.size() > 2 ? item[2] : null;
        var limit = idle ? 2 : 3;
        limit = item.size() > limit ? item[limit] : 20000;
        var met = false;
        if (what.equals("view")) {
            met = viewName(_view).equals(value);
        } else if (idle) {
            met = !getApp().benchBusy() && getApp().controller().liftosaurSync().benchIdle();
        } else if (what.equals("queue")) {
            if (_ticks % 10 == 0) {
                var ids = new Store().loadUploadQueue();
                met = ids != null && ids.size() == value;
            }
        } else if (what.equals("error")) {
            met = getApp().controller().errorCode() == value;
        } else if (what.equals("note")) {
            met = value.equals(getApp().controller().infoNotice());
        } else if (what.equals("rest")) {
            var session = getApp().controller().session();
            met = (session != null && session["rest"] != null) == value;
        } else {
            fail("unknown until " + what);
            return;
        }
        if (met) {
            advance();
        } else if (now - _since > limit) {
            fail("timeout: until " + what + " " + (value == null ? "" : value.toString()));
        }
    }

    // Liftosaur's entry id per session entryId: read from the stored live record and kept in bench
    // storage so history dumps still know it after the live record is gone. Never drops a seen id.
    private function liftsOf(sessionId as String?) as Dictionary {
        if (sessionId == null) {
            return {};
        }
        if (sessionId.equals(_liftsSession) && _liftsStored == Bench.storedCount) {
            return _lifts;
        }
        var key = "bench.lifts." + sessionId;
        var map = stored(key, {}) as Dictionary;
        var live = new Store().loadLive(sessionId);
        if (live != null && live["entries"] instanceof Dictionary) {
            var entries = live["entries"] as Dictionary;
            var keys = entries.keys();
            var changed = false;
            for (var i = 0; i < keys.size(); i++) {
                var id = keys[i];
                var row = entries[id];
                if (row instanceof Array && row.size() > 0 && row[0] instanceof String &&
                    !row[0].equals(map[id])) {
                    if (!changed) {
                        map = SessionLogic.copyDictionary(map);
                        changed = true;
                    }
                    map[id] = row[0];
                }
            }
            if (changed) {
                Application.Storage.setValue(key, map);
            }
        }
        _liftsSession = sessionId;
        _liftsStored = Bench.storedCount;
        _lifts = map;
        return map;
    }

    private function liftOf(sessionId as String?, entryId as String, exercise) {
        var lift = liftsOf(sessionId)[entryId];
        if (lift == null && _receive && exercise != null &&
            exercise["liftosaurEntryId"] instanceof String) {
            return exercise["liftosaurEntryId"];
        }
        return lift;
    }

    // What only a phone change or the lifter's own keys alter: names, sets, targets, values. Per
    // exercise and per set a text, and the sets' ids apart (a merge that only stamps them changes
    // nothing the lifter sees).
    private function fingerprint(session) as Array {
        var texts = {};
        var sids = {};
        var exercises = session["exercises"];
        for (var e = 0; e < exercises.size(); e++) {
            var exercise = exercises[e];
            var entry = exercise["entryId"];
            texts[entry] = [exercise["name"], exercise["loadType"], exercise["loadUnit"],
                exercise["superset"], e].toString();
            var targets = exercise["planTargets"];
            var warmups = exercise["warmupSlots"];
            var warmupCount = warmups == null ? 0 : warmups.size();
            for (var i = 0; i < warmupCount + exercise["slots"].size(); i++) {
                var number = i < warmupCount ? Model.WARMUP_BASE + i : i - warmupCount;
                var slot = Model.slotAt(exercise, number);
                var target = number < Model.WARMUP_BASE && targets != null && number < targets.size()
                    ? targets[number] : null;
                var key = entry + "|" + number.toString();
                texts[key] = [values(target), values(slot["draft"]), values(slot["completed"])].toString();
                if (slot["sid"] != null) {
                    sids[key] = slot["sid"];
                }
            }
        }
        return [session["id"], texts, sids];
    }

    private function values(set) {
        return set == null ? null : [set["load100"], set["reps"], set["durationSec"], set["rpe10"], set["phone"]];
    }

    private function same(left as Dictionary, right as Dictionary) as Boolean {
        if (left.size() != right.size()) {
            return false;
        }
        var keys = left.keys();
        for (var i = 0; i < keys.size(); i++) {
            if (!right.hasKey(keys[i]) || !left[keys[i]].equals(right[keys[i]])) {
                return false;
            }
        }
        return true;
    }

    // report: a change since the last look was not made by a key, so the phone's ("@phonechange").
    private function look(report as Boolean) as Void {
        if (!_launched) {
            return;
        }
        var session = getApp().controller().session();
        if (session == null) {
            _seen = null;
            _print = null;
            return;
        }
        liftsOf(session["id"] as String);
        if (!_receive) {
            return;
        }
        // The app replaces the session when it changes it. Now and then the content anyway.
        if (report && session == _seen && _ticks % 20 != 0) {
            return;
        }
        _seen = session;
        var before = _print;
        _print = fingerprint(session);
        var sids = _print[2];
        var stored = before == null || !before[0].equals(_print[0]) ? null : before;
        if (stored == null || !same(stored[2], sids)) {
            // A history record keeps no ids: kept for the dump.
            if (sids.size() > 0) {
                Application.Storage.setValue("bench.sids." + session["id"], sids);
            }
        }
        if (!report || stored == null) {
            return;
        }
        var keys = sids.keys();
        for (var i = 0; i < keys.size(); i++) {
            if (!stored[2].hasKey(keys[i])) {
                var at = keys[i].find("|");
                var entry = keys[i].substring(0, at) as String;
                var slot = keys[i].substring(at + 1, keys[i].length()).toNumber();
                var fields = {"session" => session["id"], "entry" => entry,
                    "slot" => slot, "warmup" => slot >= Model.WARMUP_BASE,
                    "sid" => sids[keys[i]]};
                var lift = liftOf(session["id"] as String, entry, UiFormat.exercise(session, entry));
                if (lift != null) {
                    fields["lift"] = lift;
                }
                Bench.line("@sid", fields);
            }
        }
        if (!same(stored[1], _print[1])) {
            var now = System.getTimer();
            var current = WatchUi.getCurrentView() as Array;
            Bench.line("@phonechange", {"session" => session["id"], "view" => viewName(current[0]),
                "sinceKey" => now - _keyAt, "timed" => session["timedRun"] != null, "t" => now});
            Bench.point("merged");
        }
    }

    // --- The lifter: finds its way from any screen, one press per tick. ---

    private function lifterStep(item, current, now as Number) as Void {
        var what = item[1];
        var view = current[0];
        var limit = what.equals("upload") || what.equals("sync") ? 90000 : 30000;
        if (now - _since > limit) {
            fail(what + ": not through after " + (limit / 1000).toString() + " s, error " +
                getApp().controller().errorCode().toString());
            return;
        }
        if (view instanceof StartingWorkoutView) {
            return;
        }
        if (view instanceof FinishingWorkoutView) {
            if (getApp().controller().errorMessage() != null) {
                press("start", current, now, false);
            }
            return;
        }
        if (what.equals("log")) {
            // "ask": the question the last set raises stays open.
            _leaveQuestion = item.size() > 3 && "ask".equals(item[3]);
            logStep(item[2], current, now);
        } else if (what.equals("sync")) {
            syncStep(current, now);
        } else if (what.equals("start")) {
            startStep(item.size() > 2 ? item[2] : null, current, now);
        } else if (what.equals("open")) {
            openStep(item[2], current, now);
        } else if (what.equals("add")) {
            addStep(current, now);
        } else if (what.equals("weight")) {
            weightStep(item[2], current, now);
        } else if (what.equals("correct")) {
            correctStep(item[2], item.size() > 3 ? item[3] : 0, current, now);
        } else if (what.equals("delete")) {
            deleteStep(current, now);
        } else if (what.equals("upload")) {
            uploadStep(current, now);
        } else if (what.equals("save") || what.equals("discard")) {
            endStep(what, current, now);
        } else {
            fail("unknown lifter step " + what);
        }
    }

    private function impossible(why) as Void {
        if (_maybe) {
            Bench.line("@skip", {"step" => _index, "why" => why});
            advance();
        } else {
            fail(why);
        }
    }

    private function phase(value as Number, now as Number) as Void {
        _phase = value;
        _phaseAt = now;
        _count = 0;
    }

    private function running() as Boolean {
        var controller = getApp().controller();
        return controller.hasActiveSession() || controller.hasPendingFinalization();
    }

    private function idle() as Boolean {
        return !getApp().benchBusy() && getApp().controller().liftosaurSync().benchIdle();
    }

    // One press, if the screen takes it now.
    private function tap(key, current, now as Number) as Void {
        if (!key.equals("start") || !guarded(current[0], now)) {
            press(key, current, now, false);
        }
    }

    // True on the Overview of the running workout, else one step towards it.
    private function toOverview(current, now as Number) as Boolean {
        var view = current[0];
        if (view instanceof OverviewView) {
            return true;
        }
        if (view instanceof HomeView || view instanceof QuestionView) {
            tap("start", current, now);
        } else if (view instanceof SummaryView) {
            goHome(now);
        } else {
            tap("back", current, now);
        }
        return false;
    }

    // True on Home with no workout running, else one step towards it.
    private function toHome(current, now as Number) as Boolean {
        var view = current[0];
        if (view instanceof HomeView) {
            return true;
        }
        if (view instanceof SummaryView) {
            goHome(now);
        } else {
            tap("back", current, now);
        }
        return false;
    }

    // Both keys of the summary leave the app. A lifter opens it again; the robot only shows Home,
    // which spares a restart.
    private function goHome(now as Number) as Void {
        _pressAt = now;
        Navigator.home();
    }

    // True on the set screen of the exercise that is open or selected.
    private function toExercise(current, now as Number) as Boolean {
        if (current[0] instanceof ExerciseView) {
            return true;
        }
        if (toOverview(current, now)) {
            tap("start", current, now);
        }
        return false;
    }

    private function select(current, id, now as Number) as Boolean {
        var view = current[0];
        var index = view.findItemById(id);
        if (index < 0) {
            return false;
        }
        Bench.line("@press", {"key" => "item " + id, "view" => "Menu", "t" => now});
        _pressAt = now;
        _keyAt = now;
        current[1].onSelect(view.getItem(index));
        look(false);
        return true;
    }

    // Home menu, then this item. True once it is chosen.
    private function homeItem(id, current, now as Number) as Boolean {
        if (current[0] instanceof WatchUi.Menu2) {
            if (select(current, id, now)) {
                return true;
            }
            tap("back", current, now);
        } else if (toHome(current, now)) {
            tap("menu", current, now);
        }
        return false;
    }

    private function syncStep(current, now as Number) as Void {
        if (_phase == 0) {
            if (getApp().controller().hasPendingFinalization()) {
                return;
            }
            if (getApp().controller().hasActiveSession()) {
                impossible("sync: a workout is open");
            } else if (homeItem("sync", current, now)) {
                phase(1, now);
            }
        } else if (idle()) {
            if (toHome(current, now)) {
                advance();
            }
        } else if (_maybe && now - _phaseAt > 15000) {
            // Without a connection it does not get through.
            impossible("sync: not through");
        }
    }

    private function startStep(day, current, now as Number) as Void {
        var controller = getApp().controller();
        if (controller.hasActiveSession()) {
            if (toOverview(current, now)) {
                advance();
            }
            return;
        }
        if (controller.hasPendingFinalization()) {
            return;
        }
        if (_phase == 1 && controller.errorCode() == Err.UPLOAD_QUEUE_FULL) {
            impossible("start: the upload queue is full");
            return;
        }
        if (!toHome(current, now)) {
            return;
        }
        var days = controller.routineDays();
        var wanted = null;
        for (var i = 0; i < days.size(); i++) {
            if (day == null ? Model.sameString(days[i]["id"], controller.nextRoutineId()) :
                days[i]["dayInWeek"] == day) {
                wanted = days[i]["id"];
            }
        }
        if (wanted == null) {
            if (idle()) {
                impossible("start: no such day");
            }
        } else if (!Model.sameString(current[0].selectedTemplateId(), wanted)) {
            tap("down", current, now);
        } else {
            tap("start", current, now);
            phase(1, now);
        }
    }

    private function openStep(number, current, now as Number) as Void {
        if (!getApp().controller().hasActiveSession()) {
            impossible("open: no workout");
            return;
        }
        var exercises = getApp().controller().session()["exercises"];
        if (number >= exercises.size()) {
            impossible("open: no such exercise");
            return;
        }
        if (current[0] instanceof ExerciseView &&
            current[0].entryId().equals(exercises[number]["entryId"])) {
            advance();
        } else if (toOverview(current, now)) {
            tap(current[0].benchSelected() == number ? "start" : "down", current, now);
        }
    }

    private function addStep(current, now as Number) as Void {
        var controller = getApp().controller();
        if (!controller.hasActiveSession()) {
            impossible("add: no workout");
        } else if (toOverview(current, now)) {
            var session = controller.session();
            var entryId = session["exercises"][current[0].benchSelected()]["entryId"];
            if (!SessionLogic.canAddSet(session, entryId)) {
                impossible("add: no more sets possible");
            } else {
                tap("menu", current, now);
                advance();
            }
        }
    }

    private function weightStep(steps, current, now as Number) as Void {
        var view = current[0];
        if (!getApp().controller().hasActiveSession()) {
            impossible("weight: no workout");
        } else if (_phase == 0) {
            if (!toExercise(current, now)) {
                return;
            }
            var exercise = UiFormat.exercise(getApp().controller().session(), view.entryId());
            if (SessionLogic.activeSlot(exercise) < 0 ||
                EditorLogic.holdUpAction(exercise["loadType"]).equals("none")) {
                impossible("weight: nothing to change here");
            } else {
                tap("menu", current, now);
                phase(1, now);
            }
        } else if (_phase == 1) {
            if (view instanceof SetEditView) {
                if (_count < steps.abs()) {
                    tap(steps > 0 ? "up" : "down", current, now);
                    _count++;
                } else if (!guarded(view, now)) {
                    tap("start", current, now);
                    phase(2, now);
                }
            } else if (view instanceof QuestionView) {
                tap("start", current, now);
            } else if (now - _phaseAt > 2000) {
                impossible("weight: hold UP opens nothing");
            }
        } else if (!(view instanceof SetEditView)) {
            advance();
        }
    }

    // True in the editor of the last logged set of the open or selected exercise.
    private function toLastSet(what, current, now as Number) as Boolean {
        var view = current[0];
        if (_phase == 0) {
            if (!toExercise(current, now)) {
                return false;
            }
            var exercise = UiFormat.exercise(getApp().controller().session(), view.entryId());
            if (SessionLogic.lastLoggedSlot(exercise) < 0) {
                impossible(what + ": no set of this exercise is logged");
            } else {
                tap("back", current, now);
                phase(1, now);
            }
            return false;
        }
        if (view instanceof SetEditView) {
            return true;
        }
        if (now - _phaseAt > 3000) {
            phase(0, now);
        }
        return false;
    }

    // Moves the selection of the editor. True when the row is selected.
    private function toRow(row as Number, current, now as Number) as Boolean {
        var selected = current[0].benchSelected();
        if (selected == row) {
            return true;
        }
        tap(selected < row ? "down" : "up", current, now);
        return false;
    }

    // Phases: 1 reps (or seconds), 2 weight, 3 save on Continue, 4 saved.
    private function correctStep(reps, weightSteps, current, now as Number) as Void {
        var view = current[0];
        if (!getApp().controller().hasActiveSession()) {
            impossible("correct: no workout");
        } else if (_phase == 4) {
            if (!(view instanceof SetEditView)) {
                advance();
            }
        } else if (toLastSet("correct", current, now)) {
            var rows = view.benchRows();
            if (_phase == 3) {
                if (toRow(0, current, now) && !guarded(view, now)) {
                    saveCorrection(current, now);
                }
                return;
            }
            var row = _phase == 1 ? (rows.indexOf("reps") >= 0 ? rows.indexOf("reps") :
                rows.indexOf("durationSec")) : rows.indexOf("load100");
            var steps = _phase == 1 ? reps : weightSteps;
            if (row < 0 || steps == 0) {
                phase(_phase + 1, now);
            } else if (view.mode() == EditorLogic.MODE_SELECT) {
                if (_count > 0) {
                    // The value is kept: back in the row list.
                    phase(_phase + 1, now);
                } else if (toRow(row, current, now) && !guarded(view, now)) {
                    tap("start", current, now);
                }
            } else if (_count < steps.abs()) {
                tap(steps > 0 ? "up" : "down", current, now);
                _count++;
            } else if (!guarded(view, now)) {
                tap("start", current, now);
            }
        }
    }

    private function saveCorrection(current, now as Number) as Void {
        var view = current[0];
        var entryId = view.benchEntry();
        var slot = view.benchSlot();
        var exercise = UiFormat.exercise(getApp().controller().session(), entryId);
        var actual = SessionLogic.copyDictionary(Model.slotAt(exercise, slot)["completed"]);
        var values = view.benchValues();
        var keys = values.keys();
        for (var i = 0; i < keys.size(); i++) {
            actual[keys[i]] = values[keys[i]];
        }
        var session = getApp().controller().session();
        var fields = fieldsOf(session, exercise, slot, actual, now);
        Bench.trying = SessionLogic.copyDictionary(fields);
        Bench.trying["what"] = "corrected";
        press("start", current, now, true);
        Bench.trying = null;
        var held = Bench.held;
        Bench.held = null;
        // Not by the screen: the editor is still the current one right after its popView.
        var done = Model.slotAt(UiFormat.exercise(getApp().controller().session(), entryId), slot)["completed"];
        var saved = done != null;
        for (var i = 0; saved && i < keys.size(); i++) {
            saved = done[keys[i]] == values[keys[i]];
        }
        if (saved) {
            Bench.line("@corrected", fields);
        }
        Bench.held = held;
        Bench.release();
        phase(4, now);
    }

    private function deleteStep(current, now as Number) as Void {
        var view = current[0];
        if (!getApp().controller().hasActiveSession()) {
            impossible("delete: no workout");
        } else if (_phase == 2) {
            if (!(view instanceof ConfirmView)) {
                advance();
            } else if (!guarded(view, now)) {
                if (view.selected == 0) {
                    tap("down", current, now);
                } else {
                    confirmDelete(current, now);
                }
            }
        } else if (toLastSet("delete", current, now)) {
            if (toRow(view.benchRows().size() - 1, current, now) && !guarded(view, now)) {
                _correction = [view.benchEntry(), view.benchSlot()];
                tap("start", current, now);
                phase(2, now);
            }
        }
    }

    private function confirmDelete(current, now as Number) as Void {
        var session = getApp().controller().session();
        var before = UiFormat.exercise(session, _correction[0]);
        var fields = {"session" => session["id"], "entry" => _correction[0],
            "sid" => Model.slotAt(before, _correction[1])["sid"],
            "slot" => _correction[1], "warmup" => _correction[1] >= Model.WARMUP_BASE, "t" => now};
        var lift = liftOf(session["id"] as String, _correction[0] as String, before);
        if (lift != null) {
            fields["lift"] = lift;
        }
        Bench.trying = SessionLogic.copyDictionary(fields);
        Bench.trying["what"] = "deleted";
        press("start", current, now, true);
        Bench.trying = null;
        var held = Bench.held;
        Bench.held = null;
        var exercise = UiFormat.exercise(getApp().controller().session(), _correction[0]);
        if (Model.slotAt(exercise, _correction[1])["completed"] == null) {
            Bench.line("@deleted", fields);
        }
        Bench.held = held;
        Bench.release();
    }

    private function uploadStep(current, now as Number) as Void {
        if (now - _queuedAt > 500) {
            _queuedAt = now;
            var ids = new Store().loadUploadQueue();
            _queued = ids == null ? -1 : ids.size();
        }
        if (_queued == 0) {
            if (idle()) {
                advance();
            }
            return;
        }
        if (getApp().controller().hasActiveSession()) {
            impossible("upload: a workout is open");
        } else if (getApp().controller().liftosaurSync().benchHeld()) {
            // Only the retry in the menu sends it again after a crash.
            if (idle() && homeItem("retry_upload", current, now)) {
                _queuedAt = -1000;
            }
        }
    }

    // Save or discard. "save" is done on the summary, both once no workout is left.
    private function endStep(what, current, now as Number) as Void {
        var view = current[0];
        var controller = getApp().controller();
        var save = what.equals("save");
        if (view instanceof SummaryView || !running()) {
            advance();
        } else if (controller.hasPendingFinalization()) {
            return;
        } else if (view instanceof FinishChoiceView) {
            if (save && SessionLogic.totals(controller.session())["done"] == 0) {
                impossible("save: no set is logged");
            } else if (view.selected != (save ? FinishLogic.SAVE : FinishLogic.DISCARD)) {
                tap("down", current, now);
            } else if (!guarded(view, now)) {
                tap("start", current, now);
                phase(1, now);
            }
        } else if (view instanceof ConfirmView && !save && _phase == 1) {
            if (view.selected == 0) {
                tap("down", current, now);
            } else if (!guarded(view, now)) {
                // Before the press: a crash inside it repeats a step that may find nothing left.
                Bench.line("@discarded", {"session" => controller.session()["id"], "t" => now});
                tap("start", current, now);
            }
        } else if (view instanceof OverviewView) {
            tap("back", current, now);
        } else {
            toOverview(current, now);
        }
    }

    private var _leaveQuestion as Boolean = false;

    // Logs sets as the lifter would; _count so far in this step.
    private function logStep(target, current, now as Number) as Void {
        var view = current[0];
        var all = target instanceof String;
        if (now - _since > 30000) {
            fail("log: no set logged for 30 s");
            return;
        }
        if (!getApp().controller().hasActiveSession()) {
            impossible("log: no workout");
            return;
        }
        var open = openExercise();
        if (view instanceof FinishChoiceView) {
            if (open < 0 || (!all && _count >= target)) {
                advance();
            } else if (_count == 0) {
                tap("back", current, now);
            } else {
                impossible("log: the workout ended after " + _count.toString() + " sets");
            }
        } else if (view instanceof QuestionView) {
            if (_leaveQuestion && _count >= target) {
                advance();
            } else {
                tap("start", current, now);
            }
        } else if (view instanceof SetEditView) {
            var rows = view.benchRows();
            var saveWithStart = !view.benchCorrecting() &&
                (view.mode() == EditorLogic.MODE_EDIT ||
                 EditorLogic.isContinueRow(rows, view.benchSelected()));
            tap(saveWithStart ? "start" : "back", current, now);
        } else if (view instanceof OverviewView || view instanceof ExerciseView) {
            if (!all && _count >= target) {
                advance();
            } else if (view instanceof OverviewView) {
                chooseExercise(current, now);
            } else if (SessionLogic.activeSlot(UiFormat.exercise(getApp().controller().session(),
                view.entryId())) < 0) {
                tap("back", current, now);
            } else {
                logSet(current, now);
            }
        } else {
            toOverview(current, now);
        }
    }

    // The first exercise with an open set, else -1.
    private function openExercise() as Number {
        var exercises = getApp().controller().session()["exercises"];
        for (var i = 0; i < exercises.size(); i++) {
            if (SessionLogic.activeSlot(exercises[i]) >= 0) {
                return i;
            }
        }
        return -1;
    }

    private function chooseExercise(current, now as Number) as Void {
        var exercises = getApp().controller().session()["exercises"];
        var selected = current[0].benchSelected();
        if (SessionLogic.activeSlot(exercises[selected]) >= 0) {
            press("start", current, now, false);
        } else if (openExercise() >= 0) {
            press("down", current, now, false);
        } else {
            // Everything is logged already.
            press("back", current, now, false);
        }
    }

    // What @logged and @corrected say about a set with these values.
    private function fieldsOf(session, exercise, slot, values, now as Number) {
        var timed = "timed".equals(exercise["loadType"]);
        var fields = {"session" => session["id"], "entry" => exercise["entryId"], "slot" => slot,
            "sid" => Model.slotAt(exercise, slot)["sid"], "warmup" => slot >= Model.WARMUP_BASE,
            "reps" => timed ? null : values["reps"],
            "repsLeft" => !timed && exercise["unilateral"] == true ? values["reps"] : null,
            "weight" => weight(exercise, values["load100"]),
            "sec" => timed ? values["durationSec"] : null,
            "secLeft" => timed ? values["durationLeftSec"] : null, "t" => now};
        var lift = liftOf(session["id"] as String, exercise["entryId"] as String, exercise);
        if (lift != null) {
            fields["lift"] = lift;
        }
        return fields;
    }

    private function logSet(current, now as Number) as Void {
        var saved = getApp().lastSetSavedAt;
        if (saved != null && now - saved < GUARD_MS) {
            return;
        }
        var controller = getApp().controller();
        var session = controller.session();
        var entryId = current[0].entryId();
        var exercise = UiFormat.exercise(session, entryId);
        var slot = SessionLogic.activeSlot(exercise);
        var draft = Model.slotAt(exercise, slot)["draft"];
        var values = {"reps" => draft["reps"], "load100" => draft["load100"],
            "durationLeftSec" => draft["leftSec"]};
        if ("timed".equals(exercise["loadType"])) {
            var run = session["timedRun"];
            if (run != null && entryId.equals(run["entryId"]) && run["slot"] == slot) {
                var seconds = controller.timedElapsed(Toybox.Time.now().value());
                if (seconds < TIMED_HOLD_SEC) {
                    return;
                }
                values["durationSec"] = seconds;
            } else {
                values["durationSec"] = draft["durationSec"];
            }
        }
        var logged = fieldsOf(session, exercise, slot, values, now);
        // Before the press: a crash inside it must not lose which day this was.
        remember(session);
        Bench.trying = SessionLogic.copyDictionary(logged);
        Bench.trying["what"] = "logged";
        press("start", current, now, true);
        Bench.trying = null;
        var after = controller.session();
        exercise = after == null ? null : UiFormat.exercise(after, entryId);
        var done = exercise == null ? null : Model.slotAt(exercise, slot);
        if (done != null && done["completed"] != null) {
            var held = Bench.held;
            Bench.held = null;
            Bench.line("@logged", logged);
            Bench.held = held;
            _count++;
            _since = now;
        }
        Bench.release();
    }

    // A history record does not say which day it was: kept for the dump.
    private function remember(session) as Void {
        var key = "bench.s." + session["id"];
        if (Application.Storage.getValue(key) == null) {
            Application.Storage.setValue(key,
                [session["programId"], session["week"], session["dayInWeek"]]);
        }
    }

    private function weight(exercise, load100) {
        var type = exercise["loadType"];
        if (load100 == null || !("weight".equals(type) || "assistance".equals(type))) {
            return null;
        }
        return UploadLogic.weightString(load100, exercise["loadUnit"]);
    }

    // "agrees": the server compares both sides and asks again until the watch has taken over what
    // the phone did. Opening the Overview makes the app look at once.
    private function doStep(item, current, now as Number) as Void {
        var agrees = item[1].equals("agrees");
        if (agrees && _doState != 2) {
            if (!getApp().controller().hasActiveSession()) {
                advance();
                return;
            }
            if (now - _lookedAt > 12000) {
                _lookedAt = now;
                tap(current[0] instanceof OverviewView ? "start" : "back", current, now);
                return;
            }
        }
        if (_doState == 2) {
            if (_doError == null) {
                advance();
            } else {
                fail("do: " + _doError);
            }
            return;
        }
        if (now - _since > (agrees ? 60000 : 20000)) {
            fail("do: no reply");
            return;
        }
        if (_doState == 1 || now - _doDue < 0) {
            return;
        }
        _doState = 1;
        var action = item.slice(1, null);
        if ((action[0].equals("shows") && action.size() == 1) || agrees) {
            action.add(loggedSets());
        }
        if (agrees && now - _since > 45000) {
            action.add("last");
        }
        Communications.makeWebRequest(URL + "do",
            {"run" => stored("bench.run", ""), "step" => _index, "do" => action}, {
                :method => Communications.HTTP_REQUEST_METHOD_POST,
                :headers => {"Content-Type" => Communications.REQUEST_CONTENT_TYPE_JSON},
                :responseType => Communications.HTTP_RESPONSE_CONTENT_TYPE_JSON
            }, method(:onDo));
    }

    // For "shows": what the open workout in Liftosaur has to have by now.
    private function loggedSets() as Dictionary {
        var session = getApp().controller().session();
        var exercises = session == null ? [] : session["exercises"];
        var all = [];
        var counts = [];
        var ids = [];
        var hasIds = false;
        for (var e = 0; e < exercises.size(); e++) {
            var exercise = exercises[e];
            var warmups = exercise["warmupSlots"];
            var warmupCount = warmups == null ? 0 : warmups.size();
            var sets = [];
            for (var i = 0; i < warmupCount + exercise["slots"].size(); i++) {
                var number = i < warmupCount ? Model.WARMUP_BASE + i : i - warmupCount;
                var done = Model.slotAt(exercise, number)["completed"];
                if (done != null) {
                    var rpe = done["rpe10"];
                    sets.add([number, "timed".equals(exercise["loadType"]) ? null : done["reps"],
                        weight(exercise, done["load100"]), rpe == null ? null : rpe / 10.0]);
                }
            }
            all.add(sets);
            counts.add([warmupCount, exercise["slots"].size()]);
            var lift = liftOf(session["id"] as String, exercise["entryId"] as String, exercise);
            ids.add(lift);
            if (lift != null) {
                hasIds = true;
            }
        }
        var result = {"day" => session == null ? null : session["dayInWeek"], "sets" => all, "counts" => counts};
        if (hasIds) {
            result["ids"] = ids;
        }
        return result;
    }

    function onDo(code as Number, data as Dictionary or String or Null) as Void {
        if (code == 200 && data instanceof Dictionary && data["again"] != null) {
            _doState = 0;
            _doDue = System.getTimer() + 1000;
        } else if (code == 200 && data instanceof Dictionary) {
            _doState = 2;
            _doError = data["ok"] == true ? null : data.toString();
        } else {
            // Also -1003: the app cancels all requests when it gives up on one of its own.
            _doState = 0;
            _doDue = System.getTimer() + 300;
        }
    }

    // Session by session and set by set, one line per tick. Reads through its own Store.
    private function dump() as Void {
        if (_dumpRecord != null) {
            dumpSet();
            return;
        }
        var controller = getApp().controller();
        if (_dumpPhase == 0) {
            _dumpPhase = 1;
            _dumpItem = 0;
            if (controller.hasActiveSession() || controller.hasPendingFinalization()) {
                dumpSession(controller.session(), "active");
            }
        } else if (_dumpPhase <= 4) {
            var domain = "history" + (_dumpPhase - 1).toString();
            _dumpPhase++;
            var record = new Store().loadPair(domain);
            if (record != null) {
                dumpSession(record, "history");
            }
        } else if (_dumpPhase == 5) {
            var store = new Store();
            var ids = store.loadUploadQueue();
            if (ids != null && _dumpItem < ids.size()) {
                var job = store.peekUpload(ids[_dumpItem]);
                Bench.line("@queue", {"id" => ids[_dumpItem],
                    "state" => job == null ? null : job["state"],
                    "error" => job == null ? null : job["lastError"]});
                _dumpItem++;
            } else {
                _dumpPhase = 6;
            }
        } else {
            if (Bench.low != null) {
                Bench.line("@low", {"kb" => Bench.low[0], "at" => Bench.low[1]});
            }
            Bench.line("@state", {"view" => viewName(_view), "error" => controller.errorCode(),
                "notice" => controller.infoNotice(), "sync" => Application.Storage.getValue("diag.sync"),
                "freeKb" => System.getSystemStats().freeMemory / 1024});
            _dumpPhase = 0;
            if (_end.equals("step")) {
                _end = null;
                advance();
            } else {
                finish();
            }
        }
    }

    private function dumpSession(session, where) as Void {
        var day = stored("bench.s." + session["id"],
            [session["programId"], session["week"], session["dayInWeek"]]);
        Bench.line("@session", {"where" => where, "id" => session["id"],
            "programId" => day[0], "week" => day[1], "day" => day[2],
            "startTime" => session["startedAt"],
            "endTime" => session["endedAt"],
            "outcome" => "history".equals(where) ? session["status"] : null});
        _dumpRecord = session;
        _dumpExercise = 0;
        _dumpSlot = 0;
    }

    private function dumpSet() as Void {
        var exercises = _dumpRecord["exercises"];
        while (_dumpExercise < exercises.size()) {
            var exercise = exercises[_dumpExercise];
            var warmups = exercise["warmupSlots"];
            var warmupCount = warmups == null ? 0 : warmups.size();
            if (_dumpSlot >= warmupCount + exercise["slots"].size()) {
                _dumpExercise++;
                _dumpSlot = 0;
                continue;
            }
            var warmup = _dumpSlot < warmupCount;
            var number = warmup ? Model.WARMUP_BASE + _dumpSlot : _dumpSlot - warmupCount;
            var done = Model.slotAt(exercise, number)["completed"];
            var load = done == null ? null : done["load100"];
            var rpe = done == null ? null : done["rpe10"];
            var timed = "timed".equals(exercise["loadType"]);
            var oneSided = !timed && exercise["unilateral"] == true;
            var sid = Model.slotAt(exercise, number)["sid"];
            if (sid == null) {
                var sids = stored("bench.sids." + _dumpRecord["id"], {});
                sid = sids[exercise["entryId"] + "|" + number.toString()];
            }
            var fields = {"session" => _dumpRecord["id"], "entry" => exercise["entryId"], "sid" => sid,
                "name" => exercise["name"], "slot" => number, "warmup" => warmup,
                "done" => done != null,
                "reps" => done == null ? null : done["reps"],
                "repsLeft" => done != null && oneSided ? done["reps"] : null,
                "weight" => weight(exercise, load),
                "rpe" => rpe == null ? null : rpe / 10.0,
                "sec" => done == null ? null : done["durationSec"],
                "secLeft" => done == null ? null : done["durationLeftSec"]};
            var lift = liftOf(_dumpRecord["id"] as String, exercise["entryId"] as String, exercise);
            if (lift != null) {
                fields["lift"] = lift;
            }
            Bench.line("@set", fields);
            _dumpSlot++;
            return;
        }
        _dumpRecord = null;
    }
}
