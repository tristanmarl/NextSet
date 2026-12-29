import Toybox.Lang;

module LastPerformance {
    // ponytail: cap prefill to 32 exercises; retain a larger index when cache history needs it.
    const MAX_CACHE_ENTRIES = 32;
    const MAX_READ_ENTRIES = 128;

    // Cached tuples are [slot, load100, reps, durationSec], ordered by slot.
    function sameNullableString(left as Object?, right as Object?) as Boolean {
        return left == null ? right == null : Model.sameString(left, right);
    }

    // What a tuple of this load type holds: 0 load and reps, 1 reps, 2 duration, -1 unknown type.
    function tupleKind(type as Object?) as Number {
        if (Model.sameString(type, "weight") || Model.sameString(type, "assistance")) {
            return 0;
        }
        if (Model.sameString(type, "bodyweight")) {
            return 1;
        }
        return Model.sameString(type, "timed") ? 2 : -1;
    }

    // Ranges checked in place: the cache holds up to 192 tuples, read in one callback.
    function validTuple(kind as Number, tuple as Object?) as Boolean {
        if (!(tuple instanceof Array) || (tuple as Array).size() != 4) {
            return false;
        }
        var values = tuple as Array;
        var slot = values[0];
        if (!(slot instanceof Number) || slot < 0 || slot >= Model.MAX_SETS) {
            return false;
        }
        var load = values[1];
        var reps = values[2];
        var duration = values[3];
        if (kind == 0) {
            return load instanceof Number && load >= 0 && load <= Model.MAX_LOAD100 &&
                reps instanceof Number && reps >= 1 && reps <= Model.MAX_REPS && duration == null;
        }
        if (kind == 1) {
            return load == null && reps instanceof Number && reps >= 1 && reps <= Model.MAX_REPS &&
                duration == null;
        }
        return kind == 2 && load == null && reps == null && duration instanceof Number &&
            duration >= 1 && duration <= Model.MAX_DURATION_SEC;
    }

    // Tuples ordered by strictly rising slot.
    function validTuples(kind as Number, sets as Array) as Boolean {
        var previous = -1;
        for (var i = 0; i < sets.size(); i++) {
            if (!validTuple(kind, sets[i]) || (sets[i] as Array)[0] <= previous) {
                return false;
            }
            previous = (sets[i] as Array)[0] as Number;
        }
        return true;
    }

    // seenSource: a sourceSessionId already found valid (most entries share one), so its bytes
    // are not walked again.
    function validCacheEntry(id as Object?, entry as Object?, seenSource as Object?) as Boolean {
        if (!Model.validId(id) || !(entry instanceof Dictionary)) {
            return false;
        }
        var item = entry as Dictionary;
        var type = item["loadType"];
        var kind = tupleKind(type);
        var unit = item["unit"];
        var sets = item["sets"];
        var source = item["sourceSessionId"];
        if (!Model.sameString(item["exerciseId"], id) || kind < 0 ||
            !(Model.sameString(source, seenSource) || Model.validId(source)) ||
            !Model.inRange(item["sourceSessionSeq"], 1, 2147483647, false) ||
            !Model.inRange(item["sourceEndedAt"], 0, 2147483647, false) ||
            (item["completionKind"] != null &&
             !Model.sameString(item["completionKind"], "full") &&
             !Model.sameString(item["completionKind"], "partial")) ||
            !(sets instanceof Array) || (sets as Array).size() == 0 ||
            (sets as Array).size() > Model.MAX_SETS) {
            return false;
        }
        if (kind == 0 ? !Model.validUnit(unit) : unit != null) {
            return false;
        }
        return validTuples(kind, sets as Array);
    }

    function sanitizeCache(cache as Dictionary) as Dictionary {
        var clean = {};
        var ids = cache.keys();
        if (ids.size() > MAX_READ_ENTRIES) {
            return clean;
        }
        var source = null;
        for (var i = 0; i < ids.size(); i++) {
            var id = ids[i];
            var entry = cache[id];
            if (validCacheEntry(id, entry, source)) {
                clean[id] = entry;
                source = (entry as Dictionary)["sourceSessionId"];
            }
        }
        return clean;
    }

    function validCache(cache as Object?) as Boolean {
        if (!(cache instanceof Dictionary)) {
            return false;
        }
        var saved = cache as Dictionary;
        return saved.keys().size() <= MAX_READ_ENTRIES &&
            sanitizeCache(saved).keys().size() == saved.keys().size();
    }

    function performedSets(exercise as Dictionary) as Array {
        var result = [];
        var slots = exercise["slots"] as Array;
        var type = exercise["loadType"];
        var kind = tupleKind(type);
        for (var i = 0; i < slots.size(); i++) {
            var completed = slots[i]["completed"];
            if (!(completed instanceof Dictionary)) {
                continue;
            }
            var tuple = [i, null, null, null];
            if (Model.sameString(type, "weight") || Model.sameString(type, "assistance")) {
                tuple[1] = completed["load100"];
                tuple[2] = completed["reps"];
            } else if (Model.sameString(type, "bodyweight")) {
                tuple[2] = completed["reps"];
            } else if (Model.sameString(type, "timed")) {
                tuple[3] = completed["durationSec"];
            }
            if (validTuple(kind, tuple)) {
                result.add(tuple);
            }
        }
        return result;
    }

    function merge(cache as Dictionary?, endedSession as Dictionary) as Dictionary {
        var result = {};
        if (cache != null) {
            var keys = (cache as Dictionary).keys();
            for (var i = 0; i < keys.size(); i++) {
                result[keys[i]] = (cache as Dictionary)[keys[i]];
            }
        }
        if (!Model.sameString(endedSession["status"], "completed") ||
            !(endedSession["sessionSeq"] instanceof Number) ||
            !(endedSession["id"] instanceof String) || !(endedSession["endedAt"] instanceof Number)) {
            return result;
        }

        var sequence = endedSession["sessionSeq"] as Number;
        var exercises = endedSession["exercises"] as Array;
        for (var e = 0; e < exercises.size(); e++) {
            var exercise = exercises[e] as Dictionary;
            var id = exercise["exerciseId"];
            var type = exercise["loadType"];
            var unit = exercise["loadUnit"];
            if (!Model.validId(id) || !Model.validLoadType(type)) {
                continue;
            }
            var sets = performedSets(exercise);
            if (sets.size() == 0) {
                continue;
            }

            var old = result[id as String];
            if (old instanceof Dictionary && old["sourceSessionSeq"] instanceof Number) {
                var oldSequence = old["sourceSessionSeq"] as Number;
                if (oldSequence > sequence ||
                    (oldSequence == sequence && !Model.sameString(old["sourceSessionId"], endedSession["id"]))) {
                    continue;
                }
            }
            var entry = {};
            entry["exerciseId"] = id;
            entry["loadType"] = type;
            entry["unit"] = unit;
            entry["sourceSessionId"] = endedSession["id"];
            entry["sourceSessionSeq"] = sequence;
            entry["sourceEndedAt"] = endedSession["endedAt"];
            entry["completionKind"] = endedSession["completionKind"];
            entry["sets"] = sets;
            result[id as String] = entry;
        }
        // Drop the oldest ones beyond the bound (of equal age the later key first). Usually only
        // a few: picking the newest 32 one by one would cost a large share of the budget.
        var keys = result.keys();
        var excess = keys.size() - MAX_CACHE_ENTRIES;
        if (excess <= 0) {
            return result;
        }
        var ages = [];
        for (var i = 0; i < keys.size(); i++) {
            ages.add(result[keys[i]]["sourceSessionSeq"]);
        }
        for (; excess > 0; excess--) {
            var oldest = -1;
            var lowest = 2147483647;
            for (var i = 0; i < ages.size(); i++) {
                if (ages[i] != null && ages[i] <= lowest) {
                    lowest = ages[i] as Number;
                    oldest = i;
                }
            }
            result.remove(keys[oldest]);
            ages[oldest] = null;
        }
        return result;
    }

    function matchingSets(exercise as Dictionary, cached as Dictionary?) as Array? {
        if (cached == null || !Model.sameString(cached["exerciseId"], exercise["exerciseId"]) ||
            !Model.sameString(cached["loadType"], exercise["loadType"]) ||
            !sameNullableString(cached["unit"], exercise["loadUnit"]) ||
            !(cached["sets"] instanceof Array)) {
            return null;
        }
        var sets = cached["sets"] as Array;
        return sets.size() == 0 || sets.size() > Model.MAX_SETS ||
            !validTuples(tupleKind(exercise["loadType"]), sets) ? null : sets;
    }

    // The cached set of this working slot, else the last one performed. sets: from matchingSets.
    function setFor(sets as Array, slot as Number) as Array {
        for (var i = 0; i < sets.size(); i++) {
            if ((sets[i] as Array)[0] == slot) {
                return sets[i] as Array;
            }
        }
        return sets[sets.size() - 1] as Array;
    }

    function cloneEntry(cached as Dictionary, sets as Array) as Dictionary {
        var copy = SessionLogic.copyDictionary(cached);
        var copiedSets = [];
        for (var i = 0; i < sets.size(); i++) {
            var tuple = sets[i] as Array;
            copiedSets.add([tuple[0], tuple[1], tuple[2], tuple[3]]);
        }
        copy["sets"] = copiedSets;
        return copy;
    }
}
