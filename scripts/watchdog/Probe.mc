import Toybox.Application;
import Toybox.Lang;
import Toybox.StringUtil;
import Toybox.System;
import Toybox.Timer;
import Toybox.WatchUi;

class ProbeView extends WatchUi.View {
    public function initialize() { View.initialize(); }
}

const VERSION = 1;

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
    // The measurements to run (probe.py fills it in); empty = all.
    private const ONLY = [] as Array<Number>;
    // Percent of the budget to use up after a step (probe.py fills it in); 0 = measure exactly.
    private const SPARE = 0;
    private var _spare as Number = 0;
    private const EX = 10;
    private const SETS = 4;
    private const WU = 2;

    public function initialize() { _timer = new Timer.Timer(); }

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
        }
        return null;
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
        _m = m;
        _q = plan(m);
        // As in a new launch: nothing of the measurement before stays in memory.
        if (_c != null) { (_c as SessionController).liftosaurSync().probeRelease(); }
        _c = null;
        getApp().probeController(null);
        _reply = null;
        _routine = null;
        _items = [];
        _d = 1;
        _set = 0;
        _warmup = 0;
        _started = 0;
        System.println("free " + System.getSystemStats().freeMemory / 1024 + " KB");
        if (_spare > 0 && _q != null) { Application.Storage.setValue("probe.open", m); }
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
            for (var s = 0; s < SETS; s++) { rows.add(Seed.apiSet("set-h" + i + "x" + s, s)); }
            var wu = [] as Array;
            for (var w = 0; w < WU; w++) { wu.add(Seed.apiSet("set-w" + i + "x" + w, w)); }
            list.add({"entryId" => "entry" + i, "exerciseId" => "exercise_barbell_" + i,
                "equipment" => "barbell", "name" => "Bent Over Barbell Row Wide " + i,
                "superset" => null, "warmupSets" => wu, "sets" => rows});
        }
        return {"data" => {"workout" => {"programId" => "x0001xxx", "programName" => "Test Program",
            "dayName" => "Week 12 - Upper Body Strength " + day,
            "dayData" => {"day" => day, "week" => 1, "dayInWeek" => day},
            "startTime" => 1790752141000l, "entries" => list}}};
    }

    private function drop(domain as String) as Void {
        Application.Storage.deleteValue(domain + ".a");
        Application.Storage.deleteValue(domain + ".b");
    }

    // Newest generation of a stored pair, as is.
    private function raw(domain as String) as Dictionary? {
        var a = Application.Storage.getValue(domain + ".a") as Dictionary?;
        var b = Application.Storage.getValue(domain + ".b") as Dictionary?;
        return a == null ? b : (b == null || (a["rev"] as Number) > (b["rev"] as Number) ? a : b);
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
