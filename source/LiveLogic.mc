import Toybox.Lang;
import Toybox.Math;

// The pure part of the live workout (docs/LIVE_WORKOUT_PLAN.md): what Liftosaur was told, what it
// still has to be told, and the link's states. Nothing is queued: a set is to be sent when the text
// of what is logged differs from the text last confirmed.
//
// The record "live": {"id" session id, "state", "startTime" ms, "reason" or null,
// "entries" {entryId => [Liftosaur entry id, planned working sets (0 when removed on the phone),
// promptedVars or null]}, "sets" {key => [set id, confirmed text or null, plan values if any]}}.
module LiveLogic {
    // Free memory a reply with the workout has to leave, below it the reply is dropped
    // (docs/LIVE_WORKOUT_PLAN.md, Memory). A guess until a real fr255-class watch is tried.
    const REPLY_FLOOR = 61440;

    function replyUsable(free as Number, code as Number) as Boolean {
        return free >= REPLY_FLOOR && code != -402 && code != -403;
    }

    // The sets of a request body that leave out weight or reps for Liftosaur to fill in.
    function omittedIds(body as Dictionary) as Array {
        var result = [];
        var rows = body["sets"] as Array;
        for (var i = 0; i < rows.size(); i++) {
            var row = rows[i] as Dictionary;
            var completed = row["completed"];
            if (completed instanceof Dictionary &&
                (!(completed as Dictionary).hasKey("weight") || !(completed as Dictionary).hasKey("reps"))) {
                result.add(row["setId"]);
            }
        }
        return result;
    }

    // "omitted" in the record: sent like that, and what Liftosaur logged was not taken over yet.
    function addOmitted(record as Dictionary, ids as Array) as Dictionary {
        var next = SessionLogic.copyDictionary(record);
        var all = [];
        if (record["omitted"] instanceof Array) {
            all.addAll(record["omitted"] as Array);
        }
        for (var i = 0; i < ids.size(); i++) {
            if (all.indexOf(ids[i]) < 0) {
                all.add(ids[i]);
            }
        }
        next["omitted"] = all;
        return next;
    }

    // At Save: what Liftosaur has of those sets is unknown, so the upload sends the watch's.
    function closeOmitted(record as Dictionary) as Dictionary {
        var ids = record["omitted"];
        if (!(ids instanceof Array)) {
            return record;
        }
        var next = SessionLogic.copyDictionary(record);
        var sets = SessionLogic.copyDictionary(record["sets"] as Dictionary);
        var keys = sets.keys();
        for (var i = 0; i < keys.size(); i++) {
            var row = (sets[keys[i]] as Array).slice(0, null);
            if ((ids as Array).indexOf(row[0]) >= 0 && row[1] != null) {
                row[1] = Liftosaur.LIVE_UNKNOWN;
                sets[keys[i]] = row;
            }
        }
        next["sets"] = sets;
        next.remove("omitted");
        return next;
    }

    // The same sets' keys after rows moved, by set id; one whose set is gone is left out.
    function moveKeys(keys as Array, before as Dictionary, after as Dictionary) as Array {
        var result = [];
        var old = before["sets"] as Dictionary;
        var rows = after["sets"] as Dictionary;
        var names = rows.keys();
        for (var i = 0; i < keys.size(); i++) {
            var row = old[keys[i]];
            if (row == null) {
                if (rows[keys[i]] == null) {
                    result.add(keys[i]);
                }
                continue;
            }
            for (var n = 0; n < names.size(); n++) {
                if (Model.sameString((rows[names[n]] as Array)[0], (row as Array)[0])) {
                    result.add(names[n]);
                    break;
                }
            }
        }
        return result;
    }

    function slotKey(entryId as String, slot as Number) as String {
        return entryId + "|" + slot.toString();
    }

    function keyEntry(key as String) as String {
        var at = key.find("|");
        return at == null ? key : key.substring(0, at) as String;
    }

    function keySlot(key as String) as Number? {
        var at = key.find("|");
        return at == null ? null : (key.substring(at + 1, key.length()) as String).toNumber();
    }

    // An entry whose planned count is 0 was removed on the phone (still kept on the watch for its
    // logged sets or because it is the last exercise): nothing of it may be sent.
    function entryGone(entry as Object?) as Boolean {
        return entry instanceof Array && (entry as Array)[1] == 0;
    }

    // A watch-added set kept as LIVE_GONE while its exercise is removed; becomes LIVE_NEW again
    // if the exercise comes back.
    function wasNew(row as Object?) as Boolean {
        return row instanceof Array && (row as Array).size() > 2 &&
            (row as Array)[2] instanceof Dictionary &&
            ((row as Array)[2] as Dictionary)["new"] == true;
    }

    // The record of a workout just opened or joined: reply is a validated /workout/start or
    // /workout/current reply. Sets map to it as in UploadLogic.mapChecked; an exercise that does
    // not fit is left out. null when program, week or day do not fit.
    function open(session as Dictionary, reply as Object?, state as String) as Dictionary? {
        var workout = UploadLogic.responseWorkout(reply);
        if (workout == null || !UploadLogic.sameProgramDay(workout, session["programId"],
                session["templateName"], session["week"], session["dayInWeek"])) {
            return null;
        }
        var startTime = Model.epochMillis(workout["startTime"]);
        if (startTime == null) {
            return null;
        }
        var entries = workout["entries"] as Array;
        var claimed = new [entries.size()];
        for (var c = 0; c < claimed.size(); c++) {
            claimed[c] = 0;
        }
        var known = {};
        var sets = {};
        var exercises = session["exercises"] as Array;
        for (var e = 0; e < exercises.size(); e++) {
            var exercise = exercises[e] as Dictionary;
            if (!Model.validNonblankText(exercise["liftosaurEntryId"], 64) ||
                !Model.inRange(exercise["liftosaurPlannedSetCount"], 1, Model.MAX_SETS, false)) {
                continue;
            }
            var found = UploadLogic.findEntry(entries, claimed, exercise["name"],
                exercise["liftosaurEntryId"], true);
            if (found < 0) {
                continue;
            }
            claimed[found] = 1;
            var source = entries[found] as Dictionary;
            var type = exercise["loadType"] as String;
            var unilateral = exercise["unilateral"] == true;
            var prompts = source["promptedVars"];
            if (prompts instanceof Array && (prompts as Array).size() == 0) {
                prompts = null;
            }
            if (!UploadLogic.entryFits(source, type, unilateral) ||
                (prompts != null && !Model.validPrompts(prompts))) {
                continue;
            }
            var id = exercise["entryId"] as String;
            var plans = UploadLogic.workingSets(source);
            var warmups = source["warmupSets"];
            var extraWarmups = warmups instanceof Array ? (warmups as Array).size() : 0;
            if (extraWarmups > Model.MAX_WARMUP_SLOTS) {
                extraWarmups = Model.MAX_WARMUP_SLOTS;
            }
            if (plans.size() < 1 || plans.size() > Model.MAX_SETS ||
                sets.size() + plans.size() + extraWarmups > Model.MAX_MAPPED_SETS) {
                continue;
            }
            known[id] = [source["entryId"], plans.size(), prompts];
            var timed = Model.sameString(type, "timed");
            for (var s = 0; s < plans.size(); s++) {
                addSet(sets, slotKey(id, s), plans[s] as Dictionary, timed, unilateral);
            }
            for (var w = 0; warmups instanceof Array && w < (warmups as Array).size() &&
                    w < Model.MAX_WARMUP_SLOTS; w++) {
                var plan = (warmups as Array)[w] as Dictionary;
                if (Model.timedSet(plan) == timed) {
                    addSet(sets, slotKey(id, Model.WARMUP_BASE + w), plan, timed, unilateral);
                }
            }
        }
        return {"id" => session["id"], "state" => state, "startTime" => startTime,
            "reason" => null, "entries" => known, "sets" => sets};
    }

    function addSet(sets as Dictionary, key as String, plan as Dictionary, timed as Boolean,
                    unilateral as Boolean) as Void {
        var keep = planKeep(plan, timed, unilateral);
        sets[key] = keep.size() > 0 ? [plan["setId"], null, keep] : [plan["setId"], null];
    }

    // Keeps of a plan set only what UploadLogic.mappedCompleted reads and the session lacks.
    function planKeep(plan as Dictionary, timed as Boolean,
                      unilateral as Boolean) as Dictionary {
        var keep = {};
        if (plan["logRpe"] == true) {
            keep["logRpe"] = true;
            if (plan["rpe"] != null) {
                keep["rpe"] = plan["rpe"];
            }
        }
        if (plan["isUnilateral"] == true && !unilateral) {
            keep["isUnilateral"] = true;
        }
        var load = timed ? Model.planLoad100(plan["weight"]) : null;
        if (load != null && (load as Number) > 0) {
            keep["weight"] = plan["weight"];
        }
        return keep;
    }

    // The id of a set: the record's, else (added on the watch) the one the final upload would
    // choose, so the two never create it twice.
    function setId(record as Dictionary, key as String) as String {
        var sets = record["sets"] as Dictionary;
        if (sets[key] != null) {
            return (sets[key] as Array)[0] as String;
        }
        var used = {};
        var values = sets.values();
        for (var i = 0; i < values.size(); i++) {
            used[(values[i] as Array)[0]] = true;
        }
        return UploadLogic.appendIdFor((record["id"] as String) + "-" + keyEntry(key) + "-" +
            ((keySlot(key) as Number) + 1).toString(), used);
    }

    // What is logged in a slot, "" for an open one.
    function text(exercise as Dictionary, slot as Number) as String {
        var found = Model.slotAt(exercise, slot);
        if (found == null || !((found as Dictionary)["completed"] instanceof Dictionary)) {
            return "";
        }
        return rowText(UploadLogic.jobRow(exercise["loadType"] as String,
                (found as Dictionary)["completed"] as Dictionary),
            slot < Model.WARMUP_BASE ? exercise["userVars"] : null);
    }

    // text() of a job row (UploadLogic.jobRow) and the prompted answers that go with it.
    function rowText(row as Dictionary, userVars as Object?) as String {
        var values = [row["reps"], Math.round((row["kg"] as Numeric) * 100.0).toNumber(),
            row["rpe10"], row["timeSec"], row["timeLeftSec"]];
        var result = "";
        for (var i = 0; i < values.size(); i++) {
            result += (i > 0 ? "|" : "") + (values[i] == null ? "" : values[i].toString());
        }
        if (!(userVars instanceof Dictionary)) {
            return result;
        }
        // Sorted, as a dictionary has no order; lengths keep names and values apart.
        var names = (userVars as Dictionary).keys();
        for (var i = 0; i < names.size(); i++) {
            for (var j = i + 1; j < names.size(); j++) {
                if (before(names[j] as String, names[i] as String)) {
                    var swap = names[i];
                    names[i] = names[j];
                    names[j] = swap;
                }
            }
            var name = names[i] as String;
            var answer = (userVars as Dictionary)[name];
            var value = (answer instanceof String ? "'" : "") + answer.toString();
            result += "|" + name.length().toString() + ":" + name +
                value.length().toString() + ":" + value;
        }
        return result;
    }

    // String.compareTo is missing before Connect IQ 5.
    function before(left as String, right as String) as Boolean {
        var a = left.toUtf8Array();
        var b = right.toUtf8Array();
        for (var i = 0; i < a.size() && i < b.size(); i++) {
            if (a[i] != b[i]) {
                return a[i] < b[i];
            }
        }
        return a.size() < b.size();
    }

    // text() of a key's slot in the session, "" when the session has no such set.
    function current(session as Dictionary, key as String) as String {
        var index = SessionLogic.exerciseIndex(session, keyEntry(key));
        return index < 0 ? "" :
            text((session["exercises"] as Array)[index] as Dictionary, keySlot(key) as Number);
    }

    // The keys of the sets to send. held: keys that still wait for an answer on the watch.
    function pending(session as Dictionary, record as Dictionary, held as Array) as Array<String> {
        var result = [] as Array<String>;
        var known = record["entries"] as Dictionary;
        var sets = record["sets"] as Dictionary;
        var exercises = session["exercises"] as Array;
        for (var e = 0; e < exercises.size(); e++) {
            var exercise = exercises[e] as Dictionary;
            var id = exercise["entryId"] as String;
            var entry = known[id];
            if (entry == null || entryGone(entry)) {
                continue;
            }
            var working = (exercise["slots"] as Array).size();
            var warmups = exercise["warmupSlots"] instanceof Array ?
                (exercise["warmupSlots"] as Array).size() : 0;
            for (var i = 0; i < warmups + working; i++) {
                var slot = i < warmups ? Model.WARMUP_BASE + i : i - warmups;
                var key = slotKey(id, slot);
                var row = sets[key];
                if (row != null && Model.sameString((row as Array)[1], Liftosaur.LIVE_GONE)) {
                    continue;
                }
                // Not in the reply: a working set added on the watch is sent, a warmup never.
                if ((row == null && (slot >= Model.WARMUP_BASE ||
                        slot < ((entry as Array)[1] as Number))) ||
                    UploadLogic.containsString(held, key)) {
                    continue;
                }
                var now = text(exercise, slot);
                var confirmed = row == null ? null : (row as Array)[1];
                if (Model.sameString(confirmed, Liftosaur.LIVE_NEW)) {
                    // Nothing to tell about an open one.
                    confirmed = null;
                }
                if (confirmed == null ? now.length() > 0 : !now.equals(confirmed)) {
                    result.add(key);
                }
            }
        }
        return result;
    }

    // The /workout/sets body for the keys; sent gets {key => text} of the sets it carries.
    function body(session as Dictionary, record as Dictionary, keys as Array,
                  sent as Dictionary) as Dictionary {
        var rows = [];
        var known = record["entries"] as Dictionary;
        var sets = record["sets"] as Dictionary;
        for (var i = 0; i < keys.size(); i++) {
            var key = keys[i] as String;
            var id = keyEntry(key);
            var slot = keySlot(key) as Number;
            var index = SessionLogic.exerciseIndex(session, id);
            var entry = known[id];
            if (index < 0 || entry == null || entryGone(entry)) {
                continue;
            }
            var exercise = (session["exercises"] as Array)[index] as Dictionary;
            var found = Model.slotAt(exercise, slot);
            if (found == null) {
                continue;
            }
            var planned = (entry as Array)[1] as Number;
            var stored = sets[key] == null ? null : (sets[key] as Array)[1];
            var isNew = Model.sameString(stored, Liftosaur.LIVE_NEW);
            var added = slot < Model.WARMUP_BASE && (slot >= planned || isNew);
            var completed = null;
            if ((found as Dictionary)["completed"] instanceof Dictionary) {
                var type = exercise["loadType"] as String;
                // An added set follows the last planned one, as in mapChecked.
                var planRow = sets[added ? slotKey(id, planned - 1) : key];
                var plan = planRow != null && (planRow as Array).size() > 2 ?
                    SessionLogic.copyDictionary((planRow as Array)[2] as Dictionary) : {};
                if (Model.sameString(type, "timed")) {
                    plan["reps"] = 1;
                    plan["setTimer"] = 1;
                }
                completed = UploadLogic.mappedCompleted({
                        "unilateral" => exercise["unilateral"] == true,
                        "unit" => exercise["loadUnit"],
                        "userVars" => exercise["userVars"]
                    }, UploadLogic.jobRow(type, (found as Dictionary)["completed"] as Dictionary),
                    plan, slot < Model.WARMUP_BASE ? (entry as Array)[2] : null);
                if (completed == null) {
                    continue;
                }
                // The first write of a set with an id: what the lifter left alone is left out,
                // so a value typed on the phone counts.
                if (!added && sets[key] != null && stored == null &&
                        (found as Dictionary)["sid"] != null) {
                    omitUnchanged(completed as Dictionary, exercise, slot, found as Dictionary,
                        plan);
                }
            }
            var setName = sets[key] == null && (found as Dictionary)["sid"] != null ?
                (found as Dictionary)["sid"] : setId(record, key);
            var row = {"entryId" => (entry as Array)[0], "setId" => setName,
                "completed" => completed};
            // An append whose answer was lost is repeated: Liftosaur ignores one it has.
            if (added && completed != null && (sets[key] == null || isNew ||
                    Model.sameString(stored, Liftosaur.LIVE_UNKNOWN))) {
                row["append"] = true;
            }
            rows.add(row);
            sent[key] = text(exercise, slot);
        }
        return {"sets" => rows};
    }

    // Takes weight and reps out of a set's "completed" when they are the target, not changed on
    // that set (SessionLogic.updateDraft) and Liftosaur does not ask for them (keep's "askWeight"
    // and "askReps", LiveMerge.reduce). A timed set is sent whole.
    function omitUnchanged(completed as Dictionary, exercise as Dictionary, slot as Number,
                           found as Dictionary, keep as Dictionary) as Void {
        var warmup = slot >= Model.WARMUP_BASE;
        var targets = exercise[warmup ? "warmups" : "planTargets"];
        var index = warmup ? slot - Model.WARMUP_BASE : slot;
        if (Model.sameString(exercise["loadType"], "timed") || !(targets instanceof Array) ||
            index >= (targets as Array).size()) {
            return;
        }
        var target = (targets as Array)[index] as Dictionary;
        var draft = found["draft"] as Dictionary;
        var done = found["completed"] as Dictionary;
        if (keep["askWeight"] == false && exercise["askLoad"] != true && target["load100"] != null &&
            target["load100"] == done["load100"] && draft["ownLoad"] != true) {
            completed.remove("weight");
        }
        if (keep["askReps"] == false && exercise["askReps"] != true && found["amrap"] != true &&
            target["reps"] != null && target["reps"] == done["reps"] && draft["ownReps"] != true) {
            completed.remove("reps");
            completed.remove("repsLeft");
        }
    }

    // The record's entries and rows in the session's order: phone changes move, add or remove
    // exercises and sets, and session and record are two writes. Entries gone from the session are
    // dropped, exercises added with set ids ("sid") get rebuilt from them, and known exercises with
    // sids follow their ids. Returns the record itself when nothing moves.
    function rekey(session as Dictionary, record as Dictionary) as Dictionary {
        var entries = record["entries"] as Dictionary;
        var sets = record["sets"] as Dictionary;
        var exercises = session["exercises"] as Array;
        var present = {};
        for (var e = 0; e < exercises.size(); e++) {
            present[(exercises[e] as Dictionary)["entryId"]] = true;
        }
        // Group set keys by entryId once so 12 exercises / 60 sets stay well under the watchdog.
        var byEntry = {};
        var allKeys = sets.keys();
        for (var i = 0; i < allKeys.size(); i++) {
            var key = allKeys[i] as String;
            var owner = keyEntry(key);
            var list = byEntry[owner];
            if (list == null) {
                list = [];
                byEntry[owner] = list;
            }
            (list as Array).add(key);
        }
        var nextEntries = null;
        var nextSets = null;
        var entryIds = entries.keys();
        for (var i = 0; i < entryIds.size(); i++) {
            var id = entryIds[i] as String;
            if (!present.hasKey(id)) {
                if (nextEntries == null) {
                    nextEntries = SessionLogic.copyDictionary(entries);
                }
                (nextEntries as Dictionary).remove(id);
                var oldKeys = byEntry[id];
                if (oldKeys != null) {
                    if (nextSets == null) {
                        nextSets = SessionLogic.copyDictionary(sets);
                    }
                    for (var k = 0; k < (oldKeys as Array).size(); k++) {
                        (nextSets as Dictionary).remove((oldKeys as Array)[k]);
                    }
                }
            }
        }
        var curEntries = nextEntries != null ? nextEntries as Dictionary : entries;
        for (var e = 0; e < exercises.size(); e++) {
            var exercise = exercises[e] as Dictionary;
            var id = exercise["entryId"] as String;
            var slots = exercise["slots"] as Array;
            if (!hasIds(slots)) {
                continue;
            }
            var warmups = exercise["warmupSlots"] instanceof Array ?
                exercise["warmupSlots"] as Array : [];
            if (curEntries[id] == null) {
                // Added to the session before a crash: rebuild the record entry from its sids.
                if (!Model.validNonblankText(exercise["liftosaurEntryId"], 64) ||
                    curEntries.size() >= Model.MAX_ENTRIES) {
                    continue;
                }
                var planned = Model.inRange(exercise["liftosaurPlannedSetCount"], 1,
                    Model.MAX_SETS, false) ? exercise["liftosaurPlannedSetCount"] as Number :
                    slots.size();
                var prompts = exercise["prompts"];
                if (prompts != null && !Model.validPrompts(prompts)) {
                    prompts = null;
                }
                if (nextEntries == null) {
                    nextEntries = SessionLogic.copyDictionary(entries);
                    curEntries = nextEntries as Dictionary;
                }
                curEntries[id] = [exercise["liftosaurEntryId"], planned, prompts];
                if (nextSets == null) {
                    nextSets = SessionLogic.copyDictionary(sets);
                }
                for (var i = 0; i < slots.size() + warmups.size(); i++) {
                    var warmup = i >= slots.size();
                    var slot = (warmup ? warmups[i - slots.size()] : slots[i]) as Dictionary;
                    var sid = slot["sid"];
                    if (sid == null) {
                        continue;
                    }
                    var number = warmup ? Model.WARMUP_BASE + i - slots.size() : i;
                    var done = slot["completed"];
                    var status = null;
                    if (done instanceof Dictionary && (done as Dictionary)["phone"] == true) {
                        status = text(exercise, number);
                    } else if (!warmup && i >= planned) {
                        status = Liftosaur.LIVE_NEW;
                    }
                    var targetSets = nextSets as Dictionary;
                    targetSets[slotKey(id, number)] = [sid, status];
                }
                continue;
            }
            var keys = byEntry[id] != null ? byEntry[id] as Array : [];
            var byId = {};
            for (var k = 0; k < keys.size(); k++) {
                var row = sets[keys[k]] as Array;
                byId[row[0]] = row;
            }
            var gone = entryGone(curEntries[id]);
            var rows = {};
            for (var i = 0; i < slots.size() + warmups.size(); i++) {
                var warmup = i >= slots.size();
                var slot = (warmup ? warmups[i - slots.size()] : slots[i]) as Dictionary;
                var sid = slot["sid"];
                var key = slotKey(id, warmup ? Model.WARMUP_BASE + i - slots.size() : i);
                if (sid != null) {
                    var row = byId[sid];
                    if (row != null) {
                        rows[key] = row;
                    } else if (!warmup) {
                        rows[key] = gone ? [sid, Liftosaur.LIVE_GONE, {"new" => true}] :
                            [sid, Liftosaur.LIVE_NEW];
                    }
                }
            }
            var curSets = nextSets != null ? nextSets as Dictionary : sets;
            if (!sameRows(curSets, keys, rows)) {
                if (nextSets == null) {
                    nextSets = SessionLogic.copyDictionary(sets);
                }
                replaceRows(nextSets as Dictionary, keys, rows);
            }
        }
        if (nextSets == null && nextEntries == null) {
            return record;
        }
        var next = SessionLogic.copyDictionary(record);
        if (nextSets != null) {
            next["sets"] = nextSets;
        }
        if (nextEntries != null) {
            next["entries"] = nextEntries;
        }
        return next;
    }

    function hasIds(slots as Array) as Boolean {
        for (var i = 0; i < slots.size(); i++) {
            if ((slots[i] as Dictionary)["sid"] != null) {
                return true;
            }
        }
        return false;
    }

    function entryKeys(sets as Dictionary, entryId as String) as Array {
        var all = sets.keys();
        var result = [];
        for (var i = 0; i < all.size(); i++) {
            if (keyEntry(all[i] as String).equals(entryId)) {
                result.add(all[i]);
            }
        }
        return result;
    }

    // Whether the entry's rows (keys, in sets) are these. Id and text name a row; its plan values
    // are compared too.
    function sameRows(sets as Dictionary, keys as Array, rows as Dictionary) as Boolean {
        if (keys.size() != rows.size()) {
            return false;
        }
        for (var i = 0; i < keys.size(); i++) {
            var new_ = rows[keys[i]];
            if (new_ == null || !sameRow(sets[keys[i]] as Array, new_ as Array)) {
                return false;
            }
        }
        return true;
    }

    function sameRow(left as Array, right as Array) as Boolean {
        if (left == right) {
            return true;
        }
        if (left.size() != right.size() || !left[0].equals(right[0]) ||
            (left[1] == null ? right[1] != null : !Model.sameString(left[1], right[1]))) {
            return false;
        }
        if (left.size() < 3) {
            return true;
        }
        var a = left[2] as Dictionary;
        var b = right[2] as Dictionary;
        var names = a.keys();
        for (var i = 0; i < names.size(); i++) {
            if (!b.hasKey(names[i]) || !a[names[i]].equals(b[names[i]])) {
                return false;
            }
        }
        return a.size() == b.size();
    }

    function replaceRows(sets as Dictionary, keys as Array, rows as Dictionary) as Void {
        for (var i = 0; i < keys.size(); i++) {
            sets.remove(keys[i]);
        }
        var added = rows.keys();
        for (var i = 0; i < added.size(); i++) {
            sets[added[i]] = rows[added[i]];
        }
    }

    // The record after Liftosaur answered: sent is {key => the text that was sent}.
    function confirm(record as Dictionary, sent as Dictionary) as Dictionary {
        var next = SessionLogic.copyDictionary(record);
        var sets = SessionLogic.copyDictionary(record["sets"] as Dictionary);
        var keys = sent.keys();
        for (var i = 0; i < keys.size(); i++) {
            var key = keys[i] as String;
            var old = sets[key];
            var row = [setId(record, key), sent[key]];
            if (old != null && (old as Array).size() > 2) {
                row.add((old as Array)[2]);
            }
            sets[key] = row;
        }
        next["sets"] = sets;
        return next;
    }

    // Called once at Save, before the job is made: marks every set that was sent as logged and is
    // open or gone now. Only those are opened again by UploadLogic.mapLive, so a set the job
    // leaves out for another reason stays in Liftosaur.
    function markDeleted(session as Dictionary, record as Dictionary) as Dictionary {
        var next = SessionLogic.copyDictionary(record);
        var sets = SessionLogic.copyDictionary(record["sets"] as Dictionary);
        var keys = sets.keys();
        for (var i = 0; i < keys.size(); i++) {
            var row = (sets[keys[i]] as Array).slice(0, null);
            var confirmed = row[1];
            if (confirmed == null || (confirmed as String).length() == 0 ||
                Model.sameString(confirmed, Liftosaur.LIVE_NEW) ||
                Model.sameString(confirmed, Liftosaur.LIVE_GONE)) {
                continue;
            }
            if (current(session, keys[i] as String).length() == 0) {
                row[1] = Liftosaur.LIVE_DELETED;
            } else if (Model.sameString(confirmed, Liftosaur.LIVE_DELETED)) {
                // Logged again since an earlier mark.
                row[1] = null;
            }
            sets[keys[i]] = row;
        }
        next["sets"] = sets;
        return next;
    }

    // The records of a /history reply, null when it is none.
    function records(reply as Object?) as Array? {
        var body = reply instanceof Dictionary ? reply as Dictionary : null;
        if (body != null && body["data"] instanceof Dictionary) {
            body = body["data"] as Dictionary;
        }
        var list = body == null ? null : body["records"];
        return list instanceof Array ? list as Array : null;
    }

    // The record of the workout that started then: a record's id is its start time.
    function findRecord(list as Array?, startTime as Long) as Dictionary? {
        for (var i = 0; list != null && i < list.size(); i++) {
            var record = list[i];
            if (record instanceof Dictionary) {
                var at = Model.epochMillis((record as Dictionary)["id"]);
                if (at != null && at == startTime) {
                    return record as Dictionary;
                }
            }
        }
        return null;
    }

    // That record's Liftohistory text, null without one.
    function recordText(reply as Object?, startTime as Long) as String? {
        var record = findRecord(records(reply), startTime);
        return record != null && record["text"] instanceof String ? record["text"] as String : null;
    }

    function split(text as String, separator as String) as Array<String> {
        var result = [] as Array<String>;
        var at = text.find(separator);
        while (at != null) {
            result.add(text.substring(0, at) as String);
            text = text.substring(at + separator.length(), text.length()) as String;
            at = text.find(separator);
        }
        result.add(text);
        return result;
    }

    // The sets of "3x10 60kg, 1x8 60kg @8", -1 when it does not read as that.
    function countSets(text as String) as Number {
        var groups = split(text, ", ");
        var total = 0;
        for (var i = 0; i < groups.size(); i++) {
            var x = groups[i].find("x");
            var count = x == null || x == 0 ? null : (groups[i].substring(0, x) as String).toNumber();
            if (count == null) {
                return -1;
            }
            total += count;
        }
        return total;
    }

    // {name => working sets} of a Liftohistory record (-1: unreadable), null when the text is none.
    // A line: `Name[, Equipment] / 2x5 60kg / warmup: 1x5 30kg / target: 2x5 60kg`.
    function recordSets(text as String, names as Array) as [Dictionary, Boolean]? {
        var lines = split(text, "\n");
        var result = {};
        var others = false;
        var inside = false;
        for (var i = 0; i < lines.size(); i++) {
            var line = lines[i];
            if (!inside) {
                // Notes come before the header.
                inside = line.find("//") != 0 && line.find(" / exercises: {") != null;
                continue;
            }
            if (line.equals("}")) {
                return [result, others];
            }
            while (line.find(" ") == 0) {
                line = line.substring(1, line.length()) as String;
            }
            if (line.find("//") == 0) {
                continue;
            }
            var parts = split(line, " / ");
            var name = null;
            for (var n = 0; n < names.size(); n++) {
                var known = names[n] as String;
                if ((parts[0].equals(known) || parts[0].find(known + ", ") == 0) &&
                    (name == null || known.length() > (name as String).length())) {
                    name = known;
                }
            }
            if (name == null) {
                others = true;
                continue;
            }
            var count = parts.size() < 2 || parts[1].find("warmup: ") == 0 ||
                parts[1].find("target: ") == 0 ? 0 : countSets(parts[1]);
            var before = result[name] == null ? 0 : result[name] as Number;
            result[name] = count < 0 || before < 0 ? -1 : before + count;
        }
        return null;
    }

    // [[name, working sets the watch logged that the record lacks], ...]; empty when nothing is
    // missing. session is the watch's stored history of the workout. Only counts are compared, so
    // values corrected on the phone do not matter. Silent when it cannot be told: an unreadable
    // record or line, and an exercise without a line while the record has sets the watch does not
    // know of (swapped or added on the phone). Warmups are not compared: Liftosaur leaves an
    // exercise with only warmups out of the text, and extra ones are never sent.
    function missingSets(session as Dictionary, text as String) as Array {
        var exercises = session["exercises"] as Array;
        var names = [] as Array;
        var logged = {};
        for (var e = 0; e < exercises.size(); e++) {
            var exercise = exercises[e] as Dictionary;
            var name = exercise["name"] as String;
            var slots = exercise["slots"] as Array;
            var key = Model.sameString(exercise["loadType"], "timed") ? "durationSec" : "reps";
            var done = 0;
            for (var i = 0; i < slots.size(); i++) {
                var completed = (slots[i] as Dictionary)["completed"];
                // A set without reps is never sent.
                if (completed instanceof Dictionary && (completed as Dictionary)[key] instanceof Number &&
                    ((completed as Dictionary)[key] as Number) > 0) {
                    done++;
                }
            }
            if (logged[name] == null) {
                names.add(name);
                logged[name] = done;
            } else {
                logged[name] = (logged[name] as Number) + done;
            }
        }
        var read = recordSets(text, names);
        var result = [];
        if (read == null) {
            return result;
        }
        var there = (read as Array)[0] as Dictionary;
        var others = (read as Array)[1] as Boolean;
        for (var i = 0; i < names.size(); i++) {
            var count = there[names[i]];
            others = others || (count != null && (count as Number) > (logged[names[i]] as Number));
        }
        for (var i = 0; i < names.size(); i++) {
            var count = there[names[i]];
            if (count == null ? others : (count as Number) < 0) {
                continue;
            }
            var missing = (logged[names[i]] as Number) - (count == null ? 0 : count as Number);
            if (missing > 0) {
                result.add([names[i], missing]);
            }
        }
        return result;
    }

    // The state after a reply or a failed request ("What goes wrong" in the plan). errorCode is
    // Liftosaur's, or null.
    function nextState(state as String, responseCode as Number, errorCode as String?) as String {
        if (state.equals(Liftosaur.LIVE_OFF) || state.equals(Liftosaur.LIVE_ENDED) ||
            state.equals(Liftosaur.LIVE_DISCARD)) {
            return state;
        }
        if (responseCode == 401 || responseCode == 403) {
            return Liftosaur.LIVE_OFF;
        }
        // start_time_taken: this workout was already finished, on the phone.
        if (Model.sameString(errorCode, Liftosaur.ERR_NO_ACTIVE_WORKOUT) ||
            Model.sameString(errorCode, Liftosaur.ERR_START_TIME_TAKEN)) {
            return Liftosaur.LIVE_ENDED;
        }
        if (Model.sameString(errorCode, Liftosaur.ERR_ALREADY_ACTIVE)) {
            return Liftosaur.LIVE_WAITING;
        }
        // Too large for the watch: a set write counts as done, a start reply is asked for later.
        if (responseCode == -402 || responseCode == -403) {
            return state.equals(Liftosaur.LIVE_OPENING) ? Liftosaur.LIVE_WAITING : state;
        }
        if (responseCode == 200) {
            return state.equals(Liftosaur.LIVE_OPENING) ? Liftosaur.LIVE_OPEN : state;
        }
        // Refused sets: they go one by one.
        if (Model.sameString(errorCode, Liftosaur.ERR_SET_NOT_FOUND) ||
            Model.sameString(errorCode, Liftosaur.ERR_ENTRY_NOT_FOUND) ||
            Model.sameString(errorCode, Liftosaur.ERR_AMBIGUOUS_ENTRY) ||
            Model.sameString(errorCode, Liftosaur.ERR_MISSING_SET_INPUT)) {
            return state;
        }
        var refused = responseCode >= 400 && responseCode < 500 && responseCode != 408 &&
            responseCode != 429;
        // Everything else (no connection, timeout, 408, 429, 5xx) is tried again.
        return refused ? Liftosaur.LIVE_OFF : state;
    }

    // Logging a set saves it and vibrates: nothing for 3 s after that, and a little for the order
    // of the two.
    // A change of the phone waits this long after a key.
    const AFTER_KEY_MS = 2000;
    const AFTER_COMMIT_MS = 3200;

    // Milliseconds until live work is allowed, 0 now: not within AFTER_COMMIT_MS of the last commit, not from
    // 3 s before to 3 s after an expected vibration, not during a running timed set. now is in
    // epoch seconds; the two others are the age of the last commit and alert, null for none.
    function quietWaitMs(session as Dictionary?, now as Number, sinceCommitMs as Number?,
                         sinceAlertMs as Number?) as Number {
        var wait = 0;
        if (sinceCommitMs != null && sinceCommitMs < AFTER_COMMIT_MS) {
            wait = AFTER_COMMIT_MS - sinceCommitMs;
        }
        if (sinceAlertMs != null && sinceAlertMs < 3000 && 3000 - sinceAlertMs > wait) {
            wait = 3000 - sinceAlertMs;
        }
        if (session == null || !Model.sameString(session["status"], "active")) {
            return wait;
        }
        // Its target vibrates and its end is a commit: looked at again in a while.
        if (session["timedRun"] instanceof Dictionary && wait < 5000) {
            wait = 5000;
        }
        var rest = session["rest"];
        if (!(rest instanceof Dictionary) || !(Model.sameString(rest["state"], "running") ||
                Model.sameString(rest["state"], "expired"))) {
            return wait;
        }
        var end = rest["endsAt"] as Number;
        // The end and, for a rest of 20 s or more, the warning 10 s before it (RestClock).
        var alerts = (rest["durationSec"] as Number) >= 20 ? [end - 10, end] : [end];
        for (var i = 0; i < alerts.size(); i++) {
            var since = now - (alerts[i] as Number);
            // The tick vibrates up to a second after its time.
            if (since >= -3 && since <= 3 && (4 - since) * 1000 > wait) {
                wait = (4 - since) * 1000;
            }
        }
        return wait;
    }

    // Whether a stored value is a record the functions above can use. Never throws.
    function validRecord(value as Object?) as Boolean {
        if (!(value instanceof Dictionary)) {
            return false;
        }
        var record = value as Dictionary;
        var state = record["state"];
        var known = record["entries"];
        var sets = record["sets"];
        var stateKnown = Model.sameString(state, Liftosaur.LIVE_OFF) ||
            Model.sameString(state, Liftosaur.LIVE_WAITING) ||
            Model.sameString(state, Liftosaur.LIVE_OPENING) ||
            Model.sameString(state, Liftosaur.LIVE_OPEN) ||
            Model.sameString(state, Liftosaur.LIVE_JOINED) ||
            Model.sameString(state, Liftosaur.LIVE_ENDED) ||
            Model.sameString(state, Liftosaur.LIVE_DISCARD);
        if (!stateKnown || !Model.validId(record["id"]) ||
            !Model.validEpochMillis(record["startTime"]) ||
            !Model.validText(record["reason"], 48, true) ||
            !(known instanceof Dictionary) || (known as Dictionary).size() > Model.MAX_ENTRIES ||
            !(sets instanceof Dictionary) ||
            (sets as Dictionary).size() > Model.MAX_MAPPED_SETS) {
            return false;
        }
        var ids = (known as Dictionary).keys();
        for (var i = 0; i < ids.size(); i++) {
            var entry = (known as Dictionary)[ids[i]];
            if (!Model.validId(ids[i]) || !(entry instanceof Array) || (entry as Array).size() != 3 ||
                !Model.validText((entry as Array)[0], 64, false) ||
                !Model.inRange((entry as Array)[1], 0, Model.MAX_SETS, false) ||
                ((entry as Array)[2] != null && !Model.validPrompts((entry as Array)[2]))) {
                return false;
            }
        }
        var keys = (sets as Dictionary).keys();
        for (var i = 0; i < keys.size(); i++) {
            if (!validKey(keys[i], known as Dictionary) ||
                !validSet((sets as Dictionary)[keys[i]])) {
                return false;
            }
        }
        return true;
    }

    function validKey(key as Object?, known as Dictionary) as Boolean {
        if (!(key instanceof String)) {
            return false;
        }
        var slot = keySlot(key as String);
        var id = keyEntry(key as String);
        return slot != null && known[id] != null && slotKey(id, slot).equals(key) &&
            (Model.inRange(slot, 0, Model.MAX_SETS - 1, false) || Model.inRange(slot,
                Model.WARMUP_BASE, Model.WARMUP_BASE + Model.MAX_WARMUP_SLOTS - 1, false));
    }

    function validSet(value as Object?) as Boolean {
        if (!(value instanceof Array)) {
            return false;
        }
        var row = value as Array;
        if (row.size() < 2 || row.size() > 3 || !Model.validText(row[0], 64, false) ||
            !Model.validText(row[1], 256, true)) {
            return false;
        }
        if (row.size() == 2) {
            return true;
        }
        var plan = row[2];
        if (!(plan instanceof Dictionary)) {
            return false;
        }
        var values = plan as Dictionary;
        var rpe = values["rpe"];
        var rpeValid = rpe == null || rpe instanceof Number || rpe instanceof Float ||
            rpe instanceof Double;
        var weightValid = values["weight"] == null || Model.weightLoad100(values["weight"]) != null;
        return rpeValid && weightValid &&
            (values["logRpe"] == null || values["logRpe"] instanceof Boolean) &&
            (values["isUnilateral"] == null || values["isUnilateral"] instanceof Boolean) &&
            (values["new"] == null || values["new"] instanceof Boolean);
    }
}
