import Toybox.Application;
import Toybox.Attention;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Math;
import Toybox.StringUtil;
import Toybox.System;
import Toybox.Timer;
import Toybox.WatchUi;

class ProbeView extends WatchUi.View {
    private var _probe as Probe;
    public function initialize(probe as Probe) { View.initialize(); _probe = probe; }
    public function onUpdate(dc as Graphics.Dc) as Void {
        if (WATCH) { _probe.draw(dc); }
    }
}

// Watch mode: UP/DOWN page, START runs again, BACK leaves. Keys only, so that a touch loses nothing.
class ProbeKeys extends WatchUi.InputDelegate {
    private var _probe as Probe;
    public function initialize(probe as Probe) { InputDelegate.initialize(); _probe = probe; }
    public function onKey(event as WatchUi.KeyEvent) as Boolean { return _probe.key(event.getKey()); }
}

const VERSION = 1;
// Watch mode (scripts/watch-probe.sh): no counting loop; times the measured steps on a real watch.
// probe.py sets WATCH and fills NAMES from the comments above the cases.
const WATCH = false;
const NAMES = {} as Dictionary<Number, String>;
const ROUNDS = 3;
const ROWS = 4;

// Built into a throwaway copy of the app by scripts/watchdog.sh; never part of a release.
// Watchdog budget per step, with worst-case data. Each measurement: setup codes, each in a callback
// of its own, then the measured code followed by a counting loop.
// Exact: the loop runs until the watchdog trips. The last number printed is what was left of the
// budget. The app then dies; the next launch goes on.
// Quick (SPARE > 0): the loop uses SPARE percent of the budget. When the app survives that, the step
// is below the limit and the next measurement follows in the same run. When it dies, the next
// launch measures this step again, exactly and in a fresh app.
class Probe {
    private var _timer as Timer.Timer;
    private var _m as Number = 0;
    private var _q as Array? = null;
    private var _c as SessionController? = null;
    private var _reply as Dictionary? = null;
    private var _routine as Dictionary? = null;
    private var _d as Number = 1;
    private var _set as Number = 0;
    private var _warmup as Number = 0;
    private var _items as Array = [];
    private var _live as Dictionary? = null;
    private var _keys as Array = [];
    private var _sent as Dictionary = {};
    private var _looks as Array = [];
    private var _cache as Dictionary? = null;
    // reply() without the "loading" blocks.
    private var _light as Boolean = false;
    private var _session as Dictionary? = null;
    // The measurements to run (probe.py fills it in); empty = all.
    private const ONLY = [] as Array<Number>;
    // Percent of the budget to use up after a step (probe.py fills it in); 0 = measure exactly.
    private const SPARE = 0;
    private var _spare as Number = 0;
    private const EX = 10;
    private const SETS = 4;
    private const WU = 2;

    // Watch mode. Job 0 and 1 are the seeds, then LIST once per round. Not in it: 41-43 (push views)
    // and 44 (close, which registers a background reminder).
    private const LIST = [2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22,
        23, 24, 25, 26, 27, 28, 29, 30, 31, 32, 33, 34, 35, 36, 37, 38, 39, 40, 45,
        46, 47, 48, 49, 50, 51, 52, 53, 54, 55, 59, 60, 61, 62, 63, 64, 65] as Array<Number>;
    private var _k as Number = 0;
    private var _running as Boolean = false;
    private var _page as Number = 0;
    private var _memory as String = "";

    public function initialize() { _timer = new Timer.Timer(); }

    public function views() as [WatchUi.Views] or [WatchUi.Views, WatchUi.InputDelegates] {
        if (WATCH) { return [new ProbeView(self), new ProbeKeys(self)]; }
        return [new ProbeView(self)];
    }

    // [setup..., measured]. The comment above a case is its name in the report. 0 and 1 store the
    // data once: days of 60 sets (warmups included), 32 cached exercises, four finished workouts.
    private function plan(m as Number) as Array? {
        var start = ["noactive", "ctl", "days", "start", "start", "start", "start"] as Array;
        var lost = ["noactive", "ctl", "days", "droplast", "start", "start", "start", "start", "start",
            "start", "start", "start"] as Array;
        var full = ["noactive", "ctl", "days", "start", "start", "start", "start", "start", "start"] as Array;
        for (var i = 0; i < EX * SETS; i++) { full.add("log"); }
        for (var i = 0; i < EX * WU; i++) { full.add("logwarmup"); }
        var end = ["fullactive", "ctl", "finish", "fin", "fin", "fin", "fin", "fin"] as Array;
        var endLost = ["fullactive", "ctl", "droplast", "finish", "fin", "fin", "fin", "fin", "fin",
            "fin", "fin"] as Array;
        switch (m) {
            // 0 = seed: eight days, config, last weights
            case 0:
                var seed = [] as Array;
                for (var d = 0; d < 8; d++) { seed.addAll(["reply", "check", "project", "save"]); }
                seed.addAll(["config", "cache", "nothing"]);
                return seed;
            // 1 = seed: four finished workouts, uploads
            case 1:
                full.addAll(["keepactive", "finish", "fin", "fin", "fin", "fin", "fin", "fin", "fin", "fin",
                    "copies", "nothing"]);
                return full;
            // 2 = sync: check a day reply
            case 2: return ["reply", "check"];
            // 3 = sync: convert it
            case 3: return ["reply", "project"];
            // 4 = sync: validate and save it
            case 4: return ["reply", "project", "save9"];
            // 5 = sync: switch to the new routines
            case 5: return ["noactive", "ctl", "pivot"];
            // 6 = launch: day list of eight days
            case 6: return ["noactive", "ctl", "days"];
            // 7 = launch: nothing pending
            case 7: return ["noactive", "launch"];
            // 8 = launch: three uploads waiting
            case 8: return ["noactive", "uploads3", "launch"];
            // 9 = launch: upload step after it
            case 9: return ["noactive", "uploads3", "launch", "async"];
            // 10 = launch: during a full workout
            case 10: return ["fullactive", "launch"];
            // 11 = launch: full workout and three uploads
            case 11: return ["fullactive", "uploads3", "launch"];
            // 12 = launch: upload step after that
            case 12: return ["fullactive", "uploads3", "launch", "async"];
            // 13 = START: load the routine
            case 13: return start.slice(0, 4);
            // 14 = START: read the last weights
            case 14: return start.slice(0, 5);
            // 15 = START: make the session
            case 15: return start.slice(0, 6);
            // 16 = START: save it
            case 16: return start.slice(0, 7);
            // 17 = START, last weights lost: load the routine
            case 17: return lost.slice(0, 5);
            // 18 = START, last weights lost: rebuild step
            case 18: return lost.slice(0, 7);
            // 19 = START, last weights lost: make the session
            case 19: return lost.slice(0, 11);
            // 20 = START, last weights lost: save it
            case 20: return lost;
            // 21 = workout: log the first set
            case 21: return full.slice(0, 10);
            // 22 = workout: log the last set
            case 22: return ["fullactive", "ctl", "undo", "log40"];
            // 23 = save: finish
            case 23: return end.slice(0, 3);
            // 24 = save: step 1
            case 24: return end.slice(0, 4);
            // 25 = save: step 2
            case 25: return end.slice(0, 5);
            // 26 = save: step 3
            case 26: return end.slice(0, 6);
            // 27 = save: step 4
            case 27: return end.slice(0, 7);
            // 28 = save: step 5
            case 28: return end;
            // 29 = save, last weights lost: read step
            case 29: return endLost.slice(0, 7);
            // 30 = save, last weights lost: rebuild step
            case 30: return endLost.slice(0, 8);
            // 31 = save, last weights lost: merge step
            case 31: return endLost;
            // 32 = upload: check the preview reply
            case 32: return upload(0);
            // 33 = upload: map the preview
            case 33: return upload(1);
            // 34 = upload: check the start reply
            case 34: return upload(2);
            // 35 = upload: map the start
            case 35: return upload(3);
            // 36 = upload: save after the sets reply
            case 36: return upload(4);
            // 37 = upload: finish reply
            case 37: return upload(5);
            // 38 = history: list of four workouts
            case 38: return ["noactive", "ctl", "history"];
            // 39 = history: open one
            case 39: return ["noactive", "ctl", "history", "detail"];
            // 40 = history: upload states
            case 40: return ["noactive", "uploads3", "ctl", "statuses"];
            // 41 = menu: routine list
            case 41: return ["noactive", "ctl", "days", "menuroutines"];
            // 42 = menu: one day
            case 42: return ["noactive", "ctl", "days", "menuday"];
            // 43 = menu: one exercise
            case 43: return ["noactive", "ctl", "days", "menuexercise"];
            // 44 = close: four uploads waiting, three stuck
            case 44: return ["noactive", "uploads4", "ctl", "close"];
            // 45 = upload: check the history reply
            case 45: return ["noactive", "oneupload", "ctl", "pump", "reply1", "answer", "map", "replypast", "answer"];
            // 46 = live: check the start reply
            case 46: return live(1);
            // 47 = live: map the start reply
            case 47: return live(2);
            // 48 = live: find the sets to send
            case 48: return live(3);
            // 49 = live: build the body
            case 49: return live(4);
            // 50 = live: confirm after the sets reply
            case 50: return live(5);
            // 51 = live: mark deletions at Save
            case 51: return live(6);
            // 52 = live upload: read the record
            case 52: return liveUpload(1);
            // 53 = live upload: read the job
            case 53: return liveUpload(2);
            // 54 = live upload: map the start
            case 54: return liveUpload(3);
            // 55 = live upload: save and send
            case 55: return liveUpload(4);
            // 59 = live: reduce a reply of 12 exercises and 60 sets
            case 59: return liveMerge(1);
            // 60 = live: reduce a part of its looks
            case 60: return liveMerge(2);
            // 61 = live: merge a part of them
            case 61: return liveMerge(3);
            // 62 = live: remove exercises from 12 exercises and 60 sets
            case 62: return ["noactive", "liveday", "livestart", "liverecorded",
                "liveremoveprep", "liveremove"];
            // 63 = live: add one exercise of 10 sets to 11 exercises
            case 63: return ["noactive", "liveday", "livestart", "liverecorded",
                "liveaddprep", "liveadd"];
            // 64 = live: reorder 12 exercises and 60 sets
            case 64: return ["noactive", "liveday", "livestart", "liverecorded",
                "liveorderprep", "liveorder"];
            // 65 = live: rekey 12 exercises and 60 sets
            case 65: return ["noactive", "liveday", "livestart", "liverecorded",
                "liverekeyprep", "liverekey"];
            // 56 = phone finished: read the history
            case 56: return phoneUpload(["replyfound", "answer", "map"]);
            // 57 = phone finished: compare and done
            case 57: return phoneUpload(["replyfound", "answer", "map", "map"]);
            // 58 = upload: join the phone's workout
            case 58: return phoneUpload(["nopast", "reply409", "reply1", "answer", "map"]);
        }
        return null;
    }

    // A full workout that was never sent, so every set is to go. n = steps of the link.
    private function live(n as Number) as Array {
        var q = ["fullactive", "ctl", "lightreply"] as Array;
        var steps = ["livecheck", "liveopen", "livepending", "livebody", "liveconfirm", "livesave"];
        for (var i = 0; i < n; i++) { q.add(steps[i]); }
        return q;
    }

    // A day of 12 exercises and 60 sets, every set logged and confirmed, and a reply in which
    // the phone changed every one of them. n: 1 = reduce, 2 = the first part of the looks, 3 =
    // merge one part.
    private function liveMerge(n as Number) as Array {
        var q = ["noactive", "liveday", "livestart", "liverecorded", "liveother",
            "livereduce"] as Array;
        if (n > 1) { q.add("livepart"); }
        if (n > 2) { q.add("livemerge"); }
        return q;
    }

    // light: without the blocks nothing but the typed weight is read from, for the setup steps.
    private function wideDay(light as Boolean) as Dictionary {
        var list = [] as Array;
        for (var i = 0; i < 12; i++) {
            var rows = [] as Array;
            var wu = [] as Array;
            for (var k = 0; k < 5; k++) {
                var set = Seed.apiSet("set-" + i + "x" + k, k);
                if (light) { Catalog.dropUnused(set); }
                set["isWarmup"] = k > 2;
                if (k > 2) { wu.add(set); } else { rows.add(set); }
            }
            list.add({"entryId" => "entry" + i, "exerciseId" => "exercise_barbell_" + i,
                "equipment" => "barbell", "name" => "Bent Over Barbell Row Wide " + i,
                "superset" => null, "warmupSets" => wu, "sets" => rows});
        }
        var day = {"data" => {"workout" => {"programId" => "x0001xxx",
            "dayName" => "Week 12 - Upper Body Strength 1",
            "dayData" => {"day" => 1, "week" => 1, "dayInWeek" => 1},
            "startTime" => 1790752141000l}}};
        var workout = (day["data"] as Dictionary)["workout"] as Dictionary;
        workout["entries"] = list;
        return day;
    }

    // The upload of that workout's job with its record; n = map steps after the start reply.
    private function liveUpload(n as Number) as Array {
        var q = ["noactive", "oneupload", "lightreply", "liverecord", "ctl", "pump", "lightreply", "answer",
            "map", "nopast", "lightreply", "answer"] as Array;
        for (var i = 0; i < n; i++) { q.add("map"); }
        return q;
    }

    // The upload of a linked job up to its history request, then the steps given.
    private function phoneUpload(steps as Array) as Array {
        var q = ["noactive", "oneupload", "linkjob", "ctl", "pump", "lightreply", "answer", "map"] as Array;
        q.addAll(steps);
        return q;
    }

    // The upload of one job: preview reply (web), its step, start reply, its step, sets reply with
    // its step, finish reply. "nopast" answers the history check in between, unmeasured.
    // n = how many of the stages after the preview reply are part of the measurement.
    private function upload(n as Number) as Array {
        var q = ["noactive", "oneupload", "ctl", "pump", "reply1", "answer"] as Array;
        var more = [["map"], ["nopast", "reply1", "answer"], ["map"], ["replydone", "answer", "map"],
            ["answer"]] as Array;
        for (var i = 0; i < n; i++) { q.addAll(more[i] as Array); }
        return q;
    }

    public function start() as Void {
        if (WATCH) {
            startWatch();
            return;
        }
        if (Application.Storage.getValue("probe.v") != VERSION) { Application.Storage.clearValues(); }
        Application.Storage.setValue("probe.v", VERSION);
        var at = Application.Storage.getValue("probe.m");
        if (at instanceof Number && (at as Number) == 0) {
            // Measurement 0 ends with a step that does nothing: what it left is the whole budget.
            Application.Storage.setValue("probe.base", Application.Storage.getValue("probe.left"));
        }
        // Set while a quick measurement runs: the last launch died in it.
        var open = Application.Storage.getValue("probe.open");
        Application.Storage.deleteValue("probe.open");
        if (open instanceof Number) {
            begin(open as Number);
        } else {
            var base = Application.Storage.getValue("probe.base");
            _spare = base instanceof Number ? (base as Number) * SPARE / 100 : 0;
            begin(at instanceof Number ? (at as Number) + 1 : 0);
        }
        _timer.start(method(:step), 50, true);
    }

    private function begin(m as Number) as Void {
        while (ONLY.size() > 0 && plan(m) != null && ONLY.indexOf(m) < 0) { m++; }
        reset(m);
        System.println("free " + System.getSystemStats().freeMemory / 1024 + " KB");
        if (_spare > 0 && _q != null) { Application.Storage.setValue("probe.open", m); }
    }

    private function reset(m as Number) as Void {
        _m = m;
        _q = plan(m);
        // As in a new launch: nothing of the measurement before stays in memory.
        if (_c != null) { (_c as SessionController).liftosaurSync().probeRelease(); }
        _c = null;
        getApp().probeController(null);
        _reply = null;
        _routine = null;
        _items = [];
        _live = null;
        _keys = [];
        _sent = {};
        _looks = [];
        _cache = null;
        _session = null;
        _d = 1;
        _set = 0;
        _warmup = 0;
        _started = 0;
    }

    public function step() as Void {
        if (_q == null) {
            _timer.stop();
            System.println("ALL DONE");
            return;
        }
        var q = _q as Array;
        if (q.size() == 0) {
            Application.Storage.deleteValue("probe.open");
            begin(_m + 1);
            return;
        }
        var code = q[0] as String;
        _q = q.slice(1, null);
        if (q.size() > 1) {
            // Written first: a setup step that dies is not tried again.
            Application.Storage.setValue("probe.m", _m);
            System.println("# " + _m + " " + code);
            System.println("  " + run(code));
            return;
        }
        Application.Storage.setValue("probe.m", _m);
        System.println("## " + _m + " " + code);
        var text = run(code);
        System.println("ok " + text);
        burn(_spare);
        System.println("fits " + _m);
    }

    private function jobs() as Number { return 2 + LIST.size() * ROUNDS; }

    private function job(k as Number) as Number { return k < 2 ? k : LIST[(k - 2) % LIST.size()]; }

    // [failure or null, lowest free KB, ms of each round]
    private function result(m as Number) as Array? { return Application.Storage.getValue("w.r" + m) as Array?; }

    private function startWatch() as Void {
        if (Application.Storage.getValue("probe.v") != VERSION) { clear(); }
        var stats = System.getSystemStats();
        _memory = stats.freeMemory / 1024 + "/" + stats.totalMemory / 1024 + " KB";
        var next = Application.Storage.getValue("w.next");
        var k = next instanceof Number ? next as Number : 0;
        // Only a crash leaves it: an orderly exit deletes it (stop).
        var open = Application.Storage.getValue("w.open");
        if (open instanceof Array) {
            var m = (open as Array)[0] as Number;
            var r = result(m);
            if (r == null) { r = [null, 9999]; }
            r[0] = "CRASHED in " + (open as Array)[1];
            Application.Storage.setValue("w.r" + m, r);
            Application.Storage.deleteValue("w.open");
            // Without the seeds nothing can be measured.
            k = k < 2 ? jobs() : k + 1;
            Application.Storage.setValue("w.next", k);
        } else if (k < 2) {
            // Left during the seeds: they start over.
            clear();
            k = 0;
        }
        if (k >= jobs()) {
            report();
        } else {
            measure(k);
        }
    }

    private function clear() as Void {
        Application.Storage.clearValues();
        Application.Storage.setValue("probe.v", VERSION);
    }

    private function measure(k as Number) as Void {
        beginJob(k);
        _running = true;
        _timer.start(method(:watchStep), 50, true);
    }

    private function beginJob(k as Number) as Void {
        // A step that crashed once is not tried again.
        while (k >= 2 && k < jobs()) {
            var r = result(job(k));
            if (r == null || r[0] == null || (r[0] as String).find("CRASHED") == null) { break; }
            k++;
        }
        // No tick of the workout before, and no trace that would hold back the next launch step.
        getApp().stopTimer();
        Breadcrumb.leave();
        Breadcrumb.clearLast();
        reset(job(k));
        if (k >= jobs()) { _q = null; }
        _k = k;
        Application.Storage.setValue("w.next", k);
        try {
            if (Attention has :backlight) { Attention.backlight(true); }
        } catch (error) {
            // AMOLED watches refuse after a while: the screen goes dark, the run goes on.
        }
        WatchUi.requestUpdate();
    }

    public function watchStep() as Void {
        if (_q == null) {
            _timer.stop();
            _running = false;
            report();
            return;
        }
        var q = _q as Array;
        if (q.size() == 0) {
            Application.Storage.deleteValue("w.open");
            beginJob(_k + 1);
            return;
        }
        var code = q[0] as String;
        _q = q.slice(1, null);
        Application.Storage.setValue("w.open", [_m, code]);
        if (q.size() > 1 || _k < 2) {
            run(code);
            return;
        }
        var from = System.getTimer();
        var text = run(code);
        var ms = System.getTimer() - from;
        var free = System.getSystemStats().freeMemory / 1024;
        var r = result(_m);
        if (r == null) { r = [null, free]; }
        if (!text.equals(EXPECTED[_m])) {
            r[0] = "FAILED: " + text;
            System.println(_m + " " + r[0]);
        }
        if (free < (r[1] as Number)) { r[1] = free; }
        r.add(ms);
        Application.Storage.setValue("w.r" + _m, r);
    }

    // What the measured step returns when it did its work; anything else is a failure.
    private const EXPECTED = {
        2 => "true", 3 => "sync-1-d1", 4 => "true", 5 => "true null", 6 => "8",
        7 => "8 days, false null", 8 => "8 days, false null", 9 => "upload_preview null",
        10 => "8 days, true null", 11 => "8 days, true null", 12 => "upload_preview null",
        13 => "prepare true null", 14 => "cache read", 15 => "reserve true", 16 => "commit true",
        17 => "prepare true null", 18 => "cache read", 19 => "reserve true", 20 => "commit true",
        21 => "true", 22 => "true", 23 => "true true",
        24 => "advanced false null pending true", 25 => "advanced false null pending true",
        26 => "advanced false null pending true", 27 => "advanced false null pending true",
        28 => "advanced true null pending false", 29 => "advanced false null pending true",
        30 => "advanced false null pending true", 31 => "advanced false null pending true",
        32 => "upload_preview -> null null", 33 => "upload_history null",
        34 => "upload_start -> null null", 35 => "upload_sets null", 36 => "upload_finish null",
        37 => "upload_finish -> sync_next null", 38 => "4", 39 => "true", 40 => "3 false",
        45 => "upload_history -> upload_start null", 46 => "true", 47 => "60 sets", 48 => "60 to send",
        49 => "30 rows", 50 => "confirmed", 51 => "marked", 52 => "null null", 53 => "null null",
        54 => "null null", 55 => "upload_sets null", 56 => "null null", 57 => "sync_next null",
        58 => "upload_start null", 59 => "12 looks", 60 => "reduced 3",
        61 => "5 laps false", 62 => "6 ex 48 laps", 63 => "12 ex 14 laps",
        64 => "12 changed", 65 => "12 entries 60 sets"
    } as Dictionary<Number, String>;

    // From onStop: leaving is not a crash.
    public function stop() as Void {
        if (WATCH && _running) { Application.Storage.deleteValue("w.open"); }
    }

    public function key(key as WatchUi.Key) as Boolean {
        if (key != WatchUi.KEY_UP && key != WatchUi.KEY_DOWN && key != WatchUi.KEY_ENTER) { return false; }
        if (_running) { return true; }
        if (key == WatchUi.KEY_ENTER) {
            clear();
            _page = 0;
            measure(0);
        } else {
            var pages = 1 + (LIST.size() + ROWS - 1) / ROWS;
            _page = (_page + (key == WatchUi.KEY_DOWN ? 1 : pages - 1)) % pages;
            WatchUi.requestUpdate();
        }
        return true;
    }

    private function name(m as Number) as String {
        var text = NAMES[m];
        return text == null ? "step " + m : text as String;
    }

    // [min, median, max] of a result, or null without a time.
    private function times(r as Array?) as Array<Number>? {
        if (r == null || r.size() < 3) { return null; }
        var all = r.slice(2, null) as Array<Number>;
        for (var i = 1; i < all.size(); i++) {
            for (var j = i; j > 0 && all[j - 1] > all[j]; j--) {
                var swap = all[j];
                all[j] = all[j - 1];
                all[j - 1] = swap;
            }
        }
        return [all[0], all[all.size() / 2], all[all.size() - 1]];
    }

    private var _summary as Array = [];

    // The summary page, and the same results as lines for a log file on the watch.
    private function report() as Void {
        var slow = 0;
        var slowName = "";
        var low = 9999;
        var failed = 0;
        var firstFailed = "";
        var firmware = System.getDeviceSettings().firmwareVersion;
        var version = firmware[0] + "." + firmware[1].format("%02d");
        System.println("PROBE fw " + version + " free/total " + _memory + " (step|min|median|max ms|free KB|failure)");
        var all = [0, 1] as Array<Number>;
        all.addAll(LIST);
        for (var i = 0; i < all.size(); i++) {
            var m = all[i];
            var r = result(m);
            var t = times(r);
            var failure = r == null ? (m < 2 ? null : "not run") : r[0];
            if (failure != null) {
                failed++;
                if (firstFailed.equals("")) { firstFailed = m < 2 ? "seed " + failure : name(m); }
            }
            if (t != null && t[1] >= slow) { slow = t[1]; slowName = name(m); }
            if (r != null && (r[1] as Number) < low) { low = r[1] as Number; }
            if (m >= 2) {
                System.println(m + " " + name(m) + "|" + (t == null ? "-|-|-" : t[0] + "|" + t[1] + "|" + t[2]) +
                    "|" + (t == null ? "-" : r[1]) + "|" + (failure == null ? "" : failure));
            }
        }
        _summary = [["slowest " + slow + " ms", false], [slowName, false], ["lowest free " + low + " KB", false],
            [failed + " failed", failed > 0], [firstFailed, true], ["FW " + version + " · " + _memory, false]];
        System.println("PROBE DONE");
        WatchUi.requestUpdate();
    }

    public function draw(dc as Graphics.Dc) as Void {
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_BLACK);
        dc.clear();
        var h = dc.getFontHeight(Graphics.FONT_XTINY);
        var lines = [] as Array;
        if (_running) {
            var total = LIST.size() * ROUNDS;
            lines = [["Measuring", false], [_k < 2 ? "preparing data" : name(_m), false],
                [(_k < 2 ? 0 : _k - 1) + "/" + total, false]];
        } else if (_page == 0) {
            lines = _summary;
        } else {
            for (var i = (_page - 1) * ROWS; i < _page * ROWS && i < LIST.size(); i++) {
                var r = result(LIST[i]);
                var t = times(r);
                var bad = r == null || r[0] != null;
                var value = r == null ? "not run" : (bad ? ((r[0] as String).find("CRASHED") == null ? "FAILED" : "CRASHED") :
                    (t as Array<Number>)[1] + " ms · " + r[1] + " KB");
                lines.add([name(LIST[i]), bad]);
                lines.add([value, bad]);
            }
        }
        var y = (dc.getHeight() - lines.size() * h) / 2;
        for (var i = 0; i < lines.size(); i++) {
            var line = lines[i] as Array;
            var text = line[0] as String;
            // The width of the round screen at the far edge of this line.
            var r = dc.getWidth() / 2;
            var top = (y + i * h - r).abs();
            var bottom = (y + (i + 1) * h - r).abs();
            var edge = top > bottom ? top : bottom;
            var width = 2 * Math.sqrt(r * r - edge * edge).toNumber() - 8;
            var font = dc.getTextWidthInPixels(text, Graphics.FONT_XTINY) > width ? UiFormat.captionFont() :
                Graphics.FONT_XTINY;
            // Result pages: the value under its name is gray.
            var color = line[1] == true ? Graphics.COLOR_RED :
                (!_running && _page > 0 && i % 2 == 0 ? Graphics.COLOR_LT_GRAY : Graphics.COLOR_WHITE);
            dc.setColor(color, Graphics.COLOR_TRANSPARENT);
            dc.drawText(r, y + i * h, font, text, Graphics.TEXT_JUSTIFY_CENTER);
        }
    }

    // Uses up the budget: this many rounds, or all that is left (0).
    private function burn(rounds as Number) as Void {
        var n = 0;
        while (rounds == 0 || n < rounds) {
            for (var i = 0; i < 50; i++) { n++; }
            System.println("left " + n);
            Application.Storage.setValue("probe.left", n);
        }
    }

    private function reply(day as Number) as Dictionary {
        var list = [] as Array;
        for (var i = 0; i < EX; i++) {
            var rows = [] as Array;
            for (var s = 0; s < SETS; s++) { rows.add(probeSet("set-h" + i + "x" + s, s)); }
            var wu = [] as Array;
            for (var w = 0; w < WU; w++) { wu.add(probeSet("set-w" + i + "x" + w, w)); }
            list.add({"entryId" => "entry" + i, "exerciseId" => "exercise_barbell_" + i,
                "equipment" => "barbell", "name" => "Bent Over Barbell Row Wide " + i,
                "superset" => null, "warmupSets" => wu, "sets" => rows});
        }
        return {"data" => {"workout" => {"programId" => "x0001xxx", "programName" => "Test Program",
            "dayName" => "Week 12 - Upper Body Strength " + day,
            "dayData" => {"day" => day, "week" => 1, "dayInWeek" => day},
            "startTime" => 1790752141000l, "entries" => list}}};
    }

    private function probeSet(id as String, index as Number) as Dictionary {
        var set = Seed.apiSet(id, index);
        if (_light) { Catalog.dropUnused(set); }
        return set;
    }

    private function drop(domain as String) as Void {
        Application.Storage.deleteValue(domain + ".a");
        Application.Storage.deleteValue(domain + ".b");
    }

    // Newest generation of a stored pair, as is.
    // One generation in memory at a time: a full workout twice does not fit on a fr255s.
    private function raw(domain as String) as Dictionary? {
        var a = Application.Storage.getValue(domain + ".a") as Dictionary?;
        var rev = a == null ? -1 : a["rev"] as Number;
        a = null;
        var b = Application.Storage.getValue(domain + ".b") as Dictionary?;
        if (b != null && (b["rev"] as Number) >= rev) {
            return b;
        }
        b = null;
        return Application.Storage.getValue(domain + ".a") as Dictionary?;
    }

    private function put(domain as String, record as Dictionary?) as Void {
        // Both generations, as after normal use.
        Application.Storage.setValue(domain + ".a", record);
        var both = record as Dictionary;
        both["rev"] = (both["rev"] as Number) + 1;
        Application.Storage.setValue(domain + ".b", record);
    }

    private function restoreLast() as Void {
        var last = Application.Storage.getValue("probe.last");
        if (last instanceof Dictionary) { put("last", last as Dictionary); }
    }

    private function dayIds() as Array {
        var ids = [] as Array;
        for (var d = 1; d <= 8; d++) { ids.add(Catalog.routineId(1, d)); }
        return ids;
    }

    private function isMergeStep(code as String) as Boolean {
        return ["liveday", "livestart", "liverecorded", "liveother", "livereduce", "livepart",
            "livemerge", "liveremoveprep", "liveremove", "liveaddprep", "liveadd",
            "liveorderprep", "liveorder", "liverekeyprep", "liverekey"].indexOf(code) >= 0;
    }

    // Apart from run: its locals would deepen the stack of every other step.
    private function mergeStep(code as String) as String {
        if (code.equals("liveday")) {
            _reply = wideDay(true);
            _routine = Catalog.projectChecked(_reply, 1, 1);
            _reply = null;
            return _routine == null ? "none " + Catalog.lastProblem : "projected";
        }
        if (code.equals("livestart")) { return liveStart(); }
        if (code.equals("liverecorded")) { return liveRecorded(); }
        if (code.equals("liveother")) { return liveOther(); }
        if (code.equals("livereduce")) {
            _looks = LiveMerge.reduce(_reply, _live as Dictionary, _session) as Array;
            return _looks.size() + " looks";
        }
        if (code.equals("livepart")) {
            LiveMerge.reducePart(_reply as Dictionary, _looks, 0, LiveMerge.REDUCE_PART);
            return "reduced " + (_looks[0] as Array)[2].size();
        }
        if (code.equals("livemerge")) {
            var result = LiveMerge.merge(_session as Dictionary, _live as Dictionary,
                _looks.slice(0, LiveMerge.PART), {}, 1790752400, null) as Dictionary;
            return (result["laps"] as Array).size() + " laps " + result["notShown"];
        }
        if (code.equals("liveremoveprep")) { return liveRemovePrep(); }
        if (code.equals("liveremove")) {
            var result = LiveMerge.remove(_session as Dictionary, _live as Dictionary,
                _looks, {}, 1790752400) as Dictionary;
            return ((result["session"] as Dictionary)["exercises"] as Array).size() + " ex " +
                (result["laps"] as Array).size() + " laps";
        }
        if (code.equals("liveaddprep")) { return liveAddPrep(); }
        if (code.equals("liveadd")) {
            var result = LiveMerge.add(_session as Dictionary, _live as Dictionary,
                _looks[0] as Array, {}, 1790752400, _cache, null) as Dictionary;
            return ((result["session"] as Dictionary)["exercises"] as Array).size() + " ex " +
                (result["laps"] as Array).size() + " laps";
        }
        if (code.equals("liveorderprep")) { return liveOrderPrep(); }
        if (code.equals("liveorder")) {
            var result = LiveMerge.reorder(_session as Dictionary, _live as Dictionary,
                _looks) as Dictionary;
            return (result["changed"] as Array).size() + " changed";
        }
        if (code.equals("liverekeyprep")) { return liveRekeyPrep(); }
        if (code.equals("liverekey")) {
            var fresh = LiveLogic.rekey(_session as Dictionary, _live as Dictionary);
            return (fresh["entries"] as Dictionary).size() + " entries " +
                (fresh["sets"] as Dictionary).size() + " sets";
        }
        return "";
    }

    private function liveStart() as String {
        var session = Catalog.createSession((_routine as Dictionary)["id"] as String,
            "session-1", 1, 1790752141, null,
            {"routines" => [_routine]}) as Dictionary;
        _routine = null;
        var exercises = session["exercises"] as Array;
        var count = 0;
        for (var e = 0; e < exercises.size(); e++) {
            var lists = [exercises[e]["slots"], exercises[e]["warmupSlots"]];
            for (var l = 0; l < 2; l++) {
                var slots = lists[l] as Array;
                for (var i = 0; i < slots.size(); i++) {
                    count++;
                    slots[i]["completed"] = {"slot" => l * Model.WARMUP_BASE + i,
                        "sequence" => count, "completedAt" => 1790752200,
                        "updatedAt" => 1790752200, "load100" => 6000, "reps" => 10,
                        "durationSec" => null};
                }
            }
        }
        session["nextSetSequence"] = count + 1;
        _session = session;
        return count + " sets";
    }

    private function liveRecorded() as String {
        var session = _session as Dictionary;
        var record = LiveLogic.open(session, wideDay(true), Liftosaur.LIVE_OPEN) as Dictionary;
        var texts = {};
        var keys = (record["sets"] as Dictionary).keys();
        for (var i = 0; i < keys.size(); i++) { texts[keys[i]] = "10|6000|||"; }
        _live = LiveLogic.confirm(record, texts);
        return keys.size() + " sets";
    }

    private function liveOther() as String {
        // Without the "loading" blocks: with them the probe itself runs out of memory on the
        // FR255s, and reducing them costs no bytecodes.
        var other = wideDay(true);
        var list = ((other["data"] as Dictionary)["workout"] as Dictionary)["entries"] as Array;
        for (var i = 0; i < list.size(); i++) {
            var rows = [] as Array;
            rows.addAll(list[i]["sets"] as Array);
            rows.addAll(list[i]["warmupSets"] as Array);
            for (var s = 0; s < rows.size(); s++) {
                rows[s]["completed"] = {"reps" => 9, "weight" => "62.5kg", "rpe" => 8.5};
            }
        }
        _reply = other;
        return "";
    }

    private function liveRemovePrep() as String {
        var session = _session as Dictionary;
        var exercises = session["exercises"] as Array;
        var sets = (_live as Dictionary)["sets"] as Dictionary;
        for (var e = 0; e < exercises.size(); e++) {
            var ex = exercises[e] as Dictionary;
            var id = ex["entryId"] as String;
            var slots = ex["slots"] as Array;
            var warmups = ex["warmupSlots"] as Array;
            for (var s = 0; s < slots.size(); s++) {
                var slot = slots[s] as Dictionary;
                slot["sid"] = (sets[LiveLogic.slotKey(id, s)] as Array)[0];
                if (e % 2 == 0 || s > 0) {
                    var done = slot["completed"] as Dictionary;
                    done["phone"] = true;
                }
            }
            for (var w = 0; w < warmups.size(); w++) {
                var slot = warmups[w] as Dictionary;
                slot["sid"] = (sets[LiveLogic.slotKey(id, Model.WARMUP_BASE + w)] as Array)[0];
                if (e % 2 == 1 && w > 0) {
                    var done = slot["completed"] as Dictionary;
                    done["phone"] = true;
                }
            }
        }
        session["rest"] = {"id" => 1, "entryId" => "e1", "slot" => 0, "state" => "running",
            "durationSec" => 90, "startedAt" => 1790752200, "endsAt" => 1790752290};
        session["lastCompleted"] = {"entryId" => "e1", "slot" => 0, "sequence" => 1};
        _looks = [];
        return "12 missing";
    }

    private function liveAddPrep() as String {
        var session = _session as Dictionary;
        var exercises = session["exercises"] as Array;
        var removedId = (exercises[11] as Dictionary)["entryId"] as String;
        session["exercises"] = exercises.slice(0, 11);
        var live = _live as Dictionary;
        (live["entries"] as Dictionary).remove(removedId);
        var sets = live["sets"] as Dictionary;
        var dropKeys = LiveLogic.entryKeys(sets, removedId);
        for (var k = 0; k < dropKeys.size(); k++) {
            sets.remove(dropKeys[k]);
        }
        // One unknown exercise with 10 working sets + 4 warmups, all already ticked on phone.
        var rows = [] as Array;
        for (var s = 0; s < 10; s++) {
            var row = Seed.apiSet("add-w-" + s, s);
            Catalog.dropUnused(row);
            row["completed"] = {"reps" => 10, "weight" => "60kg", "rpe" => 8.5};
            rows.add(row);
        }
        var wu = [] as Array;
        for (var w = 0; w < 4; w++) {
            var row = Seed.apiSet("add-u-" + w, w);
            Catalog.dropUnused(row);
            row["isWarmup"] = true;
            row["completed"] = {"reps" => 5, "weight" => "30kg", "rpe" => null};
            wu.add(row);
        }
        var added = {"entryId" => "entry-add", "exerciseId" => "exercise_barbell_add",
            "equipment" => "barbell", "name" => "Added Barbell Row",
            "superset" => null, "warmupSets" => wu, "sets" => rows};
        var rep = {"data" => {"workout" => {"programId" => "x0001xxx",
            "dayName" => "Week 12 - Upper Body Strength 1",
            "dayData" => {"day" => 1, "week" => 1, "dayInWeek" => 1},
            "startTime" => 1790752141000l, "entries" => [added]}}};
        _looks = LiveMerge.reduce(rep, live, _session) as Array;
        LiveMerge.reducePart(rep, _looks, 0, LiveMerge.REDUCE_PART);
        _cache = new Store().loadPair("last");
        return "ready";
    }

    private function liveOrderPrep() as String {
        var exercises = (_session as Dictionary)["exercises"] as Array;
        var list = [] as Array;
        for (var i = exercises.size() - 1; i >= 0; i--) {
            var id = (exercises[i] as Dictionary)["entryId"] as String;
            list.add([id, {"superset" => i % 2 == 0 ? "A" : "B"}, [], []]);
        }
        _looks = list;
        return "12 reversed";
    }

    private function liveRekeyPrep() as String {
        var session = _session as Dictionary;
        var exercises = session["exercises"] as Array;
        var sets = (_live as Dictionary)["sets"] as Dictionary;
        for (var e = 0; e < exercises.size(); e++) {
            var ex = exercises[e] as Dictionary;
            var id = ex["entryId"] as String;
            var slots = ex["slots"] as Array;
            var warmups = ex["warmupSlots"] as Array;
            for (var s = 0; s < slots.size(); s++) {
                var slot = slots[s] as Dictionary;
                slot["sid"] = (sets[LiveLogic.slotKey(id, s)] as Array)[0];
            }
            for (var w = 0; w < warmups.size(); w++) {
                var slot = warmups[w] as Dictionary;
                slot["sid"] = (sets[LiveLogic.slotKey(id, Model.WARMUP_BASE + w)] as Array)[0];
            }
            // Reverse working slots so every known exercise moves every slot key.
            ex["slots"] = [slots[2], slots[1], slots[0]];
        }
        // Drop e12 and append a new e13 with sids (crash between session and record writes).
        var added = SessionLogic.copyDictionary(exercises[11] as Dictionary);
        added["entryId"] = "e13";
        added["liftosaurEntryId"] = "entry13";
        var newSlots = [] as Array;
        var oldSlots = added["slots"] as Array;
        for (var s = 0; s < oldSlots.size(); s++) {
            var copy = SessionLogic.copyDictionary(oldSlots[s] as Dictionary);
            copy["sid"] = "new-" + s;
            copy["completed"] = null;
            newSlots.add(copy);
        }
        added["slots"] = newSlots;
        var newWu = [] as Array;
        var oldWu = added["warmupSlots"] as Array;
        for (var w = 0; w < oldWu.size(); w++) {
            var copy = SessionLogic.copyDictionary(oldWu[w] as Dictionary);
            copy["sid"] = "new-w-" + w;
            copy["completed"] = null;
            newWu.add(copy);
        }
        added["warmupSlots"] = newWu;
        var next = exercises.slice(0, 11);
        next.add(added);
        session["exercises"] = next;
        return "12 shuffled";
    }

    private function run(code as String) as String {
        if (code.equals("nothing")) { return ""; }
        if (code.equals("noactive")) {
            drop("active");
            drop("uploadq");
            drop("rsync");
            Application.Storage.deleteValue("hook.due");
            restoreLast();
            return "";
        }
        if (code.equals("reply")) { _reply = reply(_d); return ""; }
        if (code.equals("reply1")) { _reply = reply(1); return ""; }
        // For the live steps: the 60 KB floor drops a reply with the "loading" blocks of this size
        // on a FR255s, and reading them costs no bytecodes.
        if (code.equals("lightreply")) {
            _light = true;
            _reply = reply(1);
            _light = false;
            return "";
        }
        if (code.equals("replydone")) {
            // The answer to /workout/sets: every set comes back with its completed values.
            var whole = reply(1);
            var done = ((whole["data"] as Dictionary)["workout"] as Dictionary)["entries"] as Array;
            for (var i = 0; i < done.size(); i++) {
                var entry = done[i] as Dictionary;
                var rows = [] as Array;
                rows.addAll(entry["sets"] as Array);
                rows.addAll(entry["warmupSets"] as Array);
                for (var s = 0; s < rows.size(); s++) {
                    var row = rows[s] as Dictionary;
                    row["completed"] = {"reps" => 10, "repsLeft" => null, "weight" => "60kg",
                        "rpe" => null, "setTimer" => null, "setTimerLeft" => null};
                }
            }
            _reply = whole;
            return "";
        }
        if (code.equals("check")) { return Catalog.checkReply(_reply).toString(); }
        if (code.equals("liverecord")) {
            // Of the full workout, as the record of the queued job; nothing was sent.
            var full = (Application.Storage.getValue("probe.active") as Dictionary)["payload"] as Dictionary;
            var record = LiveLogic.open(full, _reply, Liftosaur.LIVE_OPEN) as Dictionary;
            record["id"] = "session-1";
            _reply = null;
            new Store().saveLive(record);
            return "";
        }
        if (code.equals("project")) {
            _routine = Catalog.projectChecked(_reply, 1, _d);
            _reply = null;
            return _routine == null ? "none " + Catalog.lastProblem : (_routine as Dictionary)["id"] as String;
        }
        if (code.equals("save") || code.equals("save9")) {
            var r = _routine as Dictionary;
            var ok = Catalog.validRoutine(r);
            ok = new Store().commitPairChecked("routine." + (code.equals("save9") ? "tmp" : r["id"] as String), r) && ok;
            if (code.equals("save9")) { drop("routine.tmp"); }
            _d++;
            return ok.toString();
        }
        if (code.equals("config")) {
            return new Store().commitPair("config", {"schemaVersion" => 4, "nextSessionSeq" => 7,
                "settings" => {"defaultRestSec" => 90, "vibrationEnabled" => true}, "incrementOverrides" => {},
                "routineIds" => dayIds(), "routineSyncSeq" => 1, "programId" => "x0001xxx", "programName" => "P",
                "nextRoutineId" => dayIds()[0]}).toString();
        }
        if (code.equals("cache")) {
            // 32 other exercises with six sets each: the largest cache the app keeps.
            var all = {};
            for (var i = 0; i < 32; i++) {
                var sets = [] as Array;
                for (var s = 0; s < 6; s++) { sets.add([s, 6000, 10, null]); }
                var id = "lift-old-exercise-number-" + i;
                all[id] = {"exerciseId" => id, "loadType" => "weight", "unit" => "kg", "sourceSessionId" => "session-1",
                    "sourceSessionSeq" => 1, "sourceEndedAt" => 1790000000, "completionKind" => "full", "sets" => sets};
            }
            put("last", {"v" => 1, "rev" => 1, "payload" => all});
            return "32";
        }
        if (code.equals("keepactive")) {
            var active = raw("active") as Dictionary;
            Application.Storage.setValue("probe.active", active);
            return "kept";
        }
        if (code.equals("fullactive")) {
            put("active", Application.Storage.getValue("probe.active") as Dictionary);
            drop("uploadq");
            restoreLast();
            return "";
        }
        if (code.equals("copies")) {
            var h = raw("history0") as Dictionary;
            var hp = h["payload"] as Dictionary;
            for (var i = 0; i < 4; i++) {
                hp["id"] = "session-" + (i + 1);
                hp["sessionSeq"] = i + 1;
                put("history" + i, h);
            }
            var job = raw("upload.session-7") as Dictionary;
            var jp = job["payload"] as Dictionary;
            for (var i = 1; i < 4; i++) {
                jp["sessionId"] = "session-" + i;
                put("upload.session-" + i, job);
            }
            Application.Storage.setValue("probe.job", job);
            // Restored before every measurement: some steps change it or delete it.
            Application.Storage.setValue("probe.last", raw("last"));
            return "copied";
        }
        if (code.equals("oneupload") || code.equals("uploads3")) {
            // Fresh jobs: earlier measurements finished some.
            var fresh = Application.Storage.getValue("probe.job") as Dictionary;
            for (var i = 1; i < 4; i++) {
                var payload = fresh["payload"] as Dictionary;
                payload["sessionId"] = "session-" + i;
                put("upload.session-" + i, fresh);
            }
            put("uploadq", {"v" => 1, "rev" => 1, "payload" => {"ids" => code.equals("oneupload") ? ["session-1"] :
                ["session-1", "session-2", "session-3"]}});
            return "";
        }
        if (code.equals("uploads4")) {
            // The worst case of closing: every job is read, only the last one still waits.
            var fresh = Application.Storage.getValue("probe.job") as Dictionary;
            for (var i = 1; i <= 4; i++) {
                var payload = fresh["payload"] as Dictionary;
                payload["sessionId"] = "session-" + i;
                payload["lastError"] = i < 4 ? "program_changed" : null;
                put("upload.session-" + i, fresh);
            }
            put("uploadq", {"v" => 1, "rev" => 1, "payload" => {"ids" =>
                ["session-1", "session-2", "session-3", "session-4"]}});
            return "";
        }
        if (code.equals("linkjob")) {
            var job = raw("upload.session-1") as Dictionary;
            var payload = job["payload"] as Dictionary;
            payload["linked"] = true;
            put("upload.session-1", job);
            return "";
        }
        if (code.equals("replyfound")) {
            // The record of that workout: every exercise with a set less, each set in its own group.
            var job = (raw("upload.session-1") as Dictionary)["payload"] as Dictionary;
            var lines = "2026-09-30 / program: \"P\" / dayName: \"D\" / week: 1 / dayInWeek: 1 / exercises: {";
            for (var i = 0; i < EX; i++) {
                lines += "\n  Bent Over Barbell Row Wide " + i + " / ";
                for (var s = 1; s < SETS; s++) { lines += (s > 1 ? ", " : "") + "1x" + (10 + s) + " 60kg @8"; }
                lines += " / warmup: 1x5 20kg, 1x3 40kg / target: 5x10 60kg 120s";
            }
            _reply = {"data" => {"records" => [{"id" => job["startTime"], "text" => lines + "\n}"}]}};
            return "";
        }
        if (code.equals("close")) {
            getApp().probeClose();
            return "reminder " + (Application.Storage.getValue("remind.until") != null);
        }
        if (code.equals("launch")) {
            // What getInitialView does before its view, with the controller made here.
            controllerFor();
            var c0 = _c as SessionController;
            getApp().launch();
            return c0.routineDays().size() + " days, " + (c0.session() != null) + " " + c0.errorMessage();
        }
        if (code.equals("ctl")) { controllerFor(); return "error " + (_c as SessionController).errorMessage(); }
        var c = _c as SessionController;
        if (code.equals("days")) { return c.routineDays().size().toString(); }
        if (code.equals("start")) { return startStep(c); }
        if (code.equals("undo")) {
            var last = (c.session()["exercises"] as Array)[EX - 1] as Dictionary;
            return c.undoSet(last["entryId"] as String, SETS - 1).toString();
        }
        if (code.equals("log") || code.equals("log40")) {
            var ex = c.session()["exercises"] as Array;
            var n = code.equals("log40") ? EX * SETS - 1 : _set;
            _set++;
            return c.completeDraft((ex[n / SETS] as Dictionary)["entryId"] as String, n % SETS, 1790752200 + n * 60).toString();
        }
        if (code.equals("logwarmup")) {
            var all = c.session()["exercises"] as Array;
            var w = _warmup;
            _warmup++;
            return c.completeDraft((all[w / WU] as Dictionary)["entryId"] as String,
                Model.WARMUP_BASE + w % WU, 1790755000 + w).toString();
        }
        if (code.equals("finish")) { return c.finish("completed", 1790756000).toString() + " " + c.retryFinalization(); }
        if (code.equals("fin")) {
            if (!c.hasPendingFinalization()) { return "nothing pending"; }
            return "advanced " + c.advanceFinalization() + " " + c.errorMessage() + " pending " + c.hasPendingFinalization();
        }
        if (isMergeStep(code)) { return mergeStep(code); }
        var store = new Store();
        if (code.equals("livecheck")) { return Model.validLiftosaurWorkout(_reply).toString(); }
        if (code.equals("liveopen")) {
            _live = LiveLogic.open(c.session(), _reply, Liftosaur.LIVE_OPEN);
            _reply = null;
            store.saveLive(_live as Dictionary);
            return (_live["sets"] as Dictionary).size() + " sets";
        }
        if (code.equals("livepending")) {
            _keys = LiveLogic.pending(c.session(), _live as Dictionary, []);
            return _keys.size() + " to send";
        }
        if (code.equals("livebody")) {
            _keys = _keys.slice(0, 30);
            _sent = {};
            return (LiveLogic.body(c.session(), _live as Dictionary, _keys, _sent)["sets"] as Array).size() + " rows";
        }
        if (code.equals("liveconfirm")) {
            store.saveLive(LiveLogic.confirm(_live as Dictionary, _sent));
            return "confirmed";
        }
        if (code.equals("livesave")) {
            // Every set confirmed: the most to look at.
            var id = c.session()["id"] as String;
            var texts = {};
            var keys = (_live["sets"] as Dictionary).keys();
            for (var i = 0; i < keys.size(); i++) { texts[keys[i]] = "10|6000|||"; }
            _live = null;
            var record = LiveLogic.confirm(store.loadLive(id) as Dictionary, texts);
            store.saveLive(LiveLogic.markDeleted(c.session(), record));
            return "marked";
        }
        var sync = c.liftosaurSync();
        if (code.equals("pump")) { c.retryUploads(); return sync.requestPurpose() + " " + c.errorMessage(); }
        if (code.equals("answer")) {
            var before = sync.requestPurpose();
            sync.onApiReply(200, _reply, sync.requestNumber());
            _reply = null;
            return before + " -> " + sync.requestPurpose() + " " + c.errorMessage();
        }
        if (code.equals("nopast")) {
            sync.onApiReply(200, {"data" => {"records" => []}}, sync.requestNumber());
            return sync.requestPurpose() + "";
        }
        if (code.equals("reply409")) {
            sync.onApiReply(409, {"error" => {"code" => "workout_already_active"}}, sync.requestNumber());
            return sync.requestPurpose() + "";
        }
        if (code.equals("replypast")) {
            // Three long records with notes; none is this day, so all are read and the start follows.
            var lines = "";
            for (var i = 0; i < 40; i++) { lines += "\n  Bench Press, Barbell / 4x10 60kg / warmup: 1x5 20kg / target: 4x10 60kg 120s"; }
            var past = [] as Array;
            for (var i = 1; i < 4; i++) {
                past.add({"id" => 1790752141000l - i * 1000, "text" => "// felt heavy\n2026-09-21 / program: \"P\" / " +
                    "dayName: \"D\" / week: 1 / dayInWeek: 9 / exercises: {" + lines});
            }
            _reply = {"data" => {"records" => past, "hasMore" => true}};
            return "";
        }
        if (code.equals("async")) { sync.continueAsyncWork(); return sync.requestPurpose() + " " + c.errorMessage(); }
        if (code.equals("history")) { _items = c.historySessions(); return _items.size().toString(); }
        if (code.equals("detail")) { return (c.historyRecord(_items[0] as Dictionary) != null).toString(); }
        if (code.equals("droplast")) { drop("last"); return ""; }
        if (code.equals("map")) { c.runPendingSyncStep(); return sync.requestPurpose() + " " + c.errorMessage(); }
        if (code.equals("onstart")) { return c.ensureRecordingSegment().toString() + " " + c.errorMessage(); }
        if (code.equals("statuses")) { return c.uploadStatuses().size() + " " + c.hasStuckUpload(); }
        if (code.equals("pivot")) {
            return c.applyRoutineSync({"sequence" => 2, "phase" => "probed", "index" => 8, "routineIds" => dayIds(),
                "nextWeek" => 1, "nextDay" => 1, "programId" => "x0001xxx", "programName" => "P"}).toString() + " " + c.errorMessage();
        }
        if (code.equals("menuroutines")) { Navigator.routineList(); return ""; }
        if (code.equals("menuday")) { Navigator.editTemplate(Catalog.routineId(1, 1)); return ""; }
        if (code.equals("menuexercise")) { Navigator.routineExerciseDetail(Catalog.routineId(1, 1), "e1"); return ""; }
        return "unknown code";
    }

    // One callback of the START sequence (NextSetApp); extra calls do nothing.
    private var _started as Number = 0;
    private function startStep(c as SessionController) as String {
        if (_started == 1 && c.continueWorkoutStart()) { return "cache read"; }
        _started++;
        if (_started == 1) { return "prepare " + c.prepareWorkoutStart(Catalog.routineId(1, 1), 1790752141) + " " + c.errorMessage(); }
        if (_started == 2) { return "reserve " + c.reserveWorkoutStart(); }
        if (_started == 3) { return "commit " + c.commitWorkoutStart(1790752141); }
        return "no step " + _started;
    }

    private function controllerFor() as Void {
        var store = new Store();
        var c = new SessionController(store);
        c.liftosaurSync().useFakeTransport();
        _c = c;
        getApp().probeController(c);
    }
}
