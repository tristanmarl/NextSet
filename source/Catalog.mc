import Toybox.Lang;
import Toybox.StringUtil;
import Toybox.Math;
import Toybox.System;

module Catalog {
    function workoutFromReply(reply as Object?) as Dictionary? {
        if (!(reply instanceof Dictionary)) {
            return null;
        }
        var root = reply as Dictionary;
        var data = root["data"] instanceof Dictionary ? root["data"] as Dictionary : root;
        var workout = data["workout"] instanceof Dictionary ? data["workout"] : data;
        return workout instanceof Dictionary ? workout as Dictionary : null;
    }

    function routineId(syncSeq as Number, ordinal as Number) as String {
        return "sync-" + syncSeq.toString() + "-d" + ordinal.toString();
    }

    // Why the last parseRoutine returned null (short text), else null. Built only on failure.
    var lastProblem as String? = null;
    // Set by projectChecked: "W1 D2 Name: no sets, left out" for the first exercise without
    // working sets it left out (null when none), and true when that left out every exercise.
    var leftOut as String? = null;
    var dayEmpty as Boolean = false;

    // Records "W1 D2 Name: text" (name only when an exercise is given) and returns null.
    function reject(workout as Dictionary, source as Dictionary?, text as String) as Dictionary? {
        var day = workout["dayData"] as Dictionary;
        lastProblem = Model.fit("W" + day["week"].toString() + " D" + day["dayInWeek"].toString() +
            (source == null ? ": " : " " + Model.nameTag(source["name"]) + ": ") + text, 60);
        return null;
    }

    // The routine, checked with validRoutine.
    function parseRoutine(reply as Object?, syncSeq as Number, ordinal as Number) as Dictionary? {
        var routine = projectRoutine(reply, syncSeq, ordinal);
        if (routine != null && !validRoutine(routine as Dictionary)) {
            return reject(workoutFromReply(reply) as Dictionary, null, "routine rejected");
        }
        return routine;
    }

    // Reply check and projection only: the sync validates the routine (validRoutine) in its own
    // step, right before the commit, so one callback never walks a day four times.
    function projectRoutine(reply as Object?, syncSeq as Number, ordinal as Number) as Dictionary? {
        return checkReply(reply) ? projectChecked(reply, syncSeq, ordinal) : null;
    }

    // The walk over the raw reply alone (the reason is left in lastProblem).
    function checkReply(reply as Object?) as Boolean {
        lastProblem = Model.liftosaurWorkoutProblem(reply);
        return lastProblem == null;
    }

    // Fields of a raw set that nothing reads. The server's "loading" block is over half of a reply,
    // so the projection frees these while it goes and its peak stays near the reply's own size.
    function dropUnused(set as Dictionary) as Void {
        set.remove("loading");
        set.remove("plates");
        set.remove("originalWeight");
    }

    // Drops fields nothing in upload mapping reads from every entry of a workout reply so the
    // reply and the stored upload job fit together in an fr255's 512 KB.
    function stripWorkout(reply as Object?) as Void {
        var workout = workoutFromReply(reply);
        var entries = workout == null ? null : workout["entries"];
        for (var e = 0; entries instanceof Array && e < (entries as Array).size(); e++) {
            var source = (entries as Array)[e] as Dictionary;
            source.remove("imageUrl");
            source.remove("description");
            var lists = [source["sets"], source["warmupSets"]];
            for (var l = 0; l < 2; l++) {
                var list = lists[l];
                for (var s = 0; list instanceof Array && s < (list as Array).size(); s++) {
                    dropUnused((list as Array)[s] as Dictionary);
                }
            }
        }
    }

    // Takes the fields nothing reads out of a reply entry and returns its working sets.
    function stripEntry(source as Dictionary) as Array {
        source.remove("imageUrl");
        source.remove("description");
        var sourceSets = source["sets"] as Array;
        var sets = [];
        for (var s = 0; s < sourceSets.size(); s++) {
            dropUnused(sourceSets[s] as Dictionary);
            if ((sourceSets[s] as Dictionary)["isWarmup"] != true) {
                sets.add(sourceSets[s]);
            }
        }
        var sourceWarmups = source["warmupSets"];
        if (sourceWarmups instanceof Array) {
            for (var w = 0; w < (sourceWarmups as Array).size(); w++) {
                dropUnused((sourceWarmups as Array)[w] as Dictionary);
            }
        }
        return sets;
    }

    // The routine entry of one reply entry; sets are its working sets (stripEntry, not empty),
    // number its place in the routine. null when it cannot be run (the reason is in lastProblem).
    function projectEntry(workout as Dictionary, source as Dictionary, sets as Array,
                          sourceEntries as Array, number as Number) as Dictionary? {
        var sourceWarmups = source["warmupSets"];
        if (sets.size() > Model.MAX_SETS) {
            return reject(workout, source, sets.size().toString() + " sets (max " +
                Model.MAX_SETS.toString() + ")");
        }
        var firstSet = sets[0] as Dictionary;
        var timed = Model.timedSet(firstSet);
        // kg or lb as Liftosaur sends it; one exercise never mixes units. A set without a
        // weight (null) is a bodyweight set: load 0, no unit of its own, so it mixes with
        // weighted sets (they decide the unit and the exercise is then a weight exercise).
        var unit = null;
        var bodyweight = true;
        var noWeight = true;
        var noReps = true;
        var isUnilateral = false;
        for (var s = 0; s < sets.size(); s++) {
            var sourceSet = sets[s] as Dictionary;
            var setUnit = Model.weightUnit(sourceSet["weight"]);
            var unitMix = unit != null && setUnit != null && !Model.sameString(setUnit, unit);
            if (Model.timedSet(sourceSet) != timed || unitMix) {
                return reject(workout, source, Model.timedSet(sourceSet) != timed ?
                    "mixes timed and normal sets" : "mixes kg and lb");
            }
            unit = unit == null ? setUnit : unit;
            isUnilateral = isUnilateral || sourceSet["isUnilateral"] == true;
            if (Model.planLoad100(sourceSet["weight"]) != 0) {
                bodyweight = false;
            }
            if (sourceSet["weight"] != null) {
                noWeight = false;
            }
            var setReps = sourceSet["reps"] instanceof Number ?
                sourceSet["reps"] : sourceSet["minReps"];
            if (setReps != null) {
                noReps = false;
            }
        }
        // Equipment but no weight anywhere in the plan (`Triceps Dip, Leverage Machine /
        // 2x12`): a weight exercise whose load the lifter enters (askLoad), not bodyweight.
        // An explicit "0kg" is a weight the program gave and stays bodyweight.
        var askLoad = !timed && noWeight && usesEquipment(source["equipment"]);
        var askReps = !timed && noReps;
        if (askLoad) {
            unit = askLoadUnit(source, sourceEntries);
        }
        var type = timed ? "timed" : (bodyweight && !askLoad ? "bodyweight" : "weight");
        var equipment = source["equipment"] instanceof String ?
            source["equipment"] as String : "";
        var liftId = source["exerciseId"] instanceof String ?
            source["exerciseId"] as String : source["entryId"] as String;
        var exerciseId = liftExerciseId(liftId + "-" + (source["name"] as String), equipment);
        var targets = [];
        for (var s = 0; s < sets.size(); s++) {
            var sourceSet = sets[s] as Dictionary;
            var reps = sourceSet["reps"] instanceof Number ?
                sourceSet["reps"] : sourceSet["minReps"];
            var load100 = Model.planLoad100(sourceSet["weight"]);
            // A range only when the API gives both bounds; nothing is inferred otherwise.
            var lowReps = sourceSet["reps"] instanceof Number &&
                sourceSet["minReps"] instanceof Number &&
                (sourceSet["minReps"] as Number) < (sourceSet["reps"] as Number) ?
                sourceSet["minReps"] : null;
            var rpe = sourceSet["rpe"];
            var setRest = sourceSet["timer"];
            targets.add({
                // Per-set rest and AMRAP ("3+"); both omitted from the cache when absent.
                "restSec" => Model.inRange(setRest, 0, Model.MAX_REST_SEC, false) ? setRest : null,
                "amrap" => sourceSet["isAmrap"] == true ? true : null,
                "reps" => reps,
                "minReps" => lowReps,
                "load100" => Model.sameString(type, "weight") ? load100 : null,
                "durationSec" => timed ? sourceSet["setTimer"] : null,
                "logRpe" => sourceSet["logRpe"] == true ? true : null,
                "rpe10" => rpe instanceof Number || rpe instanceof Float || rpe instanceof Double ?
                    clampRpe10(Math.round((rpe as Numeric) * 10.0).toNumber()) : null
            });
        }
        var warmups = [];
        if (sourceWarmups instanceof Array) {
            for (var w = 0; w < (sourceWarmups as Array).size(); w++) {
                var warmup = (sourceWarmups as Array)[w] as Dictionary;
                var warmupUnit = Model.weightUnit(warmup["weight"]);
                if (warmupUnit != null && unit != null && !Model.sameString(warmupUnit, unit) &&
                    Model.planLoad100(warmup["weight"]) != 0) {
                    return reject(workout, source, "warmup unit differs");
                }
                var warmupReps = warmup["reps"] instanceof Number ?
                    warmup["reps"] : warmup["minReps"];
                warmups.add({
                    "reps" => warmupReps,
                    "load100" => Model.planLoad100(warmup["weight"]),
                    "durationSec" => timed ? warmup["setTimer"] : null,
                    "restSec" => warmup["timer"] instanceof Number ? warmup["timer"] : null
                });
            }
        }
        if (targets.size() == 0) {
            return reject(workout, source, "no sets");
        }
        var firstTarget = targets[0] as Dictionary;
        var restSec = firstSet["timer"];
        var item = {
            "entryId" => "e" + number.toString(),
            "liftosaurEntryId" => source["entryId"],
            "exerciseId" => exerciseId,
            "name" => source["name"],
            "equipment" => source["equipment"],
            "superset" => source["superset"],
            "unilateral" => isUnilateral,
            "loadType" => type,
            "unit" => Model.sameString(type, "weight") ? unit : null,
            // Automatic step: 2.5 kg or 5 lb (the API has no rounding field).
            "increment100" => Model.sameString(type, "weight") ?
                Model.defaultIncrement100(unit) : null,
            "workingSetCount" => sets.size(),
            "restSec" => restSec,
            "defaultRestSec" => restSec,
            "setTargets" => targets,
            "warmups" => warmups,
            "targetRepsMin" => timed ? null : firstTarget["reps"],
            "targetRepsMax" => timed ? null : firstTarget["reps"],
            "targetDurationSec" => timed ? firstSet["setTimer"] : null,
            "prompts" => promptsOf(source["promptedVars"]),
            "startingLoad100" => Model.sameString(type, "weight") ?
                Model.planLoad100(firstSet["weight"]) : null
        };
        if (askLoad) {
            item["askLoad"] = true;
        }
        if (askReps) {
            item["askReps"] = true;
        }
        return item;
    }

    // Projection of a reply checkReply accepted, in its own sync step. It takes the unused fields
    // out of the reply (dropUnused, and the entry's image and description).
    function projectChecked(reply as Object?, syncSeq as Number, ordinal as Number) as Dictionary? {
        if (!Model.inRange(syncSeq, 1, 2147483647, false) ||
            !Model.inRange(ordinal, 1, Model.MAX_TEMPLATES, false)) {
            lastProblem = "Day number out of range";
            return null;
        }
        var workout = workoutFromReply(reply) as Dictionary;
        var sourceEntries = workout["entries"] as Array;
        var entries = [];
        leftOut = null;
        dayEmpty = false;
        for (var e = 0; e < sourceEntries.size(); e++) {
            var source = sourceEntries[e] as Dictionary;
            var sets = stripEntry(source);
            if (sets.size() == 0) {
                // Nothing to do for this exercise (Liftosaur shows it empty too): left out.
                if (leftOut == null) {
                    var tagDay = workout["dayData"] as Dictionary;
                    leftOut = Model.fit("W" + tagDay["week"].toString() + " D" +
                        tagDay["dayInWeek"].toString() + " " + Model.nameTag(source["name"]) +
                        ": no sets, left out", 60);
                }
                continue;
            }
            var item = projectEntry(workout, source, sets, sourceEntries, entries.size() + 1);
            if (item == null) {
                return null;
            }
            entries.add(item);
        }
        if (entries.size() == 0) {
            // Every exercise was left out: the day counts as a day without exercises.
            dayEmpty = true;
            return null;
        }
        var dayData = workout["dayData"] as Dictionary;
        var routine = {
            "id" => routineId(syncSeq, ordinal),
            "revision" => syncSeq,
            "name" => workout["dayName"],
            "programId" => workout["programId"],
            "week" => dayData["week"],
            "dayInWeek" => dayData["dayInWeek"],
            "entries" => entries
        };
        return routine;
    }

    function usesEquipment(equipment as Object?) as Boolean {
        return Model.validNonblankText(equipment, 48) && !Model.sameString(equipment, "bodyweight");
    }

    // The unit of an exercise the plan gives no weight at all: its warmups' unit, else the first
    // weight unit among the day's entries, else the watch's own.
    function askLoadUnit(source as Dictionary, sourceEntries as Array) as String {
        var unit = firstUnit(source["warmupSets"]);
        for (var e = 0; unit == null && e < sourceEntries.size(); e++) {
            unit = firstUnit((sourceEntries[e] as Dictionary)["sets"]);
        }
        if (unit != null) {
            return unit as String;
        }
        return System.getDeviceSettings().weightUnits == System.UNIT_STATUTE ? "lb" : "kg";
    }

    function firstUnit(sets as Object?) as String? {
        for (var s = 0; sets instanceof Array && s < (sets as Array).size(); s++) {
            var unit = Model.weightUnit(((sets as Array)[s] as Dictionary)["weight"]);
            if (unit != null) {
                return unit;
            }
        }
        return null;
    }

    // Program, week, day and name of a /workout/next reply whose envelope is well formed,
    // whatever its exercises (none, or ones NextSet cannot run), else null. The sync uses it to
    // tell a reply for the wrong day (stop) from a day it skips (empty or unsupported).
    function dayCoordinates(reply as Object?) as Dictionary? {
        var workout = workoutFromReply(reply);
        if (workout == null) {
            return null;
        }
        var day = workout["dayData"];
        if (!(workout["entries"] instanceof Array) ||
            !Model.validProgramId(workout["programId"]) ||
            !Model.validNonblankText(workout["dayName"], Model.MAX_DAY_NAME_BYTES) || !(day instanceof Dictionary) ||
            !Model.inRange((day as Dictionary)["week"], 1, 1000, false) ||
            !Model.inRange((day as Dictionary)["dayInWeek"], 1, 1000, false)) {
            return null;
        }
        return {"programId" => workout["programId"], "programName" => workout["programName"],
            "name" => workout["dayName"],
            "week" => (day as Dictionary)["week"], "dayInWeek" => (day as Dictionary)["dayInWeek"],
            "exercises" => (workout["entries"] as Array).size()};
    }

    // The routine to offer next: Liftosaur's next day, or when that day was skipped (no
    // exercises) the next synced day after it in the week, else the first synced day.
    function nextRoutineId(routines as Array, week as Number, dayInWeek as Number) as String? {
        var exact = findRoutineId(routines, week, dayInWeek);
        if (exact != null || routines.size() == 0) {
            return exact;
        }
        for (var i = 0; i < routines.size(); i++) {
            var routine = routines[i] as Dictionary;
            if (routine["week"] == week && (routine["dayInWeek"] as Number) > dayInWeek) {
                return routine["id"] as String;
            }
        }
        return (routines[0] as Dictionary)["id"] as String;
    }

    function findRoutineId(routines as Array, week as Number, dayInWeek as Number) as String? {
        for (var i = 0; i < routines.size(); i++) {
            var routine = routines[i] as Dictionary;
            if (routine["week"] == week && routine["dayInWeek"] == dayInWeek) {
                return routine["id"] as String;
            }
        }
        return null;
    }

    // A stable id from the Liftosaur id and name (stored on watches: the result must not change).
    // Over bytes in one pass: the per-character version alone broke the FR255's watchdog limit on a
    // day with ten exercises.
    function liftExerciseId(sourceId as String, equipment as String) as String {
        var bytes = (sourceId + (equipment.length() > 0 ? "-" + equipment : "")).toLower().toUtf8Array();
        var count = bytes.size();
        var slug = [] as Array<Number>;
        var length = 0;
        var last = 0;
        var hash = 17;
        for (var i = 0; i < count; i++) {
            var byte = bytes[i] as Number;
            hash = (hash * 31 + byte) % 10000000;
            if (length < 25) {
                // a-z, 0-9 and "-" stay; anything else becomes one "-", never at the start.
                if (!((byte >= 97 && byte <= 122) || (byte >= 48 && byte <= 57) || byte == 45)) {
                    if (length == 0 || last == 45) {
                        continue;
                    }
                    byte = 45;
                }
                slug.add(byte);
                length++;
                last = byte;
            }
        }
        if (last == 45) {
            slug = slug.slice(0, length - 1);
        }
        return "lift-" + (length == 0 ? "exercise" : StringUtil.utf8ArrayToString(slug)) + "-" + hash.toString();
    }

    function routineTemplates(config as Dictionary?) as Array {
        var saved = dictionaryValue(config, "routines");
        return saved instanceof Array ? saved as Array : [];
    }

    function routineTemplate(config as Dictionary?, id as String) as Dictionary? {
        var routines = routineTemplates(config);
        for (var i = 0; i < routines.size(); i++) {
            if (Model.sameString((routines[i] as Dictionary)["id"], id)) {
                return routines[i] as Dictionary;
            }
        }
        return null;
    }

    function validRoutine(routine as Dictionary) as Boolean {
        return Model.validTemplate(routine);
    }

    function totalSets(routine as Dictionary) as Number {
        var total = 0;
        var entries = routine["entries"] as Array;
        for (var i = 0; i < entries.size(); i++) {
            total += (entries[i] as Dictionary)["workingSetCount"] as Number;
        }
        return total;
    }

    function dictionaryValue(source as Dictionary?, key as String) as Object? {
        return source != null && (source as Dictionary).hasKey(key) ?
            (source as Dictionary)[key] : null;
    }

    function cloneTargets(targets as Array) as Array {
        var result = [];
        for (var i = 0; i < targets.size(); i++) {
            result.add(SessionLogic.copyDictionary(targets[i] as Dictionary));
        }
        return result;
    }

    // Trackable warmup slots from the routine's warmup targets (at most MAX_WARMUP_SLOTS); a
    // target that cannot give a valid draft is dropped. Loads only for weight exercises.
    function warmupSlotsFor(type as String, warmups as Array, firstTarget as Dictionary) as Array {
        var slots = [];
        for (var w = 0; w < warmups.size() && slots.size() < Model.MAX_WARMUP_SLOTS; w++) {
            var target = warmups[w] as Dictionary;
            var reps = target["reps"] instanceof Number ? target["reps"] : firstTarget["reps"];
            var draft = null;
            if (Model.sameString(type, "timed")) {
                var duration = target["durationSec"] instanceof Number ? target["durationSec"] :
                    firstTarget["durationSec"];
                draft = {"load100" => null, "reps" => null, "durationSec" => duration,
                    "durationEdited" => false, "targetAlertConsumed" => false};
            } else {
                draft = {"load100" => Model.sameString(type, "weight") ? target["load100"] : null,
                    "reps" => reps, "durationSec" => null,
                    "durationEdited" => false, "targetAlertConsumed" => false};
            }
            var slot = {"draft" => draft, "completed" => null, "restSec" => target["restSec"]};
            if (Model.validSavedDraft(type, draft) &&
                (!Model.sameString(type, "weight") || draft["load100"] instanceof Number) &&
                (Model.sameString(type, "timed") ? draft["durationSec"] instanceof Number :
                    draft["reps"] instanceof Number)) {
                slots.add(slot);
            }
        }
        return slots;
    }

    // An open working set with a plan target's values.
    function slotFor(target as Dictionary, timed as Boolean) as Dictionary {
        var slot = {"draft" => {
                "load100" => target["load100"],
                "reps" => timed ? null : (target["reps"] instanceof Number ? target["reps"] : 1),
                "durationSec" => target["durationSec"],
                "durationEdited" => false,
                "targetAlertConsumed" => false
            }, "completed" => null};
        if (Model.inRange(target["restSec"], 0, Model.MAX_REST_SEC, false)) {
            slot["restSec"] = target["restSec"];
        }
        if (target["amrap"] == true) {
            slot["amrap"] = true;
        }
        return slot;
    }

    // The session exercise's "targetRepsMin", "targetRepsMax" and "targetDurationSec".
    function targetRanges(targets as Array, timed as Boolean) as Dictionary {
        var minReps = null;
        var maxReps = null;
        var minDuration = null;
        var maxDuration = null;
        for (var t = 0; t < targets.size(); t++) {
            var target = targets[t] as Dictionary;
            var value = timed ? target["durationSec"] : target["reps"];
            if (value == null) {
                continue;
            }
            if (timed) {
                minDuration = minDuration == null || value < minDuration ? value : minDuration;
                maxDuration = maxDuration == null || value > maxDuration ? value : maxDuration;
            } else {
                var low = target["minReps"] instanceof Number ? target["minReps"] : value;
                minReps = minReps == null || low < minReps ? low : minReps;
                maxReps = maxReps == null || value > maxReps ? value : maxReps;
            }
        }
        return {"targetRepsMin" => minReps, "targetRepsMax" => maxReps,
            "targetDurationSec" => minDuration};
    }

    // The session exercise of a routine entry; cache holds the last performances, null for none.
    function sessionExercise(entry as Dictionary, cache as Dictionary?,
                             config as Dictionary?) as Dictionary {
        var settings = dictionaryValue(config, "settings");
        var configuredRest = dictionaryValue(
            settings instanceof Dictionary ? settings as Dictionary : null,
            "defaultRestSec"
        );
        var defaultRest = Model.inRange(configuredRest, 0, Model.MAX_REST_SEC, false) ?
            configuredRest as Number : 90;
        var incrementOverrides = dictionaryValue(config, "incrementOverrides");
        var type = entry["loadType"] as String;
        var timed = Model.sameString(type, "timed");
        var loadable = Model.sameString(type, "weight");
        var targets = entry["setTargets"] as Array;
        var count = entry["workingSetCount"] as Number;
        var rest = Model.inRange(entry["restSec"], 0, Model.MAX_REST_SEC, false) ?
            entry["restSec"] as Number : defaultRest;
        var increment = entry["increment100"];
        // A routine cached before 0.4.2 holds the old 1 kg default; it was never user-set
        // (overrides live in config), so it becomes the 2.5 kg default.
        if (loadable && increment == 100 && !Model.sameString(entry["unit"], "lb")) {
            increment = Model.defaultIncrement100("kg");
        }
        // The step chosen in the phone settings, per unit.
        var step = dictionaryValue(
            settings instanceof Dictionary ? settings as Dictionary : null,
            Model.sameString(entry["unit"], "lb") ? "stepLb100" : "stepKg100"
        );
        if (loadable && Model.inRange(step, 25, 10000, false) && ((step as Number) % 25) == 0) {
            increment = step;
        }
        var incrementOverride = dictionaryValue(
            incrementOverrides instanceof Dictionary ? incrementOverrides as Dictionary : null,
            entry["name"] as String
        );
        if (loadable && Model.inRange(incrementOverride, 25, 10000, false) &&
            ((incrementOverride as Number) % 25) == 0) {
            increment = incrementOverride;
        }
        var slots = [];
        for (var s = 0; s < count; s++) {
            // The plan's values: today's targets win over the last logged ones.
            slots.add(slotFor(targets[s < targets.size() ? s : targets.size() - 1] as Dictionary,
                timed));
        }
        var firstTarget = targets[0] as Dictionary;
        var ranges = targetRanges(targets, timed);
        var warmupSlots = warmupSlotsFor(type, entry["warmups"] as Array, firstTarget);
        var snapshot = {
            "entryId" => entry["entryId"],
            "liftosaurEntryId" => entry["liftosaurEntryId"],
            "liftosaurPlannedSetCount" => count,
            "exerciseId" => entry["exerciseId"],
            "name" => entry["name"],
            "loadType" => type,
            "loadUnit" => entry["unit"],
            "equipment" => entry["equipment"],
            "superset" => entry["superset"],
            "unilateral" => entry["unilateral"],
            "weightIncrement100" => increment,
            "restSec" => rest,
            "plannedSetCount" => count,
            "targetRepsMin" => ranges["targetRepsMin"],
            "targetRepsMax" => ranges["targetRepsMax"],
            "targetDurationSec" => ranges["targetDurationSec"],
            "planTargets" => cloneTargets(targets),
            "warmups" => cloneTargets(entry["warmups"] as Array),
            "warmupSlots" => warmupSlots,
            "notes" => entry["notes"],
            "prompts" => entry["prompts"],
            "userVars" => defaultUserVars(entry["prompts"]),
            "closedEarly" => false,
            "slots" => slots
        };
        var cached = cache == null ? null : cache[entry["exerciseId"] as String];
        var prior = LastPerformance.matchingSets(snapshot,
            cached instanceof Dictionary ? cached as Dictionary : null);
        snapshot["last"] = prior == null ? null :
            LastPerformance.cloneEntry(cached as Dictionary, prior as Array);
        // Weight not entered in the plan (askLoad): the drafts take the last logged weights
        // instead of the plan's 0; without any, the set screen asks before the first set.
        if (entry["askLoad"] == true) {
            if (prior == null) {
                snapshot["askLoad"] = true;
            }
            var loaded = loadable || Model.sameString(type, "assistance");
            for (var s = 0; s < count; s++) {
                var draft = (slots[s] as Dictionary)["draft"] as Dictionary;
                if (!loaded) {
                    draft["load100"] = null;
                } else if (prior != null) {
                    draft["load100"] = LastPerformance.setFor(prior as Array, s)[1];
                } else if (!Model.inRange(draft["load100"], 0, Model.MAX_LOAD100, false)) {
                    draft["load100"] = 0;
                }
            }
        }
        // Reps not entered in the plan (askReps): the drafts take the last logged reps;
        // without any, the set screen asks before the first set.
        if (entry["askReps"] == true) {
            if (prior == null) {
                snapshot["askReps"] = true;
            }
            for (var s = 0; s < count; s++) {
                var draft = (slots[s] as Dictionary)["draft"] as Dictionary;
                if (timed) {
                    draft["reps"] = null;
                } else if (prior != null) {
                    draft["reps"] = LastPerformance.setFor(prior as Array, s)[2];
                } else if (!Model.inRange(draft["reps"], 1, Model.MAX_REPS, false)) {
                    draft["reps"] = 1;
                }
            }
        }
        return snapshot;
    }

    // The routine must be one validRoutine accepted (every stored routine is validated when it
    // is loaded): it is not walked again here.
    function createSession(templateId as String, id as String, sequence as Number,
                           now as Number, cache as Dictionary?, config as Dictionary?) as Dictionary? {
        var routine = routineTemplate(config, templateId);
        if (routine == null) {
            return null;
        }
        var plan = routine as Dictionary;
        var sessionExercises = [];
        var entries = plan["entries"] as Array;
        for (var i = 0; i < entries.size(); i++) {
            sessionExercises.add(sessionExercise(entries[i] as Dictionary, cache, config));
        }

        return {
            "id" => id,
            "sessionSeq" => sequence,
            "templateId" => plan["id"],
            "templateRevision" => plan["revision"],
            "templateName" => plan["name"],
            "programId" => plan["programId"],
            "week" => plan["week"],
            "dayInWeek" => plan["dayInWeek"],
            "startedAt" => now,
            "endedAt" => null,
            "status" => "active",
            "completionKind" => null,
            "fitSegments" => 0,
            "exercises" => sessionExercises,
            "substitutions" => [],
            "rest" => null,
            "restGeneration" => 0,
            "nextSetSequence" => 1,
            "lastCompleted" => null
        };
    }

    function clampRpe10(value as Number) as Number {
        return value < 10 ? 10 : (value > 100 ? 100 : value);
    }

    // Prompted state variables as the entry advertises them; null when there are none.
    function promptsOf(value as Object?) as Array? {
        if (!(value instanceof Array) || (value as Array).size() == 0) {
            return null;
        }
        var result = [];
        for (var i = 0; i < (value as Array).size() && i < 4; i++) {
            var item = (value as Array)[i];
            if (item instanceof Dictionary) {
                result.add({"name" => item["name"], "value" => item["value"]});
            }
        }
        return Model.validPrompts(result) && result.size() > 0 ? result : null;
    }

    // Answers start at the advertised values, so a skipped question still sends a value.
    function defaultUserVars(prompts as Object?) as Dictionary? {
        if (!(prompts instanceof Array)) {
            return null;
        }
        var result = {};
        for (var i = 0; i < (prompts as Array).size(); i++) {
            var item = (prompts as Array)[i] as Dictionary;
            result[item["name"]] = item["value"];
        }
        return result;
    }
}
