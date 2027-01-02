import Toybox.Lang;
import Toybox.Math;

module Model {
    const MAX_TEMPLATES = 8;
    // Total days over all weeks of a program (only the current week is ever synced).
    const MAX_PROGRAM_DAYS = 160;
    // Liftosaur day names of multi-week programs are "<week header> - <day header>".
    const MAX_DAY_NAME_BYTES = 128;
    const MAX_PROGRAM_WEEKS = 104;
    // Warmup slots are addressed as WARMUP_BASE + index so one slot number identifies either kind.
    const WARMUP_BASE = 100;
    const MAX_WARMUP_SLOTS = 4;
    const MAX_ENTRIES = 12;
    const MAX_SETS = 10;
    const MAX_SETS_PER_WORKOUT = 60;
    // Sets of one upload: the logged working sets plus the logged warmups. More than the planned
    // day has when sets were added on the watch (12 exercises with 4 warmups: 60 + 48). Liftosaur
    // has no limit for one /workout/sets request.
    const MAX_MAPPED_SETS = 108;
    const MAX_REPS = 100;
    const MAX_DURATION_SEC = 3600;
    const MAX_REST_SEC = 1800;
    const MAX_LOAD100 = 99975;

    function byteLength(value as String) as Number {
        return value.toUtf8Array().size();
    }

    function sameString(left as Object?, right as Object?) as Boolean {
        return left instanceof String && right instanceof String &&
            (left as String).equals(right as String);
    }

    function validId(value as Object?) as Boolean {
        if (!(value instanceof String)) {
            return false;
        }
        var id = value as String;
        var bytes = id.toUtf8Array();
        if (bytes.size() < 1 || bytes.size() > 40) {
            return false;
        }
        for (var i = 0; i < bytes.size(); i++) {
            var char = bytes[i];
            if (!(char >= 97 && char <= 122) &&
                !(char >= 48 && char <= 57) && char != 45) {
                return false;
            }
        }
        return true;
    }

    function validText(value as Object?, maxBytes as Number, nullable as Boolean) as Boolean {
        if (value == null) {
            return nullable;
        }
        return value instanceof String && byteLength(value as String) <= maxBytes;
    }

    function validNonblankText(value as Object?, maxBytes as Number) as Boolean {
        if (!validText(value, maxBytes, false)) {
            return false;
        }
        var bytes = (value as String).toUtf8Array();
        for (var i = 0; i < bytes.size(); i++) {
            if (bytes[i] > 32 && bytes[i] != 127) {
                return true;
            }
        }
        return false;
    }

    function validProgramId(value as Object?) as Boolean {
        return validNonblankText(value, 64);
    }

    function inRange(value as Object?, min as Number, max as Number, nullable as Boolean) as Boolean {
        if (value == null) {
            return nullable;
        }
        return value instanceof Number && value >= min && value <= max;
    }

    function validKg(value as Object?) as Boolean {
        return (value instanceof Number || value instanceof Float || value instanceof Double) &&
            (value as Numeric) >= 0 && (value as Numeric) <= MAX_LOAD100 / 100.0;
    }

    function load100(value as Object?) as Number? {
        if (!validKg(value)) {
            return null;
        }
        return Math.round((value as Numeric) * 100.0).toNumber();
    }

    function validLoadType(value as Object?) as Boolean {
        return sameString(value, "weight") || sameString(value, "assistance") ||
            sameString(value, "bodyweight") || sameString(value, "timed");
    }

    // The slot dictionary for a working (0..) or warmup (WARMUP_BASE..) slot number, else null.
    function slotAt(exercise as Dictionary, slot as Number) as Dictionary? {
        var warmup = slot >= WARMUP_BASE;
        var list = exercise[warmup ? "warmupSlots" : "slots"];
        var index = warmup ? slot - WARMUP_BASE : slot;
        if (slot < 0 || !(list instanceof Array) || index >= (list as Array).size()) {
            return null;
        }
        return (list as Array)[index] as Dictionary;
    }

    const KIND_WEIGHT = 0;
    const KIND_BODYWEIGHT = 1;
    const KIND_TIMED = 2;

    // Load type as a number, so a per-set check compares numbers, not strings (-1 = unknown).
    function loadKind(type as Object?) as Number {
        return sameString(type, "weight") ? KIND_WEIGHT : (sameString(type, "bodyweight") ?
            KIND_BODYWEIGHT : (sameString(type, "timed") ? KIND_TIMED : -1));
    }

    // A planned set of a routine or session, with the load type as loadKind (for loops over sets).
    function validPlanTargetKind(target as Object?, kind as Number) as Boolean {
        if (!(target instanceof Dictionary)) {
            return false;
        }
        var set = target as Dictionary;
        // Sets that ask for an RPE: logRpe, with the program's target RPE x10 when it has one.
        if ((set["logRpe"] != null && !(set["logRpe"] instanceof Boolean)) ||
            !inRange(set["rpe10"], 10, 100, true) ||
            !inRange(set["restSec"], 0, MAX_REST_SEC, true) ||
            (set["amrap"] != null && !(set["amrap"] instanceof Boolean))) {
            return false;
        }
        if (kind == KIND_TIMED) {
            return set["load100"] == null && set["reps"] == 1 &&
                inRange(set["durationSec"], 1, MAX_DURATION_SEC, false);
        }
        if (set["durationSec"] != null || !inRange(set["reps"], 1, MAX_REPS, true) ||
            (set["minReps"] != null && !(set["reps"] instanceof Number &&
                inRange(set["minReps"], 1, MAX_REPS, false) &&
                (set["minReps"] as Number) < (set["reps"] as Number)))) {
            return false;
        }
        return kind == KIND_BODYWEIGHT ? set["load100"] == null :
            kind == KIND_WEIGHT && inRange(set["load100"], 0, MAX_LOAD100, false);
    }

    function validWarmupTarget(target as Object?) as Boolean {
        if (!(target instanceof Dictionary)) {
            return false;
        }
        var set = target as Dictionary;
        var repsValid = inRange(set["reps"], 1, MAX_REPS, true);
        var durationValid = inRange(set["durationSec"], 1, MAX_DURATION_SEC, true);
        return repsValid && inRange(set["restSec"], 0, MAX_REST_SEC, true) &&
            inRange(set["load100"], 0, MAX_LOAD100, true) && durationValid &&
            (set["durationSec"] == null || set["reps"] == 1);
    }

    // Automatic weight step in hundredths: 2.5 kg or 5 lb. The Liftosaur data NextSet reads has no
    // rounding or increment field, so this is the default; stored per-exercise overrides
    // (config.incrementOverrides) still win.
    function defaultIncrement100(unit as String?) as Number {
        return sameString(unit, "lb") ? 500 : 250;
    }

    // Liftosaur weight strings: "100kg" or "225lb". The value stays in its own unit (load100 =
    // hundredths of that unit); weightUnit tells which.
    function weightLoad100(weight as Object?) as Number? {
        if (weightUnit(weight) == null) {
            return null;
        }
        var value = weight as String;
        var amount = value.substring(0, value.length() - 2).toDouble();
        return validKg(amount) ? load100(amount) : null;
    }

    // Weight of a Liftosaur plan set in hundredths of its unit. Liftosaur sends weight: null for a
    // set the program gives no weight (`Pull Up / 3x8`); that is a bodyweight set, 0. Null again
    // only when the value is present but unreadable.
    function planLoad100(weight as Object?) as Number? {
        return weight == null ? 0 : weightLoad100(weight);
    }

    function weightUnit(weight as Object?) as String? {
        if (!(weight instanceof String) || (weight as String).length() < 3) {
            return null;
        }
        var value = weight as String;
        var suffix = value.substring(value.length() - 2, value.length());
        return sameString(suffix, "kg") || sameString(suffix, "lb") ? suffix : null;
    }

    // Prompted state variables: [{"name", "value"}] as the program advertises them (at most four).
    function validPrompts(value as Object?) as Boolean {
        if (!(value instanceof Array) || (value as Array).size() > 4) {
            return false;
        }
        for (var i = 0; i < (value as Array).size(); i++) {
            var item = (value as Array)[i];
            if (!(item instanceof Dictionary) || !validNonblankText(item["name"], 24) ||
                !validVarValue(item["value"])) {
                return false;
            }
        }
        return true;
    }

    // Answers to prompted variables: name -> value (number, or a string such as "225lb").
    function validUserVars(value as Object?) as Boolean {
        if (!(value instanceof Dictionary) || (value as Dictionary).size() > 4) {
            return false;
        }
        var keys = (value as Dictionary).keys();
        for (var i = 0; i < keys.size(); i++) {
            if (!validNonblankText(keys[i], 24) || !validVarValue((value as Dictionary)[keys[i]])) {
                return false;
            }
        }
        return true;
    }

    function validVarValue(value as Object?) as Boolean {
        return value instanceof Number || value instanceof Float || value instanceof Double ||
            validNonblankText(value, 16);
    }

    function validUnit(unit as Object?) as Boolean {
        return sameString(unit, "kg") || sameString(unit, "lb");
    }

    // Kilograms for FIT fields, which are always kg.
    function toKg(amount as Float, unit as Object?) as Float {
        return sameString(unit, "lb") ? amount * 0.45359237 : amount;
    }

    // Cuts text to at most max characters (whole characters).
    function fit(text as String, max as Number) as String {
        return text.length() <= max ? text : text.substring(0, max) as String;
    }

    // Short name for a problem text; works for any value.
    function nameTag(value as Object?) as String {
        return value instanceof String && (value as String).length() > 0 ?
            fit(value as String, 20) : "Exercise";
    }

    // Why a Liftosaur set is not usable, or null. Strings are built only on failure.
    function liftosaurSetProblem(set as Object?) as String? {
        if (!(set instanceof Dictionary)) {
            return "set is not an object";
        }
        var item = set as Dictionary;
        var rawReps = item["reps"];
        var timer = item["setTimer"];
        if (!validNonblankText(item["setId"], 64)) {
            return "set has no id";
        }
        if (!(item["isWarmup"] == null || item["isWarmup"] instanceof Boolean)) {
            return "bad isWarmup";
        }
        if (rawReps != null && !(rawReps instanceof Number)) {
            return "reps out of range";
        }
        var reps = rawReps instanceof Number ? rawReps : item["minReps"];
        if (!inRange(reps, 1, MAX_REPS, true)) {
            return "reps out of range";
        }
        if (planLoad100(item["weight"]) == null) {
            return "bad weight";
        }
        if (!inRange(item["timer"], 0, MAX_REST_SEC, true)) {
            return "rest out of range";
        }
        if (!inRange(timer, 1, MAX_DURATION_SEC, true)) {
            return "timer out of range";
        }
        if (!(item["isUnilateral"] == null || item["isUnilateral"] instanceof Boolean)) {
            return "bad isUnilateral";
        }
        return null;
    }

    // A Liftosaur set NextSet runs as a timed hold: a set timer and one rep. A set timer with more
    // reps (EMOM: "5x5 135lb 60s|0s auto") is a work window; it is logged as a weight/reps set.
    function timedSet(set as Dictionary) as Boolean {
        var reps = set["reps"] instanceof Number ? set["reps"] : set["minReps"];
        return set["setTimer"] instanceof Number && reps == 1;
    }

    // Why a Liftosaur exercise entry is not usable, or null ("Name: reason").
    function liftosaurEntryProblem(entry as Object?) as String? {
        if (!(entry instanceof Dictionary)) {
            return "exercise is not an object";
        }
        var item = entry as Dictionary;
        var sets = item["sets"];
        var warmups = item["warmupSets"];
        var tag = nameTag(item["name"]);
        var reason = null;
        if (!validNonblankText(item["entryId"], 64)) {
            reason = "no entry id";
        } else if (item["exerciseId"] != null && !validNonblankText(item["exerciseId"], 64)) {
            reason = "bad exercise id";
        } else if (!validNonblankText(item["name"], 64)) {
            reason = "bad exercise name";
        } else if (!validText(item["equipment"], 48, true) ||
            !validText(item["superset"], 24, true)) {
            reason = "bad equipment or superset";
        } else if (!(sets instanceof Array)) {
            // An empty list is fine: an exercise without sets is left out of the routine.
            reason = "sets is not a list";
        } else if ((sets as Array).size() > MAX_SETS) {
            reason = (sets as Array).size().toString() + " sets (max " + MAX_SETS.toString() + ")";
        } else if (warmups != null && !(warmups instanceof Array)) {
            reason = "bad warmups";
        } else if (warmups != null && (warmups as Array).size() > MAX_SETS) {
            reason = (warmups as Array).size().toString() + " warmups (max " +
                MAX_SETS.toString() + ")";
        }
        if (reason != null) {
            return tag + ": " + reason;
        }
        var values = sets as Array;
        var timed = null;
        for (var i = 0; i < values.size(); i++) {
            var problem = liftosaurSetProblem(values[i]);
            if (problem != null) {
                return tag + ": " + problem;
            }
            var isTimed = timedSet(values[i] as Dictionary);
            if (timed != null && timed != isTimed) {
                return tag + ": mixes timed and normal sets";
            }
            timed = isTimed;
        }
        if (warmups instanceof Array) {
            values = warmups as Array;
            for (var i = 0; i < values.size(); i++) {
                var problem = liftosaurSetProblem(values[i]);
                if (problem != null) {
                    return tag + ": warmup " + problem;
                }
            }
        }
        return null;
    }

    // Why a Liftosaur workout reply is not usable, or null ("W1 D2 Squat: reason").
    function liftosaurWorkoutProblem(reply as Object?) as String? {
        if (!(reply instanceof Dictionary)) {
            return "Reply is not an object";
        }
        var envelope = reply as Dictionary;
        var data = envelope["data"] instanceof Dictionary ? envelope["data"] as Dictionary : envelope;
        var workout = data["workout"] instanceof Dictionary ? data["workout"] as Dictionary : data;
        var day = workout["dayData"];
        var entries = workout["entries"];
        if (!validProgramId(workout["programId"])) {
            return "Reply has no valid program id";
        }
        if (!(day instanceof Dictionary) || !inRange((day as Dictionary)["week"], 1, 1000, false) ||
            !inRange((day as Dictionary)["dayInWeek"], 1, 1000, false)) {
            return "Reply has no week or day";
        }
        var prefix = "W" + (day as Dictionary)["week"].toString() + " D" +
            (day as Dictionary)["dayInWeek"].toString();
        if (!validNonblankText(workout["dayName"], MAX_DAY_NAME_BYTES)) {
            return prefix + ": day has no name";
        }
        if (!(entries instanceof Array) || (entries as Array).size() < 1) {
            return prefix + ": no exercises";
        }
        if ((entries as Array).size() > MAX_ENTRIES) {
            return prefix + ": " + (entries as Array).size().toString() + " exercises (max " +
                MAX_ENTRIES.toString() + ")";
        }
        var totalSets = 0;
        var setIds = {};
        var values = entries as Array;
        for (var i = 0; i < values.size(); i++) {
            var problem = liftosaurEntryProblem(values[i]);
            if (problem != null) {
                return fit(prefix + " " + problem, 60);
            }
            var entry = values[i] as Dictionary;
            totalSets += (entry["sets"] as Array).size();
            if (entry["warmupSets"] instanceof Array) {
                totalSets += (entry["warmupSets"] as Array).size();
            }
            var sourceArrays = [entry["sets"], entry["warmupSets"]];
            for (var a = 0; a < sourceArrays.size(); a++) {
                if (!(sourceArrays[a] instanceof Array)) {
                    continue;
                }
                var sourceSets = sourceArrays[a] as Array;
                for (var s = 0; s < sourceSets.size(); s++) {
                    var setId = (sourceSets[s] as Dictionary)["setId"];
                    // A string: liftosaurEntryProblem accepted the set.
                    if (setIds.hasKey(setId as String)) {
                        return prefix + ": duplicate set id";
                    }
                    setIds[setId as String] = true;
                }
            }
        }
        if (totalSets > MAX_SETS_PER_WORKOUT) {
            return prefix + ": " + totalSets.toString() + " sets (max " +
                MAX_SETS_PER_WORKOUT.toString() + ")";
        }
        return null;
    }

    function validLiftosaurWorkout(reply as Object?) as Boolean {
        return liftosaurWorkoutProblem(reply) == null;
    }

    // An open workout from Liftosaur for live/upload mapping: like validLiftosaurWorkout without
    // the watch's own exercise and set caps, because the phone can add exercises beyond them.
    function validLiveWorkout(reply as Object?) as Boolean {
        if (!(reply instanceof Dictionary)) {
            return false;
        }
        var envelope = reply as Dictionary;
        var data = envelope["data"] instanceof Dictionary ? envelope["data"] as Dictionary : envelope;
        var workout = data["workout"] instanceof Dictionary ? data["workout"] : data;
        if (!(workout instanceof Dictionary)) {
            return false;
        }
        var item = workout as Dictionary;
        var day = item["dayData"];
        var entries = item["entries"];
        if (!validProgramId(item["programId"]) || !(day instanceof Dictionary) ||
            !inRange((day as Dictionary)["week"], 1, 1000, false) ||
            !inRange((day as Dictionary)["dayInWeek"], 1, 1000, false) ||
            !validNonblankText(item["dayName"], MAX_DAY_NAME_BYTES) ||
            !(entries instanceof Array)) {
            return false;
        }
        var setIds = {};
        var values = entries as Array;
        for (var i = 0; i < values.size(); i++) {
            if (!(values[i] instanceof Dictionary)) {
                return false;
            }
            var entry = values[i] as Dictionary;
            var sets = entry["sets"];
            var warmups = entry["warmupSets"];
            if (!validNonblankText(entry["entryId"], 64) ||
                !validNonblankText(entry["name"], 64) ||
                !(sets instanceof Array) ||
                (warmups != null && !(warmups instanceof Array))) {
                return false;
            }
            var lists = [sets, warmups];
            for (var a = 0; a < lists.size(); a++) {
                if (!(lists[a] instanceof Array)) {
                    continue;
                }
                var rows = lists[a] as Array;
                for (var s = 0; s < rows.size(); s++) {
                    if (liftosaurSetProblem(rows[s]) != null) {
                        return false;
                    }
                    var setId = (rows[s] as Dictionary)["setId"] as String;
                    if (setIds.hasKey(setId)) {
                        return false;
                    }
                    setIds[setId] = true;
                }
            }
        }
        return true;
    }

    function validTemplate(template as Object?) as Boolean {
        if (!(template instanceof Dictionary)) {
            return false;
        }
        var entries = template["entries"];
        if (!validId(template["id"]) || !validNonblankText(template["name"], MAX_DAY_NAME_BYTES) ||
            !inRange(template["revision"], 1, 2147483647, false) ||
            !validProgramId(template["programId"]) ||
            !inRange(template["week"], 1, 1000, false) ||
            !inRange(template["dayInWeek"], 1, 1000, false) ||
            !(entries instanceof Array) || entries.size() < 1 || entries.size() > MAX_ENTRIES) {
            return false;
        }
        var total = 0;
        var ids = [];
        for (var i = 0; i < entries.size(); i++) {
            var entry = entries[i];
            if (!(entry instanceof Dictionary)) {
                return false;
            }
            var item = entry as Dictionary;
            var type = item["loadType"];
            var kind = loadKind(type);
            var count = item["workingSetCount"];
            var targets = item["setTargets"];
            var warmups = item["warmups"];
            if (!validId(item["entryId"]) || !validId(item["exerciseId"]) ||
                !validNonblankText(item["liftosaurEntryId"], 64) ||
                !validNonblankText(item["name"], 64) ||
                !validText(item["equipment"], 48, true) ||
                !validText(item["superset"], 24, true) ||
                !(item["unilateral"] instanceof Boolean) ||
                (item["askLoad"] != null && !(item["askLoad"] instanceof Boolean)) ||
                (item["askReps"] != null && !(item["askReps"] instanceof Boolean)) ||
                kind < 0 ||
                !(kind == KIND_WEIGHT ? validUnit(item["unit"]) &&
                    inRange(item["increment100"], 25, 10000, false) &&
                    (item["increment100"] as Number) % 25 == 0 :
                    item["unit"] == null && item["increment100"] == null) ||
                !inRange(item["restSec"], 0, MAX_REST_SEC, true) ||
                !inRange(count, 1, MAX_SETS, false) ||
                !(targets instanceof Array) || (targets as Array).size() != count ||
                (warmups != null && (!(warmups instanceof Array) ||
                    (warmups as Array).size() > MAX_SETS))) {
                return false;
            }
            for (var j = 0; j < ids.size(); j++) {
                if (sameString(ids[j], item["entryId"])) {
                    return false;
                }
            }
            ids.add(item["entryId"]);
            total += count as Number;
            var setTargets = targets as Array;
            for (var s = 0; s < setTargets.size(); s++) {
                if (!validPlanTargetKind(setTargets[s], kind)) {
                    return false;
                }
            }
            if (warmups instanceof Array) {
                var warmupSets = warmups as Array;
                for (var w = 0; w < warmupSets.size(); w++) {
                    if (!validWarmupTarget(warmupSets[w])) {
                        return false;
                    }
                }
            }
            if (!validText(item["notes"], 160, true) ||
                (item["prompts"] != null && !validPrompts(item["prompts"]))) {
                return false;
            }
        }
        return total <= MAX_SETS_PER_WORKOUT;
    }

    function validEpochMillis(value as Object?) as Boolean {
        if (!(value instanceof Long)) {
            return false;
        }
        var millis = value as Long;
        return !(millis < "0".toLong()) && !(millis > "4102444800000".toLong());
    }

    function epochMillis(value as Object?) as Long? {
        if (value instanceof Long) {
            return validEpochMillis(value) ? value as Long : null;
        }
        if (!(value instanceof Number || value instanceof Double)) {
            return null;
        }
        var numeric = value as Numeric;
        if (numeric < 0 || numeric > 4102444800000.0) {
            return null;
        }
        var millis = numeric.toLong();
        return (millis as Numeric) == numeric ? millis : null;
    }

    function validAppendId(value as Object?) as Boolean {
        if (!(value instanceof String) || (value as String).length() != 6) {
            return false;
        }
        var bytes = (value as String).toUtf8Array();
        for (var i = 0; i < bytes.size(); i++) {
            var code = bytes[i];
            if (code < 97 || code > 122) {
                return false;
            }
        }
        return true;
    }

    function validMappedSet(set as Object?) as Boolean {
        return set instanceof Dictionary && validMappedIds(set as Dictionary) &&
            validMappedValues((set as Dictionary)["completed"]);
    }

    // The two halves of validMappedSet: the mapping checks each once per set.
    function validMappedIds(item as Dictionary) as Boolean {
        return validText(item["entryId"], 64, false) && validText(item["setId"], 64, false) &&
            (item["append"] == null || item["append"] instanceof Boolean) &&
            (item["append"] != true || validAppendId(item["setId"]));
    }

    function validMappedValues(completed as Object?) as Boolean {
        if (!(completed instanceof Dictionary)) {
            return false;
        }
        var values = completed as Dictionary;
        return inRange(values["reps"], 1, MAX_REPS, false) &&
            weightLoad100(values["weight"]) != null &&
            inRange(values["setTimer"], 1, MAX_DURATION_SEC, true) &&
            inRange(values["setTimerLeft"], 1, MAX_DURATION_SEC, true) &&
            inRange(values["repsLeft"], 1, MAX_REPS, true) &&
            (values["setTimer"] == null || values["reps"] == 1) &&
            (values["setTimerLeft"] == null || values["setTimer"] != null);
    }

    // A row that opens a set again ("completed" => null): a deletion after it was sent live.
    function validReopenSet(set as Object?) as Boolean {
        if (!(set instanceof Dictionary)) {
            return false;
        }
        var item = set as Dictionary;
        return item.hasKey("completed") && item["completed"] == null && item["append"] != true &&
            validMappedIds(item);
    }

    function validJobWarmups(warmups as Object?, type as Object?, job as Dictionary) as Boolean {
        if (warmups == null) {
            return true;
        }
        if (!(warmups instanceof Array) || (warmups as Array).size() > MAX_WARMUP_SLOTS) {
            return false;
        }
        var rows = warmups as Array;
        for (var w = 0; w < rows.size(); w++) {
            if (!(rows[w] instanceof Dictionary)) {
                return false;
            }
            var row = rows[w] as Dictionary;
            if (!inRange(row["index"], 0, MAX_WARMUP_SLOTS - 1, false) ||
                !inRange(row["reps"], 1, MAX_REPS, false) || !validKg(row["kg"]) ||
                !inRange(row["timeSec"], 1, MAX_DURATION_SEC, true) ||
                (row["timeSec"] instanceof Number) != sameString(type, "timed") ||
                !inRange(row["completedAt"], job["start"] as Number, job["end"] as Number, false)) {
                return false;
            }
        }
        return true;
    }

    function validExtraWarmups(extras as Object?) as Boolean {
        if (extras == null) {
            return true;
        }
        if (!(extras instanceof Array) || (extras as Array).size() > MAX_ENTRIES) {
            return false;
        }
        for (var i = 0; i < (extras as Array).size(); i++) {
            if (!validNonblankText((extras as Array)[i], 72)) {
                return false;
            }
        }
        return true;
    }

    // Names of exercises the upload could not match in Liftosaur's workout.
    function validMissed(names as Object?) as Boolean {
        if (names == null) {
            return true;
        }
        if (!(names instanceof Array) || (names as Array).size() > MAX_ENTRIES) {
            return false;
        }
        for (var i = 0; i < (names as Array).size(); i++) {
            if (!validNonblankText((names as Array)[i], 64)) {
                return false;
            }
        }
        return true;
    }

    // What UploadLogic.mapChecked adds to a valid job, without walking the job again (that and
    // the mapping do not fit one callback): every mapped set already passed both halves of
    // validMappedSet.
    function validMappedJob(job as Dictionary) as Boolean {
        if (((job["setsBody"] as Dictionary)["sets"] as Array).size() > MAX_MAPPED_SETS ||
            !validExtraWarmups(job["extraWarmups"]) || !validMissed(job["missed"])) {
            return false;
        }
        // The append ids may have been replaced: still unique.
        var appendIds = {};
        var exercises = job["exercises"] as Array;
        for (var i = 0; i < exercises.size(); i++) {
            var sets = (exercises[i] as Dictionary)["sets"] as Array;
            for (var s = 0; s < sets.size(); s++) {
                var appendId = (sets[s] as Dictionary)["appendId"];
                if (appendId != null) {
                    if (!validAppendId(appendId) || appendIds.hasKey(appendId as String)) {
                        return false;
                    }
                    appendIds[appendId as String] = true;
                }
            }
        }
        return true;
    }

    function validUpload(payload as Object?) as Boolean {
        if (!(payload instanceof Dictionary)) {
            return false;
        }
        var job = payload as Dictionary;
        var routine = job["routine"];
        var exercises = job["exercises"];
        var substitutions = job["substitutions"];
        var state = job["state"];
        if (!validId(job["sessionId"]) || !(routine instanceof Dictionary) ||
            !validProgramId((routine as Dictionary)["programId"]) ||
            !inRange((routine as Dictionary)["week"], 1, 1000, false) ||
            !inRange((routine as Dictionary)["dayInWeek"], 1, 1000, false) ||
            !validNonblankText((routine as Dictionary)["name"], MAX_DAY_NAME_BYTES) ||
            !inRange(job["start"], 0, 2147483647, false) ||
            !inRange(job["end"], job["start"] as Number, 2147483647, false) ||
            !validEpochMillis(job["startTime"]) || !validEpochMillis(job["endTime"]) ||
            (job["endTime"] as Long) < (job["startTime"] as Long) ||
            !(sameString(state, Liftosaur.STATE_START) || sameString(state, Liftosaur.STATE_SETS) ||
                sameString(state, Liftosaur.STATE_FINISH) || sameString(state, Liftosaur.STATE_BLOCKED) ||
                sameString(state, Liftosaur.STATE_DONE)) ||
            !validText(job["lastError"], 48, true) ||
            !(job["live"] == null || job["live"] instanceof Boolean) ||
            !(job["linked"] == null || job["linked"] instanceof Boolean) ||
            !(job["phoneDone"] == null || job["phoneDone"] instanceof Boolean) ||
            (job["joinedStart"] != null && (!validEpochMillis(job["joinedStart"]) ||
                (job["joinedStart"] as Long) > (job["endTime"] as Long))) ||
            !(exercises instanceof Array) || (exercises as Array).size() < 1 ||
            (exercises as Array).size() > MAX_ENTRIES ||
            (substitutions != null && (!(substitutions instanceof Array) ||
                (substitutions as Array).size() > MAX_ENTRIES))) {
            return false;
        }
        if ((job["startTime"] as Long) != (job["start"] as Number).toLong() * 1000 ||
            (job["endTime"] as Long) != (job["end"] as Number).toLong() * 1000) {
            return false;
        }
        var totalSets = 0;
        var appendIds = {};
        var items = exercises as Array;
        for (var i = 0; i < items.size(); i++) {
            if (!(items[i] instanceof Dictionary)) {
                return false;
            }
            var exercise = items[i] as Dictionary;
            var sets = exercise["sets"];
            var type = exercise["loadType"];
            var warmups = exercise["warmups"];
            // No working set is fine only next to logged warmups.
            var warmedUp = warmups instanceof Array && (warmups as Array).size() > 0;
            if (!validId(exercise["entryId"]) ||
                !validText(exercise["liftosaurEntryId"], 64, true) ||
                !validNonblankText(exercise["name"], 64) ||
                !(sameString(type, "weight") || sameString(type, "assistance") ||
                    sameString(type, "bodyweight") ||
                    sameString(type, "timed")) ||
                !(exercise["unilateral"] instanceof Boolean) ||
                (exercise["unit"] != null && !validUnit(exercise["unit"])) ||
                (exercise["userVars"] != null && !validUserVars(exercise["userVars"])) ||
                !inRange(exercise["plannedSetCount"], 1, MAX_SETS, false) ||
                !(sets instanceof Array) || (sets as Array).size() < 1 && !warmedUp ||
                (sets as Array).size() > MAX_SETS) {
                return false;
            }
            var previousSet = 0;
            var values = sets as Array;
            for (var s = 0; s < values.size(); s++) {
                if (!(values[s] instanceof Dictionary)) {
                    return false;
                }
                var set = values[s] as Dictionary;
                var timed = set["timeSec"] instanceof Number;
                var appendId = set["appendId"];
                if (!inRange(set["set"], 1, MAX_SETS, false) ||
                    (set["set"] as Number) <= previousSet ||
                    (timed != sameString(type, "timed")) ||
                    !inRange(set["reps"], 1, MAX_REPS, false) ||
                    !validKg(set["kg"]) ||
                    !inRange(set["rpe10"], 10, 100, true) ||
                    !inRange(set["timeLeftSec"], 1, MAX_DURATION_SEC, true) ||
                    !inRange(set["timeSec"], 1, MAX_DURATION_SEC, true) ||
                    !inRange(set["activeSec"], 0, MAX_DURATION_SEC, true) ||
                    !inRange(set["completedAt"], job["start"] as Number,
                        job["end"] as Number, false) ||
                    (appendId != null && !validAppendId(appendId)) ||
                    ((set["set"] as Number) > (exercise["plannedSetCount"] as Number)) !=
                        (appendId != null) ||
                    (timed ? set["reps"] != 1 || (set["kg"] as Numeric) != 0 ||
                        (set["activeSec"] instanceof Number &&
                            (set["activeSec"] as Number) > (set["timeSec"] as Number)) :
                        (set["timeSec"] != null || sameString(type, "timed") ||
                            !sameString(type, "bodyweight") &&
                                !sameString(type, "weight") && !sameString(type, "assistance") ||
                            sameString(type, "bodyweight") && (set["kg"] as Numeric) != 0))) {
                    return false;
                }
                if (appendId != null) {
                    if (appendIds.hasKey(appendId as String)) {
                        return false;
                    }
                    appendIds[appendId as String] = true;
                }
                previousSet = set["set"] as Number;
            }
            totalSets += values.size();
            if (!validJobWarmups(warmups, type, job)) {
                return false;
            }
        }
        if (!validExtraWarmups(job["extraWarmups"]) || !validMissed(job["missed"])) {
            return false;
        }
        if (totalSets < 1 || totalSets > MAX_SETS_PER_WORKOUT) {
            return false;
        }
        if (substitutions instanceof Array) {
            var changes = substitutions as Array;
            for (var i = 0; i < changes.size(); i++) {
                if (!(changes[i] instanceof Dictionary) ||
                    !validNonblankText((changes[i] as Dictionary)["from"], 64) ||
                    !validNonblankText((changes[i] as Dictionary)["to"], 64)) {
                    return false;
                }
            }
        }
        var setsBody = job["setsBody"];
        if ((sameString(state, Liftosaur.STATE_SETS) || sameString(state, Liftosaur.STATE_FINISH)) &&
            !(setsBody instanceof Dictionary)) {
            return false;
        }
        if (sameString(state, Liftosaur.STATE_DONE) && setsBody != null) {
            return false;
        }
        if (setsBody instanceof Dictionary) {
            var mapped = (setsBody as Dictionary)["sets"];
            if (!(mapped instanceof Array) || (mapped as Array).size() > MAX_MAPPED_SETS) {
                return false;
            }
            var mappedSets = mapped as Array;
            for (var i = 0; i < mappedSets.size(); i++) {
                if (!validMappedSet(mappedSets[i]) && !validReopenSet(mappedSets[i])) {
                    return false;
                }
            }
        }
        return true;
    }

    function validStoredSession(session as Object?, history as Boolean) as Boolean {
        if (!(session instanceof Dictionary)) {
            return false;
        }
        var record = session as Dictionary;
        var status = record["status"];
        if (!history && (sameString(status, "completed") || sameString(status, "aborted")) &&
            !(record["exercises"] instanceof Array)) {
            return validId(record["id"]) && inRange(record["sessionSeq"], 1, 2147483647, false) &&
                inRange(record["endedAt"], 0, 2147483647, false);
        }
        if (!(sameString(status, "active") ||
              sameString(status, "finalizing") ||
              (history && (sameString(status, "completed") || sameString(status, "aborted")))) ||
            !validId(record["id"]) || !inRange(record["sessionSeq"], 1, 2147483647, false) ||
            !validId(record["templateId"]) ||
            !inRange(record["templateRevision"], 1, 2147483647, false) ||
            !validNonblankText(record["templateName"], MAX_DAY_NAME_BYTES) ||
            !inRange(record["startedAt"], 0, 2147483647, false) ||
            !(record["exercises"] instanceof Array)) {
            return false;
        }
        if (record["endedAt"] != null && !inRange(record["endedAt"], 0, 2147483647, false)) {
            return false;
        }
        if (record["completionKind"] != null &&
            !sameString(record["completionKind"], "full") &&
            !sameString(record["completionKind"], "partial")) {
            return false;
        }
        if (record["fitSegments"] != null && !inRange(record["fitSegments"], 0, 1000, false)) {
            return false;
        }
        if (record["fitUnknownSegments"] != null &&
            !inRange(record["fitUnknownSegments"], 0, 1000, false)) {
            return false;
        }
        var fitState = record["fitState"];
        if (fitState != null && !(sameString(fitState, "recording") ||
            sameString(fitState, "paused") || sameString(fitState, "segment_saved") ||
            sameString(fitState, "interrupted") || sameString(fitState, "failed") ||
            sameString(fitState, "saving") || sameString(fitState, "saved") ||
            sameString(fitState, "unknown") || sameString(fitState, "discarded") ||
            sameString(fitState, "discard_failed") ||
            sameString(fitState, "discarding") || sameString(fitState, "off"))) {
            return false;
        }
        if (sameString(status, "finalizing")) {
            if (!(sameString(record["finishOutcome"], "completed") ||
                  sameString(record["finishOutcome"], "aborted")) ||
                !inRange(record["endedAt"], 0, 2147483647, false)) {
                return false;
            }
        } else if (history &&
            (!inRange(record["endedAt"], 0, 2147483647, false) ||
             !inRange(record["elapsedSec"], 0, 2147483647, false) ||
             !inRange(record["activeSec"], 0, 2147483647, false))) {
            return false;
        }
        if (record["pausedSec"] != null && !inRange(record["pausedSec"], 0, 2147483647, false)) {
            return false;
        }
        if (record["recoveryGapSec"] != null &&
            !inRange(record["recoveryGapSec"], 0, 2147483647, false)) {
            return false;
        }
        if (record["lastCheckpointAt"] != null &&
            !inRange(record["lastCheckpointAt"], 0, 2147483647, false)) {
            return false;
        }
        if (record["lastEntry"] != null &&
            !inRange(record["lastEntry"], 1, 2147483647, false)) {
            return false;
        }
        var hasProgramId = record["programId"] != null;
        var hasWeek = record["week"] != null;
        var hasDay = record["dayInWeek"] != null;
        if ((hasProgramId || hasWeek || hasDay) &&
            !(validProgramId(record["programId"]) && inRange(record["week"], 1, 1000, false) &&
                inRange(record["dayInWeek"], 1, 1000, false))) {
            return false;
        }
        if (record["substitutions"] != null) {
            var substitutions = record["substitutions"];
            if (!(substitutions instanceof Array) || (substitutions as Array).size() > MAX_ENTRIES) {
                return false;
            }
            var changes = substitutions as Array;
            for (var s = 0; s < changes.size(); s++) {
                if (!(changes[s] instanceof Dictionary) ||
                    !validNonblankText((changes[s] as Dictionary)["from"], 64) ||
                    !validNonblankText((changes[s] as Dictionary)["to"], 64)) {
                    return false;
                }
            }
        }

        var exercises = record["exercises"] as Array;
        if (exercises.size() < 1 || exercises.size() > MAX_ENTRIES) {
            return false;
        }
        var totalSlots = 0;
        var entryIds = [];
        for (var i = 0; i < exercises.size(); i++) {
            var exercise = exercises[i];
            if (!(exercise instanceof Dictionary)) {
                return false;
            }
            var item = exercise as Dictionary;
            var type = item["loadType"];
            var kind = loadKind(type);
            var planned = item["plannedSetCount"];
            var slots = item["slots"];
            if (!validId(item["entryId"]) || !validId(item["exerciseId"]) ||
                (item["liftosaurEntryId"] != null &&
                    !validNonblankText(item["liftosaurEntryId"], 64)) ||
                !validNonblankText(item["name"], 64) || !validLoadType(type) ||
                !(sameString(type, "weight") || sameString(type, "assistance") ?
                    validUnit(item["loadUnit"]) : item["loadUnit"] == null) ||
                !validText(item["equipment"], 48, true) ||
                !validText(item["superset"], 24, true) ||
                (item["unilateral"] != null && !(item["unilateral"] instanceof Boolean)) ||
                (item["askLoad"] != null && !(item["askLoad"] instanceof Boolean)) ||
                (item["askReps"] != null && !(item["askReps"] instanceof Boolean)) ||
                !inRange(planned, 1, MAX_SETS, false) ||
                !(slots instanceof Array) || (slots as Array).size() != planned ||
                !(item["closedEarly"] instanceof Boolean) ||
                !inRange(item["restSec"], 0, MAX_REST_SEC, true) ||
                !inRange(item["weightIncrement100"], 25, 10000, true) ||
                !inRange(item["targetRepsMin"], 1, MAX_REPS, true) ||
                !inRange(item["targetRepsMax"], 1, MAX_REPS, true) ||
                !inRange(item["targetDurationSec"], 1, MAX_DURATION_SEC, true) ||
                !inRange(item["liftosaurPlannedSetCount"], 1, MAX_SETS, true) ||
                !validText(item["notes"], 160, true) ||
                (item["prompts"] != null && !validPrompts(item["prompts"])) ||
                (item["userVars"] != null && !validUserVars(item["userVars"]))) {
                return false;
            }
            if (item["warmups"] != null) {
                var warmups = item["warmups"];
                if (!(warmups instanceof Array) || (warmups as Array).size() > MAX_SETS) {
                    return false;
                }
                var warmupValues = warmups as Array;
                for (var w = 0; w < warmupValues.size(); w++) {
                    if (!validWarmupTarget(warmupValues[w])) {
                        return false;
                    }
                }
            }
            if (item["planTargets"] != null) {
                var planTargets = item["planTargets"];
                if (!(planTargets instanceof Array) || (planTargets as Array).size() > MAX_SETS) {
                    return false;
                }
                var targetValues = planTargets as Array;
                for (var t = 0; t < targetValues.size(); t++) {
                    if (!validPlanTargetKind(targetValues[t], kind)) {
                        return false;
                    }
                }
            }
            for (var j = 0; j < entryIds.size(); j++) {
                if (sameString(entryIds[j], item["entryId"])) {
                    return false;
                }
            }
            entryIds.add(item["entryId"]);
            var setSlots = slots as Array;
            totalSlots += setSlots.size();
            for (var s = 0; s < setSlots.size(); s++) {
                var slot = setSlots[s];
                if (!(slot instanceof Dictionary)) {
                    return false;
                }
                var savedSlot = slot as Dictionary;
                if (!history && !(savedSlot["draft"] instanceof Dictionary)) {
                    return false;
                }
                if (!inRange(savedSlot["restSec"], 0, MAX_REST_SEC, true) ||
                    (savedSlot["amrap"] != null && !(savedSlot["amrap"] instanceof Boolean)) ||
                    (savedSlot["sid"] != null && !validNonblankText(savedSlot["sid"], 64))) {
                    return false;
                }
                if (savedSlot["draft"] != null && !validSavedDraft(type, savedSlot["draft"])) {
                    return false;
                }
                var completed = savedSlot["completed"];
                if (completed != null && !validCompletedSet(type, completed, s)) {
                    return false;
                }
            }
            if (!validWarmupSlots(item, history)) {
                return false;
            }
        }
        if (totalSlots > MAX_SETS_PER_WORKOUT) {
            return false;
        }
        if (record["nextSetSequence"] != null &&
            !inRange(record["nextSetSequence"], 1, 2147483647, false)) {
            return false;
        }
        if (record["restGeneration"] != null &&
            !inRange(record["restGeneration"], 0, 2147483647, false)) {
            return false;
        }
        if (record["timedRun"] != null && !validTimedRun(record["timedRun"], exercises)) {
            return false;
        }
        // A "setRun" saved by 0.3.1 (set clock) is ignored and dropped on the next save.
        if (record["rest"] != null && !validRest(record["rest"], exercises)) {
            return false;
        }
        if (record["lastCompleted"] != null && !validSessionPointer(record["lastCompleted"], exercises)) {
            return false;
        }
        return true;
    }

    // Optional tracked warmups: at most MAX_WARMUP_SLOTS, validated like working slots.
    function validWarmupSlots(exercise as Dictionary, history as Boolean) as Boolean {
        var list = exercise["warmupSlots"];
        if (exercise["warmupSkipped"] != null && !(exercise["warmupSkipped"] instanceof Boolean)) {
            return false;
        }
        if (list == null) {
            return true;
        }
        if (!(list instanceof Array) || (list as Array).size() > MAX_WARMUP_SLOTS) {
            return false;
        }
        var slots = list as Array;
        for (var w = 0; w < slots.size(); w++) {
            if (!(slots[w] instanceof Dictionary)) {
                return false;
            }
            var slot = slots[w] as Dictionary;
            if ((!history && !(slot["draft"] instanceof Dictionary)) ||
                (slot["draft"] != null && !validSavedDraft(exercise["loadType"], slot["draft"])) ||
                !inRange(slot["restSec"], 0, MAX_REST_SEC, true) ||
                (slot["sid"] != null && !validNonblankText(slot["sid"], 64)) ||
                (slot["completed"] != null &&
                    !validCompletedSet(exercise["loadType"], slot["completed"], WARMUP_BASE + w))) {
                return false;
            }
        }
        return true;
    }

    // validSavedDraft and validCompletedSet run for every stored set (up to 60 in one callback),
    // so ranges are checked in place rather than with an inRange call per field.
    function validSavedDraft(type as Object?, draft as Object?) as Boolean {
        if (!(draft instanceof Dictionary)) {
            return false;
        }
        var values = draft as Dictionary;
        // leftSec: the left side of a one-sided timed set, held before the right side.
        var left = values["leftSec"];
        var load = values["load100"];
        var reps = values["reps"];
        var duration = values["durationSec"];
        var measured = values["measuredSec"];
        var edited = values["durationEdited"];
        var alerted = values["targetAlertConsumed"];
        // One field per statement: one long expression ran the type checker out of memory.
        if (left != null && !(left instanceof Number && left >= 1 && left <= MAX_DURATION_SEC)) {
            return false;
        }
        if (load != null && !(load instanceof Number && load >= 0 && load <= MAX_LOAD100)) {
            return false;
        }
        if (reps != null && !(reps instanceof Number && reps >= 1 && reps <= MAX_REPS)) {
            return false;
        }
        if (duration != null &&
            !(duration instanceof Number && duration >= 1 && duration <= MAX_DURATION_SEC)) {
            return false;
        }
        if (measured != null &&
            !(measured instanceof Number && measured >= 0 && measured <= MAX_DURATION_SEC)) {
            return false;
        }
        if (edited != null && !(edited instanceof Boolean)) {
            return false;
        }
        if (alerted != null && !(alerted instanceof Boolean)) {
            return false;
        }
        // The values the lifter changed on this very set (SessionLogic.updateDraft).
        var ownLoad = values["ownLoad"];
        var ownReps = values["ownReps"];
        if (ownLoad != null && !(ownLoad instanceof Boolean)) {
            return false;
        }
        if (ownReps != null && !(ownReps instanceof Boolean)) {
            return false;
        }
        if (sameString(type, "weight") || sameString(type, "assistance")) {
            return duration == null;
        }
        if (sameString(type, "bodyweight")) {
            return load == null && duration == null;
        }
        return load == null && reps == null;
    }

    function validCompletedSet(type as Object?, completed as Object?, slot as Number) as Boolean {
        if (!(completed instanceof Dictionary)) {
            return false;
        }
        var set = completed as Dictionary;
        var sequence = set["sequence"];
        var at = set["completedAt"];
        var updated = set["updatedAt"];
        var active = set["activeSec"];
        var rpe = set["rpe10"];
        var left = set["durationLeftSec"];
        var phone = set["phone"];
        if (set["slot"] != slot || (phone != null && !(phone instanceof Boolean))) {
            return false;
        }
        if (!(sequence instanceof Number && sequence >= 1)) {
            return false;
        }
        if (!(at instanceof Number && at >= 0)) {
            return false;
        }
        if (updated != null && !(updated instanceof Number && updated >= 0)) {
            return false;
        }
        if (active != null &&
            !(active instanceof Number && active >= 0 && active <= MAX_DURATION_SEC)) {
            return false;
        }
        if (rpe != null && !(rpe instanceof Number && rpe >= 10 && rpe <= 100)) {
            return false;
        }
        if (left != null && !(left instanceof Number && left >= 1 && left <= MAX_DURATION_SEC)) {
            return false;
        }
        var load = set["load100"];
        var reps = set["reps"];
        var duration = set["durationSec"];
        var countsReps = reps instanceof Number && reps >= 1 && reps <= MAX_REPS;
        if (sameString(type, "weight") || sameString(type, "assistance")) {
            var loaded = load instanceof Number && load >= 0 && load <= MAX_LOAD100;
            return loaded && countsReps && duration == null;
        }
        if (sameString(type, "bodyweight")) {
            return load == null && countsReps && duration == null;
        }
        if (load != null || reps != null) {
            return false;
        }
        if (!(duration instanceof Number && duration >= 1 && duration <= MAX_DURATION_SEC)) {
            return false;
        }
        var source = set["durationSource"];
        return sameString(source, "manual") || sameString(source, "measured");
    }

    function validSessionPointer(pointer as Object?, exercises as Array) as Boolean {
        if (!(pointer instanceof Dictionary)) {
            return false;
        }
        var item = pointer as Dictionary;
        for (var i = 0; i < exercises.size(); i++) {
            var exercise = exercises[i] as Dictionary;
            if (sameString(item["entryId"], exercise["entryId"])) {
                return inRange(item["slot"], 0, WARMUP_BASE + MAX_WARMUP_SLOTS - 1, false) &&
                    slotAt(exercise, item["slot"] as Number) != null;
            }
        }
        return false;
    }

    function validTimedRun(run as Object?, exercises as Array) as Boolean {
        if (!(run instanceof Dictionary)) {
            return false;
        }
        var item = run as Dictionary;
        if (!validId(item["entryId"]) ||
            !inRange(item["slot"], 0, WARMUP_BASE + MAX_WARMUP_SLOTS - 1, false) ||
            !inRange(item["startedAt"], 0, 2147483647, false) ||
            !inRange(item["accumulatedSec"], 0, MAX_DURATION_SEC, false) ||
            !(item["targetAlertConsumed"] instanceof Boolean)) {
            return false;
        }
        for (var i = 0; i < exercises.size(); i++) {
            var exercise = exercises[i] as Dictionary;
            if (sameString(item["entryId"], exercise["entryId"])) {
                var slot = item["slot"] as Number;
                var target = slotAt(exercise, slot);
                return sameString(exercise["loadType"], "timed") && target != null &&
                    (target as Dictionary)["completed"] == null;
            }
        }
        return false;
    }

    function validRest(rest as Object?, exercises as Array) as Boolean {
        if (!(rest instanceof Dictionary)) {
            return false;
        }
        var item = rest as Dictionary;
        if (!inRange(item["id"], 0, 2147483647, false) || !validId(item["entryId"]) ||
            !inRange(item["slot"], 0, WARMUP_BASE + MAX_WARMUP_SLOTS - 1, false) ||
            !inRange(item["startedAt"], 0, 2147483647, false) ||
            !inRange(item["durationSec"], 0, MAX_REST_SEC, false) ||
            !inRange(item["endsAt"], 0, 2147483647, false) ||
            !(sameString(item["state"], "running") || sameString(item["state"], "paused") ||
              sameString(item["state"], "expired") || sameString(item["state"], "dismissed")) ||
            !(item["alertConsumed"] instanceof Boolean)) {
            return false;
        }
        if (item["remainingWhenPausedSec"] != null &&
            !inRange(item["remainingWhenPausedSec"], 0, MAX_REST_SEC, false)) {
            return false;
        }
        if (item["pausedAt"] != null && !inRange(item["pausedAt"], 0, 2147483647, false)) {
            return false;
        }
        for (var i = 0; i < exercises.size(); i++) {
            var exercise = exercises[i] as Dictionary;
            if (sameString(item["entryId"], exercise["entryId"])) {
                return slotAt(exercise, item["slot"] as Number) != null;
            }
        }
        return false;
    }
}
