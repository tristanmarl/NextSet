import Toybox.Lang;
import Toybox.Test;

// Random phone changes on a random session (LiveMergeTests' day).
module LiveMergeFuzzTests {

    // Changes the reply the way Liftosaur's phone could (sets, warmups, adds, removes, order, supersets).
    function change(next as Dictionary) as Void {
        var entries = LiveMergeTests.entriesOf(next);
        var weights = ["0kg", "20kg", "42.5kg", "60kg", "135lb"];
        var weight = weights[Fuzz.rand(weights.size())] as String;
        var op = Fuzz.rand(15);
        if (entries.size() == 0 || op == 11) {
            // Add a new exercise (sometimes without plan reps/weight, sometimes ticked).
            var tag = "n" + Fuzz.rand(1000000).toString();
            var ask = Fuzz.rand(3) == 0;
            var s0 = LiveMergeTests.set(tag + "a", ask ? null : weight, 8);
            var s1 = LiveMergeTests.set(tag + "b", ask ? null : weight, 8);
            if (ask) {
                s0["reps"] = null;
                s1["reps"] = null;
            } else if (Fuzz.rand(2) == 0) {
                s0["completed"] = {"reps" => 1 + Fuzz.rand(12), "weight" => weight, "rpe" => null};
            }
            var item = LiveMergeTests.entry(tag, "Added " + tag, [s0, s1], []);
            item["equipment"] = ask ? "dumbbell" : "cable";
            var at = Fuzz.rand(entries.size() + 1);
            var list = at == 0 ? [] : entries.slice(0, at);
            list.add(item);
            if (at < entries.size()) {
                list.addAll(entries.slice(at, null));
            }
            var workout = (next["data"] as Dictionary)["workout"] as Dictionary;
            workout["entries"] = list;
            return;
        }
        var entry = entries[Fuzz.rand(entries.size())] as Dictionary;
        if (op == 12) {
            // Remove an exercise (even the last one).
            entries.remove(entry);
            return;
        }
        if (op == 13) {
            // Reorder exercises.
            if (entries.size() > 1) {
                entries.remove(entry);
                var at = Fuzz.rand(entries.size() + 1);
                var list = at == 0 ? [] : entries.slice(0, at);
                list.add(entry);
                if (at < entries.size()) {
                    list.addAll(entries.slice(at, null));
                }
                var workout = (next["data"] as Dictionary)["workout"] as Dictionary;
                workout["entries"] = list;
            }
            return;
        }
        if (op == 14) {
            // Change superset label.
            var labels = [null, "A", "B"];
            entry["superset"] = labels[Fuzz.rand(labels.size())];
            return;
        }
        var sets = entry["sets"] as Array;
        if (sets.size() == 0) {
            return;
        }
        var target = sets[Fuzz.rand(sets.size())] as Dictionary;
        switch (op) {
            case 0:
                target["completed"] = {"reps" => Fuzz.rand(13), "weight" => weight,
                    "rpe" => Fuzz.rand(2) == 0 ? null : 8};
                break;
            case 1:
                target["completed"] = null;
                break;
            case 2:
                target["weight"] = weight;
                target["reps"] = 1 + Fuzz.rand(12);
                break;
            case 3:
                target["loading"] = {"exact" => true, "total" => weight};
                break;
            case 4:
                if (sets.size() > 1) {
                    sets.remove(target);
                }
                break;
            case 5:
                var added = LiveMergeTests.set("x" + Fuzz.rand(1000000).toString(), weight, 5);
                var list = sets.slice(0, Fuzz.rand(sets.size() + 1));
                list.add(added);
                list.addAll(sets.slice(list.size() - 1, null));
                entry["sets"] = list;
                break;
            case 6:
                entry["name"] = "Dip";
                entry["exerciseId"] = "Dip";
                break;
            case 7:
                var warmups = entry["warmupSets"] as Array;
                if (warmups.size() > 0 && Fuzz.rand(3) == 0) {
                    var warmup = warmups[Fuzz.rand(warmups.size())] as Dictionary;
                    warmup["completed"] = {"reps" => 5, "weight" => weight};
                } else if (warmups.size() > 0 && Fuzz.rand(2) == 0) {
                    warmups.remove(warmups[Fuzz.rand(warmups.size())]);
                } else {
                    warmups.add(LiveMergeTests.warmupSet("y" + Fuzz.rand(1000000).toString(),
                        "10kg", 5));
                }
                break;
            case 8:
                if (sets.size() > 1) {
                    sets.remove(target);
                    sets.add(target);
                }
                break;
            case 9:
                var timed = LiveMergeTests.timedSet(target["setId"] as String);
                sets[sets.indexOf(target)] = timed;
                break;
            default:
                entry["sets"] = [];
                break;
        }
    }

    // What the lifter does on the watch.
    function press(state as Dictionary) as Void {
        var session = state["session"] as Dictionary;
        var exercises = session["exercises"] as Array;
        var exercise = exercises[Fuzz.rand(exercises.size())] as Dictionary;
        var id = exercise["entryId"] as String;
        var number = Fuzz.rand((exercise["slots"] as Array).size());
        if (exercise["warmupSlots"] != null && (exercise["warmupSlots"] as Array).size() > 0 &&
                Fuzz.rand(4) == 0) {
            number = Model.WARMUP_BASE + Fuzz.rand((exercise["warmupSlots"] as Array).size());
        }
        var slot = Model.slotAt(exercise, number) as Dictionary;
        var next = null;
        switch (Fuzz.rand(5)) {
            case 0:
                next = SessionLogic.completeSet(session, id, number, slot["draft"] as Dictionary,
                    LiveMergeTests.NOW - Fuzz.rand(200));
                break;
            case 1:
                next = SessionLogic.addSet(session, id);
                break;
            case 2:
                next = SessionLogic.updateDraft(session, id, number, "load100", Fuzz.rand(8000));
                break;
            case 3:
                next = SessionLogic.undoSet(session, id, number);
                break;
            default:
                LiveMergeTests.send(state);
                break;
        }
        if (next != null) {
            state["session"] = next;
            state["record"] = LiveLogic.rekey(next as Dictionary, state["record"] as Dictionary);
        }
    }

    // The ids of watch-logged sets that must never disappear without un-tick signs: every
    // watch-logged working set, plus watch-logged warmups of exercises that have one.
    function logged(session as Dictionary) as Array {
        var result = [];
        var exercises = session["exercises"] as Array;
        for (var e = 0; e < exercises.size(); e++) {
            var exercise = exercises[e] as Dictionary;
            var slots = exercise["slots"] as Array;
            var hasWorking = false;
            for (var s = 0; s < slots.size(); s++) {
                var slot = slots[s] as Dictionary;
                var completed = slot["completed"];
                if (completed != null && completed["phone"] != true) {
                    result.add(slot["sid"]);
                    hasWorking = true;
                }
            }
            var warmups = exercise["warmupSlots"];
            for (var w = 0; hasWorking && warmups instanceof Array &&
                    w < (warmups as Array).size(); w++) {
                var slot = (warmups as Array)[w] as Dictionary;
                var completed = slot["completed"];
                if (completed != null && completed["phone"] != true) {
                    result.add(slot["sid"]);
                }
            }
        }
        return result;
    }

    // Builds a matching reply from a settled session and its record (for property 2: a reply that
    // matches the session changes nothing at all, neither session nor record).
    // appended gets {entryId => count} for watch-added confirmed sets included in the reply.
    function matchingReply(session as Dictionary, record as Dictionary,
                           template as Dictionary, appended as Dictionary) as Dictionary? {
        var entries = LiveMergeTests.entriesOf(template);
        var byLift = {};
        for (var i = 0; i < entries.size(); i++) {
            var src = entries[i] as Dictionary;
            byLift[src["entryId"]] = src;
        }
        var known = record["entries"] as Dictionary;
        var rows = record["sets"] as Dictionary;
        var exercises = session["exercises"] as Array;
        var out = [];
        for (var e = 0; e < exercises.size(); e++) {
            var ex = exercises[e] as Dictionary;
            var id = ex["entryId"] as String;
            var rec = known[id];
            if (rec == null) {
                continue;
            }
            var liftId = (rec as Array)[0] as String;
            var base = byLift[liftId] as Dictionary?;
            if (base == null) {
                continue;
            }
            var baseLift = base["exerciseId"] instanceof String ?
                base["exerciseId"] as String : base["entryId"] as String;
            var baseEquip = base["equipment"] instanceof String ?
                base["equipment"] as String : "";
            if (!Model.sameString(base["name"], ex["name"]) ||
                !Model.sameString(Catalog.liftExerciseId(baseLift + "-" +
                    (base["name"] as String), baseEquip), ex["exerciseId"])) {
                // Refused swap in template: skip property 2 for this round.
                return null;
            }
            var copy = Fuzz.copy(base) as Dictionary;
            copy["superset"] = ex["superset"];
            var slots = ex["slots"] as Array;
            var targets = ex["planTargets"] as Array;
            var type = ex["loadType"] as String;
            var loaded = type.equals("weight") || type.equals("assistance");
            var planned = (rec as Array)[1] as Number;
            var allZeroPlan = loaded;
            for (var i = 0; allZeroPlan && i < targets.size(); i++) {
                if ((targets[i] as Dictionary)["load100"] != 0) {
                    allZeroPlan = false;
                }
            }
            if (planned == 0) {
                continue;
            }
            var newSets = [];
            var appendedPairs = [];
            var lastServerRow = null as Array?;
            var lastServerTarget = targets[targets.size() - 1] as Dictionary;
            var allGone = true;
            for (var i = 0; i < slots.size(); i++) {
                var slot = slots[i] as Dictionary;
                var row = rows[LiveLogic.slotKey(id, i)] as Array?;
                if (row == null ||
                    Model.sameString(row[1], Liftosaur.LIVE_NEW) ||
                    Model.sameString(row[1], Liftosaur.LIVE_GONE)) {
                    continue;
                }
                allGone = false;
                if (row.size() < 3) {
                    appendedPairs.add([slot, row]);
                    continue;
                }
                var target = targets[i < targets.size() ? i : targets.size() - 1] as Dictionary;
                var api = matchingApiSet(slot, row, target, ex, allZeroPlan, false);
                if (api == null) {
                    return null;
                }
                newSets.add(api);
                lastServerRow = row;
                lastServerTarget = target;
            }
            if (allGone) {
                continue;
            }
            if (newSets.size() != planned) {
                return null;
            }
            for (var a = 0; a < appendedPairs.size(); a++) {
                var pair = appendedPairs[a] as Array;
                var row = pair[1] as Array;
                var planRow = lastServerRow != null && (lastServerRow as Array).size() > 2 ?
                    [row[0], row[1], (lastServerRow as Array)[2]] : row;
                var api = matchingApiSet(pair[0] as Dictionary, planRow, lastServerTarget, ex,
                    allZeroPlan, false);
                if (api == null) {
                    return null;
                }
                newSets.add(api);
            }
            if (appendedPairs.size() > 0) {
                appended[id] = appendedPairs.size();
            }
            var warmups = ex["warmupSlots"] instanceof Array ? ex["warmupSlots"] as Array : [];
            var wuTargets = ex["warmups"] instanceof Array ? ex["warmups"] as Array : [];
            var newWu = [];
            for (var w = 0; w < warmups.size() && w < wuTargets.size(); w++) {
                var slot = warmups[w] as Dictionary;
                var row = rows[LiveLogic.slotKey(id, Model.WARMUP_BASE + w)] as Array?;
                if (row == null || row.size() < 3 ||
                    Model.sameString(row[1], Liftosaur.LIVE_GONE)) {
                    continue;
                }
                var api = matchingApiSet(slot, row, wuTargets[w] as Dictionary, ex, false, true);
                if (api == null) {
                    return null;
                }
                newWu.add(api);
            }
            copy["sets"] = newSets;
            copy["warmupSets"] = newWu;
            out.add(copy);
        }
        return LiveMergeTests.reply(out);
    }

    function matchingApiSet(slot as Dictionary, row as Array, target as Dictionary,
                            ex as Dictionary, allZeroPlan as Boolean,
                            warmup as Boolean) as Dictionary? {
        var type = ex["loadType"] as String;
        var timed = type.equals("timed");
        var loaded = type.equals("weight") || type.equals("assistance");
        var unit = ex["loadUnit"];
        var weight = null;
        if (loaded || warmup) {
            if (!warmup && (ex["askLoad"] == true || allZeroPlan) && target["load100"] == 0) {
                weight = null;
            } else if (target["load100"] instanceof Number) {
                weight = UploadLogic.weightString(target["load100"] as Number, unit);
            } else if (!loaded) {
                weight = "0kg";
            }
        } else {
            weight = "0kg";
        }
        var keep = row.size() > 2 && row[2] instanceof Dictionary ? row[2] as Dictionary : {};
        var api = {
            "setId" => row[0],
            "isWarmup" => warmup,
            "reps" => timed ? 1 : target["reps"],
            "minReps" => target["minReps"],
            "isAmrap" => target["amrap"] == true,
            "weight" => weight,
            "logRpe" => target["logRpe"] == true || keep["logRpe"] == true,
            "rpe" => keep["rpe"],
            "askWeight" => keep["askWeight"] == true,
            "isUnilateral" => ex["unilateral"] == true || keep["isUnilateral"] == true,
            "timer" => target["restSec"],
            "setTimer" => timed ? target["durationSec"] : null,
            "completed" => null,
            "loading" => null
        };
        var done = slot["completed"];
        if (done instanceof Dictionary) {
            var d = done as Dictionary;
            var wStr = loaded ? UploadLogic.weightString(d["load100"] as Number, unit) : "0kg";
            var comp = {"reps" => timed ? 1 : d["reps"], "weight" => wStr,
                "rpe" => d["rpe10"] instanceof Number ? UploadLogic.rpeValue(d["rpe10"] as Number) : null};
            if (timed) {
                comp["setTimer"] = d["durationSec"];
                if (d["durationLeftSec"] instanceof Number) {
                    comp["setTimerLeft"] = d["durationLeftSec"];
                }
            }
            api["completed"] = comp;
        }
        return api;
    }

    function keptLogged(before as Array, session as Dictionary) as Boolean {
        var after = logged(session);
        for (var i = 0; i < before.size(); i++) {
            if (before[i] != null && !UploadLogic.containsString(after, before[i])) {
                return false;
            }
        }
        return true;
    }

    function prepareSettled(state as Dictionary, next as Dictionary) as Array? {
        var settled = {"session" => state["session"], "record" => state["record"], "seen" => {}};
        LiveMergeTests.send(settled);
        var appended = {};
        var same = matchingReply(settled["session"] as Dictionary,
            settled["record"] as Dictionary, next, appended);
        if (same == null || LiveMergeTests.entriesOf(same as Dictionary).size() == 0) {
            return null;
        }
        return [settled["session"], settled["record"], same, appended];
    }

    function pointerSid(session as Dictionary, ptr as Object?) as Object? {
        if (!(ptr instanceof Dictionary)) {
            return null;
        }
        var p = ptr as Dictionary;
        var idx = SessionLogic.exerciseIndex(session, p["entryId"] as String);
        if (idx < 0) {
            return null;
        }
        var slot = Model.slotAt((session["exercises"] as Array)[idx] as Dictionary,
            p["slot"] as Number);
        return slot instanceof Dictionary ? (slot as Dictionary)["sid"] : null;
    }

    function sameSlotMoved(s1 as Dictionary, s2 as Dictionary, newNum as Number) as Boolean {
        if (s1 == s2) {
            return true;
        }
        if (!Model.sameString(s1["sid"], s2["sid"]) || s1["draft"] != s2["draft"]) {
            return false;
        }
        var c1 = s1["completed"] as Dictionary?;
        var c2 = s2["completed"] as Dictionary?;
        if (c1 == null || c2 == null) {
            return c1 == c2;
        }
        return c2["slot"] == newNum && c1["sequence"] == c2["sequence"] &&
            c1["reps"] == c2["reps"] && c1["load100"] == c2["load100"] &&
            c1["durationSec"] == c2["durationSec"] && c1["rpe10"] == c2["rpe10"];
    }

    // For watch-added confirmed sets whose reply was never merged yet, the first matching reply
    // may only learn the new server set count (entry[1], liftosaurPlannedSetCount, appended
    // planTargets), the appended rows' plan values (row[2]), and server-before-watch-only slot
    // positions when an open LIVE_NEW sat before an appended set, with no visible change or laps.
    // Returns null when valid, else a short reason.
    function appendLearnProblem(s0 as Dictionary, r0 as Dictionary, res as Dictionary,
                                appended as Dictionary) as String? {
        if ((res["changed"] as Array).size() != 0) {
            return "changed=" + (res["changed"] as Array).size().toString();
        }
        if ((res["laps"] as Array).size() != 0) {
            return "laps=" + (res["laps"] as Array).size().toString();
        }
        if (res["notShown"] == true) {
            return "notShown";
        }
        var s1 = res["session"] as Dictionary;
        var r1 = res["record"] as Dictionary;
        if (s1 != s0) {
            var a = s0["exercises"] as Array;
            var b = s1["exercises"] as Array;
            if (a.size() != b.size()) {
                return "exSize";
            }
            if (s0["nextSetSequence"] != s1["nextSetSequence"] ||
                s0["lastEntry"] != s1["lastEntry"]) {
                return "sessionSeq";
            }
            if (s0["rest"] != s1["rest"] &&
                !Model.sameString(pointerSid(s0, s0["rest"]), pointerSid(s1, s1["rest"]))) {
                return "restPtr";
            }
            if (s0["lastCompleted"] != s1["lastCompleted"] &&
                !Model.sameString(pointerSid(s0, s0["lastCompleted"]),
                    pointerSid(s1, s1["lastCompleted"]))) {
                return "lastPtr";
            }
            if (s0["timedRun"] != s1["timedRun"] &&
                !Model.sameString(pointerSid(s0, s0["timedRun"]),
                    pointerSid(s1, s1["timedRun"]))) {
                return "timedPtr";
            }
            for (var i = 0; i < a.size(); i++) {
                if (a[i] == b[i]) {
                    continue;
                }
                var e1 = a[i] as Dictionary;
                var e2 = b[i] as Dictionary;
                var id = e1["entryId"] as String;
                var added = appended[id] as Number?;
                if (added == null || !Model.sameString(id, e2["entryId"])) {
                    return "exId:" + id;
                }
                if (e2["liftosaurPlannedSetCount"] !=
                        (e1["liftosaurPlannedSetCount"] as Number) + (added as Number)) {
                    return "planned:" + id;
                }
                var keys = ["name", "loadType", "loadUnit", "superset", "askLoad", "askReps",
                    "plannedSetCount", "closedEarly", "unilateral", "restSec"];
                for (var k = 0; k < keys.size(); k++) {
                    var v1 = e1[keys[k]] as Object?;
                    var v2 = e2[keys[k]] as Object?;
                    if (v1 == null ? v2 != null : !(v1 as Object).equals(v2)) {
                        return "key:" + (keys[k] as String) + "=" + str(v1) + "->" + str(v2);
                    }
                }
                var sl1 = e1["slots"] as Array;
                var sl2 = e2["slots"] as Array;
                if (sl1.size() != sl2.size()) {
                    return "slotSize:" + id;
                }
                var bySid = {};
                for (var j = 0; j < sl1.size(); j++) {
                    bySid[(sl1[j] as Dictionary)["sid"]] = sl1[j];
                }
                for (var j = 0; j < sl2.size(); j++) {
                    var after = sl2[j] as Dictionary;
                    var before = bySid[after["sid"]] as Dictionary?;
                    if (before == null || !sameSlotMoved(before as Dictionary, after, j)) {
                        return "slots:" + id;
                    }
                }
                var w1 = e1["warmupSlots"] instanceof Array ? e1["warmupSlots"] as Array : [];
                var w2 = e2["warmupSlots"] instanceof Array ? e2["warmupSlots"] as Array : [];
                if (!LiveMerge.sameSlots(w1, w2)) {
                    return "warmupSlots:" + id;
                }
                var wt1 = e1["warmups"] instanceof Array ? e1["warmups"] as Array : [];
                var wt2 = e2["warmups"] instanceof Array ? e2["warmups"] as Array : [];
                if (!LiveMerge.sameTargets(wt1, wt2)) {
                    return "warmups:" + id;
                }
                var t1 = e1["planTargets"] as Array;
                var t2 = e2["planTargets"] as Array;
                if (t2.size() != t1.size() + (added as Number)) {
                    return "targets:" + id + "=" + t1.size().toString() + "->" + t2.size().toString();
                }
            }
        }
        var re1 = r0["entries"] as Dictionary;
        var re2 = r1["entries"] as Dictionary;
        if (re1.size() != re2.size()) {
            return "recEntSize";
        }
        var eKeys = re1.keys();
        for (var i = 0; i < eKeys.size(); i++) {
            var id = eKeys[i] as String;
            var a = re1[id] as Array;
            var b = re2[id] as Array?;
            var added = appended[id] as Number?;
            var expect = (a[1] as Number) + (added != null ? added as Number : 0);
            if (b == null || !Model.sameString(a[0], (b as Array)[0]) ||
                (b as Array)[1] != expect || a[2] != (b as Array)[2]) {
                return "recEnt:" + id;
            }
        }
        var rs1 = r0["sets"] as Dictionary;
        var rs2 = r1["sets"] as Dictionary;
        if (rs1.size() != rs2.size()) {
            return "recSetSize";
        }
        var rowBySid = {};
        var sKeys1 = rs1.keys();
        for (var i = 0; i < sKeys1.size(); i++) {
            var k = sKeys1[i] as String;
            var row = rs1[k] as Array;
            rowBySid[row[0]] = [k, row];
        }
        var sKeys2 = rs2.keys();
        for (var i = 0; i < sKeys2.size(); i++) {
            var k = sKeys2[i] as String;
            var b = rs2[k] as Array;
            var pair = rowBySid[b[0]] as Array?;
            if (pair == null) {
                return "recSetNew:" + k;
            }
            var oldKey = (pair as Array)[0] as String;
            var a = (pair as Array)[1] as Array;
            var owner = LiveLogic.keyEntry(k);
            if (!owner.equals(LiveLogic.keyEntry(oldKey))) {
                return "recSetOwner:" + k;
            }
            if (!k.equals(oldKey) && !appended.hasKey(owner)) {
                return "recSetMove:" + k;
            }
            if (LiveLogic.sameRow(a, b)) {
                continue;
            }
            if (!(a.size() == 2 && b.size() == 3 &&
                Model.sameString(a[0], b[0]) &&
                (a[1] == null ? b[1] == null : Model.sameString(a[1], b[1])) &&
                appended.hasKey(owner))) {
                return "recSet:" + k + "=" + rowBrief(a) + "->" + rowBrief(b);
            }
        }
        return null;
    }

    function str(value as Object?) as String {
        return value == null ? "null" : (value as Object).toString();
    }

    function missingLogged(before as Array, session as Dictionary) as String {
        var after = logged(session);
        var out = "";
        for (var i = 0; i < before.size(); i++) {
            if (before[i] != null && !UploadLogic.containsString(after, before[i])) {
                out += (out.length() > 0 ? "," : "") + str(before[i]);
            }
        }
        return out;
    }

    // Short one-line summary of the first session or record difference (called only after failure).
    function diffSummary(s1 as Dictionary, r1 as Dictionary, res as Dictionary) as String {
        var s2 = res["session"] as Dictionary;
        var r2 = res["record"] as Dictionary;
        var out = "";
        if (s2 != s1) {
            out = "S:" + diffSession(s1, s2);
        }
        if (r2 != r1) {
            out += (out.length() > 0 ? " " : "") + "R:" + diffRecord(r1, r2);
        }
        return out;
    }

    function diffSession(s1 as Dictionary, s2 as Dictionary) as String {
        var a = s1["exercises"] as Array;
        var b = s2["exercises"] as Array;
        if (a.size() != b.size()) {
            return "ex=" + a.size().toString() + "->" + b.size().toString();
        }
        for (var i = 0; i < a.size(); i++) {
            if (a[i] == b[i]) {
                continue;
            }
            var e1 = a[i] as Dictionary;
            var e2 = b[i] as Dictionary;
            var tag = str(e1["entryId"]) + ":";
            if (!Model.sameString(e1["entryId"], e2["entryId"])) {
                return "order=" + str(e1["entryId"]) + "->" + str(e2["entryId"]);
            }
            var keys = ["name", "loadType", "loadUnit", "superset", "askLoad", "askReps",
                "plannedSetCount", "liftosaurPlannedSetCount"];
            for (var k = 0; k < keys.size(); k++) {
                var v1 = e1[keys[k]] as Object?;
                var v2 = e2[keys[k]] as Object?;
                if (v1 == null ? v2 != null : !(v1 as Object).equals(v2)) {
                    return tag + (keys[k] as String) + "=" + str(v1) + "->" + str(v2);
                }
            }
            if ((e1["slots"] as Array).size() != (e2["slots"] as Array).size()) {
                return tag + "slots=" + (e1["slots"] as Array).size().toString() + "->" +
                    (e2["slots"] as Array).size().toString();
            }
            var t1 = e1["planTargets"] instanceof Array ? (e1["planTargets"] as Array).size() : -1;
            var t2 = e2["planTargets"] instanceof Array ? (e2["planTargets"] as Array).size() : -1;
            if (t1 != t2) {
                return tag + "targets=" + t1.toString() + "->" + t2.toString();
            }
            if (t1 >= 0 && !LiveMerge.sameTargets(e1["planTargets"] as Array,
                    e2["planTargets"] as Array)) {
                return tag + "planTargets";
            }
            var w1 = e1["warmups"] instanceof Array ? e1["warmups"] as Array : [];
            var w2 = e2["warmups"] instanceof Array ? e2["warmups"] as Array : [];
            if (!LiveMerge.sameTargets(w1, w2)) {
                return tag + "warmups=" + w1.size().toString() + "->" + w2.size().toString();
            }
            return tag + "slot";
        }
        return "meta";
    }

    function diffRecord(r1 as Dictionary, r2 as Dictionary) as String {
        var e1 = r1["entries"] as Dictionary;
        var e2 = r2["entries"] as Dictionary;
        if (e1 != e2) {
            var keys = e1.size() >= e2.size() ? e1.keys() : e2.keys();
            for (var i = 0; i < keys.size(); i++) {
                var a = e1[keys[i]] as Array?;
                var b = e2[keys[i]] as Array?;
                if (a == null || b == null || (a as Array)[1] != (b as Array)[1]) {
                    return "ent " + str(keys[i]) + "=" +
                        (a == null ? "null" : str((a as Array)[1])) + "->" +
                        (b == null ? "null" : str((b as Array)[1]));
                }
            }
            return "ent(" + e1.size().toString() + "->" + e2.size().toString() + ")";
        }
        var s1 = r1["sets"] as Dictionary;
        var s2 = r2["sets"] as Dictionary;
        var keys = s1.size() >= s2.size() ? s1.keys() : s2.keys();
        for (var i = 0; i < keys.size(); i++) {
            var a = s1[keys[i]] as Array?;
            var b = s2[keys[i]] as Array?;
            if (a == null || b == null || !LiveLogic.sameRow(a as Array, b as Array)) {
                return "set " + str(keys[i]) + "=" +
                    (a == null ? "null" : rowBrief(a as Array)) + "->" +
                    (b == null ? "null" : rowBrief(b as Array));
            }
        }
        return "sets";
    }

    function rowBrief(row as Array) as String {
        return str(row[0]) + "/" + str(row[1]) + "/" + row.size().toString();
    }

    function run(logger as Test.Logger, from as Number) as Boolean {
        var failed = 0;
        for (var seed = from; seed < from + 40; seed++) {
            Fuzz.begin(seed);
            var state = LiveMergeTests.start(LiveMergeTests.day());
            var next = LiveMergeTests.day();
            var fail = null;
            for (var round = 0; round < 4 && fail == null; round++) {
                press(state);
                press(state);
                change(next);
                var before = seed % 2 == 0 ? logged(state["session"] as Dictionary) : null;
                if (before != null) {
                    state["seen"] = {};
                }
                var res = LiveMergeTests.mergeWithCache(state["session"] as Dictionary,
                    state["record"] as Dictionary, next, state["seen"] as Dictionary, null);
                if (res != null) {
                    state["session"] = (res as Dictionary)["session"];
                    state["record"] = (res as Dictionary)["record"];
                }
                if (!Model.validStoredSession(state["session"], false)) {
                    fail = "r=" + round.toString() + " validSession ex=" +
                        ((state["session"] as Dictionary)["exercises"] as Array).size().toString();
                    break;
                }
                if (!LiveLogic.validRecord(state["record"])) {
                    fail = "r=" + round.toString() + " validRecord ent=" +
                        ((state["record"] as Dictionary)["entries"] as Dictionary).size().toString();
                    break;
                }
                if (before != null && !keptLogged(before as Array, state["session"] as Dictionary)) {
                    fail = "r=" + round.toString() + " lostLogged " +
                        missingLogged(before as Array, state["session"] as Dictionary);
                    break;
                }
                // Property 1: the same reply again changes neither session nor record.
                res = LiveMergeTests.mergeWithCache(state["session"] as Dictionary,
                    state["record"] as Dictionary, next, state["seen"] as Dictionary, null);
                if (res != null && ((res as Dictionary)["session"] != state["session"] ||
                        (res as Dictionary)["record"] != state["record"])) {
                    fail = "r=" + round.toString() + " p1-idem " +
                        diffSummary(state["session"] as Dictionary,
                            state["record"] as Dictionary, res as Dictionary);
                    break;
                }
                // Property 2: after confirming watch writes, a reply matching the session changes nothing.
                before = prepareSettled(state, next);
                if (before != null) {
                    var s0 = (before as Array)[0] as Dictionary;
                    var r0 = (before as Array)[1] as Dictionary;
                    var same = (before as Array)[2] as Dictionary;
                    var appended = (before as Array)[3] as Dictionary;
                    res = LiveMergeTests.mergeWithCache(s0, r0, same, {}, null);
                    if (res != null && ((res as Dictionary)["session"] != s0 ||
                            (res as Dictionary)["record"] != r0)) {
                        var why = appended.size() > 0 ?
                            appendLearnProblem(s0, r0, res as Dictionary, appended) : "noAppend";
                        if (why == null) {
                            var s1 = (res as Dictionary)["session"] as Dictionary;
                            var r1 = (res as Dictionary)["record"] as Dictionary;
                            var res2 = LiveMergeTests.mergeWithCache(s1, r1, same, {}, null);
                            if (res2 != null && ((res2 as Dictionary)["session"] != s1 ||
                                    (res2 as Dictionary)["record"] != r1)) {
                                fail = "r=" + round.toString() + " p2-match-2 " +
                                    diffSummary(s1, r1, res2 as Dictionary);
                                break;
                            }
                        } else {
                            fail = "r=" + round.toString() + " p2-match(" + (why as String) + ") " +
                                diffSummary(s0, r0, res as Dictionary);
                            break;
                        }
                    }
                }
            }
            if (fail != null) {
                logger.debug("FUZZ merge seed=" + seed.toString() + " " + (fail as String));
                failed++;
            }
        }
        return failed == 0;
    }

    (:test)
    function testFuzzMergeA(logger as Test.Logger) as Boolean {
        return run(logger, 1);
    }

    (:test)
    function testFuzzMergeB(logger as Test.Logger) as Boolean {
        return run(logger, 1001);
    }

    (:test)
    function testFuzzMergeC(logger as Test.Logger) as Boolean {
        return run(logger, 2001);
    }
}
