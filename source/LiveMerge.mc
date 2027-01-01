import Toybox.Lang;
import Toybox.Math;

// What Liftosaur's reply changes in the running session (docs/LIVE_WORKOUT_PLAN.md, How step 2 is
// built). Pure. reduce makes a reply small, merge applies it.
//
// A "look" is one exercise of a reply: [session entryId, Catalog entry or null (not usable),
// working sets, warmups], a set: [set id, text, typed load100 or null, plan values]. The text is
// LiveLogic.rowText's five values, "" for an open set.
module LiveMerge {
    // Looks one callback can reduce, and merge. On the fr255s (scripts/watchdog/Probe.mc) three
    // reductions take a third of the budget, one merge a quarter, and that of an exercise with 10
    // working sets and 4 warmups, every one changed, 60 %: two do not fit.
    const REDUCE_PART = 3;
    const PART = 1;

    // One raw look per exercise of the reply that the record knows, null when the reply is no
    // workout; reducePart makes them usable. Takes the other entries out of the reply.
    function reduce(reply as Object?, record as Dictionary) as Array? {
        var workout = Catalog.workoutFromReply(reply);
        if (workout == null || !(workout["entries"] instanceof Array) ||
            !(workout["dayData"] instanceof Dictionary)) {
            return null;
        }
        var ids = [];
        var sources = knownEntries(workout["entries"] as Array, record, ids);
        var looks = [];
        var usable = [];
        for (var i = 0; i < sources.size(); i++) {
            var source = sources[i] as Dictionary;
            if (allSets(source["sets"])) {
                usable.add(source);
                looks.add([ids[i], source, null, null]);
            } else {
                looks.add([ids[i], null, [], []]);
            }
        }
        // askLoad takes its unit from the neighbours' sets.
        workout["entries"] = usable;
        return looks;
    }

    // Reduces up to count looks of reduce from index from on, in place, and frees what nothing
    // reads of their entries. reply is the one reduce had.
    function reducePart(reply as Dictionary, looks as Array, from as Number,
                        count as Number) as Void {
        var workout = Catalog.workoutFromReply(reply) as Dictionary;
        var usable = workout["entries"] as Array;
        for (var i = from; i < looks.size() && i < from + count; i++) {
            var look = looks[i] as Array;
            if (look[2] != null) {
                continue;
            }
            var source = look[1] as Dictionary;
            fillWarmupReps(source);
            if (Model.liftosaurEntryProblem(source) != null || !newIds(source)) {
                look[1] = null;
                look[2] = [];
                look[3] = [];
            } else {
                project(workout, look, usable, i + 1);
            }
        }
    }

    // A warmup added on the phone to an exercise that had none comes without reps: it takes the
    // first working set's, as Catalog.warmupSlotsFor would.
    function fillWarmupReps(source as Object?) as Void {
        if (!(source instanceof Dictionary)) {
            return;
        }
        var sets = (source as Dictionary)["sets"];
        var warmups = (source as Dictionary)["warmupSets"];
        if (!allSets(sets) || !allSets(warmups) || (sets as Array).size() == 0) {
            return;
        }
        var first = (sets as Array)[0] as Dictionary;
        var reps = first["reps"] instanceof Number ? first["reps"] : first["minReps"];
        for (var i = 0; i < (warmups as Array).size(); i++) {
            var set = (warmups as Array)[i] as Dictionary;
            if (set["reps"] == null && set["minReps"] == null) {
                set["reps"] = reps;
            }
        }
    }

    function allSets(sets as Object?) as Boolean {
        if (!(sets instanceof Array)) {
            return false;
        }
        for (var s = 0; s < (sets as Array).size(); s++) {
            if (!((sets as Array)[s] instanceof Dictionary)) {
                return false;
            }
        }
        return true;
    }

    // The reply's entries that are one of the record's exercises, by a set id, else by Liftosaur's
    // entry id; ids gets the session entryId of each.
    function knownEntries(entries as Array, record as Dictionary, ids as Array) as Array {
        var owner = {};
        var sets = record["sets"] as Dictionary;
        var keys = sets.keys();
        for (var i = 0; i < keys.size(); i++) {
            owner[(sets[keys[i]] as Array)[0]] = LiveLogic.keyEntry(keys[i] as String);
        }
        var found = new [entries.size()];
        var taken = {};
        for (var e = 0; e < entries.size(); e++) {
            if (!(entries[e] instanceof Dictionary)) {
                continue;
            }
            var list = (entries[e] as Dictionary)["sets"];
            for (var s = 0; found[e] == null && list instanceof Array && s < (list as Array).size(); s++) {
                var set = (list as Array)[s];
                var setId = set instanceof Dictionary ? (set as Dictionary)["setId"] : null;
                var id = setId instanceof String ? owner[setId] : null;
                if (id != null && !taken.hasKey(id)) {
                    found[e] = id;
                    taken[id] = true;
                }
            }
        }
        var known = record["entries"] as Dictionary;
        var names = known.keys();
        var kept = [];
        for (var e = 0; e < entries.size(); e++) {
            for (var i = 0; found[e] == null && entries[e] instanceof Dictionary && i < names.size(); i++) {
                if (!taken.hasKey(names[i]) && Model.sameString((known[names[i]] as Array)[0],
                        (entries[e] as Dictionary)["entryId"])) {
                    found[e] = names[i];
                    taken[names[i]] = true;
                }
            }
            if (found[e] != null) {
                kept.add(entries[e]);
                ids.add(found[e]);
            }
        }
        return kept;
    }

    // No set id twice in an entry.
    function newIds(source as Dictionary) as Boolean {
        var seenSets = {};
        var lists = [source["sets"], source["warmupSets"]];
        for (var l = 0; l < lists.size(); l++) {
            var sets = lists[l];
            for (var s = 0; sets instanceof Array && s < (sets as Array).size(); s++) {
                var id = (sets as Array)[s]["setId"];
                if (seenSets.hasKey(id)) {
                    return false;
                }
                seenSets[id] = true;
            }
        }
        return true;
    }

    // Replaces the raw entry in look[1] by its routine entry and collects the sets; the typed
    // weight is read before stripEntry drops the "loading" block.
    function project(workout as Dictionary, look as Array, good as Array, number as Number) as Void {
        var source = look[1] as Dictionary;
        var all = source["sets"] as Array;
        var timed = false;
        var unilateral = false;
        var first = true;
        var working = [];
        for (var s = 0; s < all.size(); s++) {
            var set = all[s] as Dictionary;
            if (set["isWarmup"] == true) {
                continue;
            }
            if (first) {
                timed = Model.timedSet(set);
                first = false;
            }
            unilateral = unilateral || set["isUnilateral"] == true;
        }
        for (var s = 0; s < all.size(); s++) {
            if ((all[s] as Dictionary)["isWarmup"] != true) {
                working.add(item(all[s] as Dictionary, timed, unilateral));
            }
        }
        var warmups = [];
        var raw = source["warmupSets"];
        if (raw instanceof Array) {
            // A warmup of the other kind is none the watch can hold.
            var fitting = [];
            for (var w = 0; w < (raw as Array).size(); w++) {
                var set = (raw as Array)[w] as Dictionary;
                if (Model.timedSet(set) == timed) {
                    fitting.add(set);
                    warmups.add(item(set, timed, unilateral));
                }
            }
            source["warmupSets"] = fitting;
        }
        var sets = Catalog.stripEntry(source);
        // false: no working set, so nothing to merge.
        look[1] = sets.size() == 0 ? false :
            Catalog.projectEntry(workout, source, sets, good, number);
        look[2] = working;
        look[3] = warmups;
    }

    function item(set as Dictionary, timed as Boolean, unilateral as Boolean) as Array {
        var keep = LiveLogic.planKeep(set, timed, unilateral);
        // Liftosaur refuses a write without the values a set asks for ("x+", "60kg+"). Rows
        // without these two marks leave nothing out (LiveLogic.omitUnchanged).
        keep["askWeight"] = set["askWeight"] == true || set["weight"] == null;
        keep["askReps"] = set["isAmrap"] == true || set["reps"] == null;
        var done = set["completed"];
        return [set["setId"], done instanceof Dictionary ?
            replyText(set, done as Dictionary, timed) : "",
            done == null ? typedLoad(set) : null, keep];
    }

    // LiveLogic.rowText of a reply's "completed"; what the watch cannot hold stays unreadable.
    function replyText(set as Dictionary, done as Dictionary, timed as Boolean) as String {
        var weight = done["weight"];
        var load = weight == null ? 0 : Model.weightLoad100(weight);
        var unit = Model.weightUnit(set["weight"]);
        if (load == null || (unit != null && weight != null &&
                !Model.sameString(Model.weightUnit(weight), unit))) {
            load = -1;
        }
        var rpe = done["rpe"];
        var rpe10 = rpe instanceof Number || rpe instanceof Float || rpe instanceof Double ?
            Math.round((rpe as Numeric) * 10.0).toNumber() : null;
        if (!Model.inRange(rpe10, 10, 100, true)) {
            rpe10 = null;
        }
        return LiveLogic.rowText({
            "reps" => timed ? 1 : done["reps"],
            "kg" => (load as Number) / 100.0,
            "rpe10" => rpe10,
            "timeSec" => timed ? done["setTimer"] : null,
            "timeLeftSec" => timed ? done["setTimerLeft"] : null
        }, null);
    }

    // A weight typed into an open set: the plates follow it, "weight" stays the target.
    function typedLoad(set as Dictionary) as Number? {
        var loading = set["loading"];
        if (!(loading instanceof Dictionary) || (loading as Dictionary)["exact"] != true) {
            return null;
        }
        var total = (loading as Dictionary)["total"];
        var unit = Model.weightUnit(set["weight"]);
        var typed = Model.weightLoad100(total);
        if (typed == null || typed == Model.planLoad100(set["weight"]) ||
            (unit != null && !Model.sameString(Model.weightUnit(total), unit))) {
            return null;
        }
        return typed;
    }

    // Merges the looks (all of a reply's, or a part: each is on its own) into the session and the
    // record. Neither is changed: the result has new ones, or the same where nothing differs.
    // seen is the caller's, in memory only: set id => the text a reply showed as logged; merge
    // fills it. now: epoch seconds.
    // Returns null when there is nothing to change or to tell, else {"session", "record", "laps"
    // [[entryId, lap payload], ...], "changed" [entryId, ...] (the screen differs), "notShown"}.
    function merge(session as Dictionary, record as Dictionary, looks as Array,
                   seen as Dictionary, now as Number, config as Dictionary?) as Dictionary? {
        var total = 0;
        var exercises = session["exercises"] as Array;
        for (var i = 0; i < exercises.size(); i++) {
            total += (exercises[i]["slots"] as Array).size();
        }
        var sequence = session["nextSetSequence"] instanceof Number ?
            session["nextSetSequence"] as Number : 1;
        var ctx = {"session" => session, "record" => record, "seen" => seen, "now" => now,
            "config" => config, "total" => total, "sequence" => sequence, "exercises" => null,
            "sets" => null, "entries" => null, "laps" => [], "changed" => [], "moves" => {},
            "notShown" => false};
        for (var i = 0; i < looks.size(); i++) {
            mergeExercise(ctx, looks[i] as Array);
        }
        var nextExercises = ctx["exercises"];
        var nextSets = ctx["sets"];
        var nextEntries = ctx["entries"];
        if (nextExercises == null && nextSets == null && nextEntries == null &&
            ctx["notShown"] != true) {
            return null;
        }
        var nextSession = session;
        if (nextExercises != null) {
            nextSession = SessionLogic.copyDictionary(session);
            nextSession["exercises"] = nextExercises;
            if (ctx["sequence"] != sequence) {
                nextSession["nextSetSequence"] = ctx["sequence"];
            }
            movePointers(nextSession, ctx["moves"] as Dictionary);
        }
        var nextRecord = record;
        if (nextSets != null || nextEntries != null) {
            nextRecord = SessionLogic.copyDictionary(record);
            if (nextSets != null) {
                nextRecord["sets"] = nextSets;
            }
            if (nextEntries != null) {
                nextRecord["entries"] = nextEntries;
            }
        }
        return {"session" => nextSession, "record" => nextRecord, "laps" => ctx["laps"],
            "changed" => ctx["changed"], "notShown" => ctx["notShown"]};
    }

    // Whether the entry is another kind of exercise than the watch holds.
    function retyped(exercise as Dictionary, entry as Dictionary) as Boolean {
        var type = exercise["loadType"] as String;
        if (type.equals("assistance")) {
            type = "weight";
        }
        if (!type.equals(entry["loadType"])) {
            return true;
        }
        // The unit of an askLoad exercise comes from its neighbours.
        return type.equals("weight") && entry["askLoad"] != true &&
            !Model.sameString(exercise["loadUnit"], entry["unit"]);
    }

    function anyLogged(exercise as Dictionary) as Boolean {
        return SessionLogic.completedWarmups(exercise) > 0 ||
            SessionLogic.completedCount(exercise) > 0;
    }

    // The watch's sets of an exercise: [slot, slot number, set id or null, record row or null].
    function watchSets(exercise as Dictionary, record as Dictionary) as Array {
        var sets = record["sets"] as Dictionary;
        var id = exercise["entryId"] as String;
        var byId = {};
        var keys = LiveLogic.entryKeys(sets, id);
        for (var k = 0; k < keys.size(); k++) {
            var row = sets[keys[k]] as Array;
            byId[row[0]] = row;
        }
        var slots = exercise["slots"] as Array;
        var warmups = exercise["warmupSlots"] instanceof Array ?
            exercise["warmupSlots"] as Array : [];
        var result = [];
        for (var i = 0; i < slots.size() + warmups.size(); i++) {
            var warmup = i >= slots.size();
            var slot = (warmup ? warmups[i - slots.size()] : slots[i]) as Dictionary;
            var number = warmup ? Model.WARMUP_BASE + i - slots.size() : i;
            var key = LiveLogic.slotKey(id, number);
            var sid = slot["sid"];
            var row = sid != null ? byId[sid] : sets[key];
            if (sid == null) {
                sid = row != null ? (row as Array)[0] :
                    (warmup ? null : LiveLogic.setId(record, key));
            }
            result.add([slot, number, sid, row]);
        }
        return result;
    }

    // Whether the row's text is what Liftosaur confirmed of a logged set.
    function loggedText(text as Object?) as Boolean {
        return text instanceof String && (text as String).length() > 0 &&
            !(Model.sameString(text, Liftosaur.LIVE_NEW) ||
            Model.sameString(text, Liftosaur.LIVE_GONE) ||
            Model.sameString(text, Liftosaur.LIVE_UNKNOWN) ||
            Model.sameString(text, Liftosaur.LIVE_DELETED));
    }

    // Added on the watch and not in Liftosaur as far as known.
    function watchOnly(watch as Array, planned as Number) as Boolean {
        var row = watch[3];
        if (watch[2] == null || row == null ||
            Model.sameString((row as Array)[1], Liftosaur.LIVE_NEW)) {
            return true;
        }
        var number = watch[1] as Number;
        return number < Model.WARMUP_BASE && number >= planned &&
            !Model.sameString((row as Array)[1], Liftosaur.LIVE_GONE);
    }

    function mergeExercise(ctx as Dictionary, look as Array) as Void {
        var session = ctx["session"] as Dictionary;
        var record = ctx["record"] as Dictionary;
        var entryId = look[0] as String;
        var index = SessionLogic.exerciseIndex(session, entryId);
        var known = (record["entries"] as Dictionary)[entryId];
        // A look reducePart has not reached, or an exercise without working sets.
        if (index < 0 || known == null || look[2] == null || look[1] == false) {
            return;
        }
        if (look[1] == null) {
            ctx["notShown"] = true;
            return;
        }
        var exercise = (session["exercises"] as Array)[index] as Dictionary;
        var entry = look[1] as Dictionary;
        var swapped = !Model.sameString(entry["exerciseId"], exercise["exerciseId"]) ||
            !Model.sameString(entry["name"], exercise["name"]);
        var retype = retyped(exercise, entry);
        if (retype && anyLogged(exercise)) {
            ctx["notShown"] = true;
            return;
        }
        var reshape = swapped || retype;
        var fresh = reshape ?
            Catalog.sessionExercise(entry, null, ctx["config"] as Dictionary?) : null;
        var shape = reshape ? fresh as Dictionary : exercise;
        var planned = (known as Array)[1] as Number;
        var watch = watchSets(exercise, record);
        var working = look[2] as Array;
        var warmups = look[3] as Array;

        var server = {};
        for (var i = 0; i < working.size(); i++) {
            server[(working[i] as Array)[0]] = working[i];
        }
        for (var i = 0; i < warmups.size(); i++) {
            server[(warmups[i] as Array)[0]] = warmups[i];
        }
        var byId = {};
        // The sets that opened or went since the last look: only a single one is a lifter's doing.
        var opened = 0;
        for (var i = 0; i < watch.size(); i++) {
            var w = watch[i] as Array;
            if (w[2] != null) {
                byId[w[2]] = w;
            }
            var found = w[2] == null ? null : server[w[2]];
            // One already known to be gone does not count again.
            if (found == null ? !watchOnly(w, planned) &&
                    !Model.sameString((w[3] as Array)[1], Liftosaur.LIVE_GONE) :
                    (found as Array)[1].equals("") && w[3] != null &&
                    loggedText((w[3] as Array)[1])) {
                opened++;
            }
        }
        var part = {"exercise" => exercise, "shape" => shape, "reshape" => reshape,
            "signs" => !reshape && opened == 1, "planned" => planned,
            "sequence" => ctx["sequence"], "laps" => [], "moves" => {}, "at" => {},
            "logged" => [], "visible" => reshape, "opened" => false, "notShown" => false};

        part["watch"] = watch;
        part["server"] = server;
        part["byId"] = byId;
        var merged = mergeWorking(ctx, part, entry, working);
        var slots = merged[0] as Array;
        var targets = merged[3] as Array;
        var warmed = mergeWarmups(ctx, part, entry, warmups);
        var warmupSlots = warmed[0] as Array;

        var count = slots.size();
        var total = (ctx["total"] as Number) - (exercise["slots"] as Array).size() + count;
        if (count > Model.MAX_SETS || total > Model.MAX_SETS_PER_WORKOUT) {
            ctx["notShown"] = true;
            return;
        }
        renumber(part, merged, 0);
        renumber(part, warmed, Model.WARMUP_BASE);
        commit(ctx, part, index, entry, [slots, targets, warmupSlots, warmed[3]],
            working.size());
        ctx["total"] = total;
    }

    // The working sets: the reply's in its order, then those only the watch has. Returns slots,
    // record rows, the slot number each set had (null for a new or opened one) and targets.
    function mergeWorking(ctx as Dictionary, part as Dictionary, entry as Dictionary,
                          working as Array) as Array {
        var byId = part["byId"] as Dictionary;
        var server = part["server"] as Dictionary;
        var watch = part["watch"] as Array;
        var exercise = part["exercise"] as Dictionary;
        var lists = [[], [], []];
        var targets = [];
        var oldTargets = exercise["planTargets"] instanceof Array ?
            exercise["planTargets"] as Array : [];
        var newTargets = entry["setTargets"] as Array;
        for (var i = 0; i < working.size(); i++) {
            var next = working[i] as Array;
            var w = byId[next[0]] as Array?;
            if (w != null && (w[1] as Number) >= Model.WARMUP_BASE) {
                w = null;
            }
            var target = newTargets[i < newTargets.size() ? i : newTargets.size() - 1] as Dictionary;
            mergeSet(ctx, part, w, next, target, false, lists);
            targets.add(target);
        }
        for (var i = 0; i < watch.size(); i++) {
            var w = watch[i] as Array;
            var number = w[1] as Number;
            if (number < Model.WARMUP_BASE && (w[2] == null || server[w[2]] == null) &&
                    goneSet(ctx, part, w, lists)) {
                var aligned = part["reshape"] != true && number < oldTargets.size() &&
                    targets.size() == (lists[0] as Array).size() - 1;
                if (aligned) {
                    targets.add(oldTargets[number]);
                }
                // A logged set the phone removed keeps its place.
                var row = (lists[1] as Array)[(lists[1] as Array).size() - 1];
                if (row != null && Model.sameString((row as Array)[1], Liftosaur.LIVE_GONE) &&
                        number < (lists[0] as Array).size() - 1) {
                    for (var l = 0; l < 3; l++) {
                        moveLast(lists[l] as Array, number);
                    }
                    if (aligned) {
                        moveLast(targets, number);
                    }
                }
            }
        }
        lists.add(targets);
        return lists;
    }

    function moveLast(list as Array, to as Number) as Void {
        var value = list[list.size() - 1];
        for (var i = list.size() - 1; i > to; i--) {
            list[i] = list[i - 1];
        }
        list[to] = value;
    }

    // As mergeWorking. Warmups only the watch has keep their place in the four there are.
    function mergeWarmups(ctx as Dictionary, part as Dictionary, entry as Dictionary,
                          warmups as Array) as Array {
        var byId = part["byId"] as Dictionary;
        var server = part["server"] as Dictionary;
        var watch = part["watch"] as Array;
        var exercise = part["exercise"] as Dictionary;
        var gone = [[], [], []];
        var goneTargets = [];
        var matched = 0;
        var oldWarmups = exercise["warmups"] instanceof Array ? exercise["warmups"] as Array : [];
        for (var i = 0; i < watch.size(); i++) {
            var w = watch[i] as Array;
            var number = w[1] as Number;
            if (number < Model.WARMUP_BASE) {
                continue;
            }
            if (w[2] != null && server[w[2]] != null) {
                matched++;
            } else if (goneSet(ctx, part, w, gone) &&
                    number - Model.WARMUP_BASE < oldWarmups.size()) {
                goneTargets.add(oldWarmups[number - Model.WARMUP_BASE]);
            }
        }
        var free = Model.MAX_WARMUP_SLOTS - (gone[0] as Array).size() - matched;
        var lists = [[], [], []];
        var targets = [];
        var newWarmups = entry["warmups"] as Array;
        for (var i = 0; i < warmups.size() && i < newWarmups.size(); i++) {
            var next = warmups[i] as Array;
            var w = byId[next[0]] as Array?;
            if (w != null && (w[1] as Number) < Model.WARMUP_BASE) {
                w = null;
            }
            if (w == null && free <= 0) {
                continue;
            }
            var before = (lists[0] as Array).size();
            mergeSet(ctx, part, w, next, newWarmups[i] as Dictionary, true, lists);
            if ((lists[0] as Array).size() > before) {
                targets.add(newWarmups[i]);
                if (w == null) {
                    free--;
                }
            }
        }
        for (var i = 0; i < 3; i++) {
            (lists[i] as Array).addAll(gone[i] as Array);
        }
        targets.addAll(goneTargets);
        lists.add(targets);
        return lists;
    }

    // lists: working slots, their targets, warmup slots, their targets.
    function commit(ctx as Dictionary, part as Dictionary, index as Number, entry as Dictionary,
                    lists as Array, serverCount as Number) as Void {
        var session = ctx["session"] as Dictionary;
        var record = ctx["record"] as Dictionary;
        var exercise = part["exercise"] as Dictionary;
        var shape = part["shape"] as Dictionary;
        var reshape = part["reshape"] as Boolean;
        var entryId = exercise["entryId"] as String;
        var slots = lists[0] as Array;
        var targets = lists[1] as Array;
        var warmupSlots = lists[2] as Array;
        var warmupTargets = lists[3] as Array;

        var oldWarmupSlots = exercise["warmupSlots"] instanceof Array ?
            exercise["warmupSlots"] as Array : [];
        var oldWarmups = exercise["warmups"] instanceof Array ? exercise["warmups"] as Array : [];
        var targetsChanged = !sameTargets(exercise["planTargets"] instanceof Array ?
            exercise["planTargets"] as Array : [], targets) ||
            !sameTargets(oldWarmups, warmupTargets);
        var unilateral = (entry["unilateral"] == true) != (exercise["unilateral"] == true);
        var changed = reshape || targetsChanged || unilateral ||
            exercise["liftosaurPlannedSetCount"] != serverCount ||
            !sameSlots(exercise["slots"] as Array, slots) ||
            !sameSlots(oldWarmupSlots, warmupSlots);
        if (changed) {
            var next = SessionLogic.copyDictionary(shape);
            if (reshape) {
                var keep = ["entryId", "liftosaurEntryId", "superset", "closedEarly",
                    "warmupSkipped"];
                for (var i = 0; i < keep.size(); i++) {
                    if (exercise.hasKey(keep[i])) {
                        next[keep[i]] = exercise[keep[i]];
                    }
                }
                next["last"] = null;
            } else if (targetsChanged && targets.size() > 0) {
                var ranges = Catalog.targetRanges(targets,
                    Model.sameString(next["loadType"], "timed"));
                var names = ranges.keys();
                for (var i = 0; i < names.size(); i++) {
                    next[names[i]] = ranges[names[i]];
                }
                if (entry["restSec"] != null) {
                    next["restSec"] = entry["restSec"];
                }
            }
            next["unilateral"] = entry["unilateral"];
            next["slots"] = slots;
            next["warmupSlots"] = warmupSlots;
            next["planTargets"] = targets;
            next["warmups"] = warmupTargets;
            next["plannedSetCount"] = slots.size();
            next["liftosaurPlannedSetCount"] = serverCount;
            if (part["opened"] == true) {
                next["closedEarly"] = false;
            }
            if (next["askLoad"] == true && hasWeight(slots)) {
                next.remove("askLoad");
            }
            var all = ctx["exercises"];
            if (all == null) {
                all = (session["exercises"] as Array).slice(0, null);
                ctx["exercises"] = all;
            }
            (all as Array)[index] = next;
            put(ctx["moves"], entryId, part["moves"]);
            ctx["sequence"] = part["sequence"];
            var logged = part["logged"] as Array;
            var laps = part["laps"] as Array;
            for (var i = 0; i < logged.size(); i++) {
                var payload = SessionLogic.lapPayload(next,
                    (part["at"] as Dictionary)[logged[i]] as Number);
                if (payload != null) {
                    laps.add(payload);
                }
            }
            for (var i = 0; i < laps.size(); i++) {
                (ctx["laps"] as Array).add([entryId, laps[i]]);
            }
            if (part["visible"] == true) {
                (ctx["changed"] as Array).add(entryId);
            }
        }
        if (part["notShown"] == true) {
            ctx["notShown"] = true;
        }

        var sets = ctx["sets"] != null ? ctx["sets"] as Dictionary : record["sets"] as Dictionary;
        var keys = LiveLogic.entryKeys(sets, entryId);
        var newRows = part["rows"] as Dictionary;
        if (!LiveLogic.sameRows(sets, keys, newRows)) {
            if (ctx["sets"] == null) {
                sets = SessionLogic.copyDictionary(sets);
                ctx["sets"] = sets;
            }
            LiveLogic.replaceRows(sets, keys, newRows);
        }
        var known = (record["entries"] as Dictionary)[entryId] as Array;
        if (known[1] != serverCount || reshape) {
            if (ctx["entries"] == null) {
                ctx["entries"] = SessionLogic.copyDictionary(record["entries"] as Dictionary);
            }
            put(ctx["entries"], entryId, [known[0], serverCount,
                reshape ? entry["prompts"] : known[2]]);
        }
    }

    // Puts each set's new slot number into its logged values, its record key, part's "at" (set id
    // => number) and "moves" (old number => new).
    function renumber(part as Dictionary, lists as Array, base as Number) as Void {
        var slots = lists[0] as Array;
        var rows = lists[1] as Array;
        var olds = lists[2] as Array;
        var entryId = (part["exercise"] as Dictionary)["entryId"] as String;
        if (!part.hasKey("rows")) {
            part["rows"] = {};
        }
        for (var i = 0; i < slots.size(); i++) {
            var number = base + i;
            var slot = slots[i] as Dictionary;
            var completed = slot["completed"];
            if (completed instanceof Dictionary && (completed as Dictionary)["slot"] != number) {
                var copy = SessionLogic.copyDictionary(slot);
                var done = SessionLogic.copyDictionary(completed as Dictionary);
                done["slot"] = number;
                copy["completed"] = done;
                slots[i] = copy;
            }
            if (slot["sid"] != null) {
                put(part["at"], slot["sid"], number);
            }
            if (olds[i] != null) {
                put(part["moves"], olds[i], number);
            }
            if (rows[i] != null) {
                put(part["rows"], LiveLogic.slotKey(entryId, number), rows[i]);
            }
        }
    }

    // A set the reply has; w is the watch's (watchSets) or null for an unknown one. Adds the
    // set to lists: slots, record rows, old slot numbers.
    function mergeSet(ctx as Dictionary, part as Dictionary, w as Array?, next as Array,
                      target as Dictionary, warmup as Boolean, lists as Array) as Void {
        var shape = part["shape"] as Dictionary;
        var type = shape["loadType"] as String;
        var loaded = type.equals("weight") || type.equals("assistance");
        var seen = ctx["seen"] as Dictionary;
        var id = next[0] as String;
        var theirs = next[1] as String;
        // The reply's values, null for an open set.
        var server = null;
        var unreadable = false;
        if (theirs.length() > 0) {
            server = LiveLogic.split(theirs, "|");
            if (!loaded && server.size() > 1) {
                server[1] = "0";
                theirs = joined(server);
            }
            if (!representable(server, type)) {
                part["notShown"] = true;
                unreadable = true;
                server = null;
            }
        }
        var slot = null;
        var row = null;
        var stored = null;
        var old = null;
        if (w == null) {
            slot = freshSlot(part, target, next, warmup);
            if (slot == null) {
                return;
            }
            part["visible"] = true;
            if (server != null) {
                slot["completed"] = completedFrom(ctx, part, type, server as Array);
                applyDraft(shape, slot as Dictionary);
                stored = fullText(shape, slot["completed"] as Dictionary, warmup);
                (part["logged"] as Array).add(id);
                seen[id] = theirs;
            } else if (!warmup) {
                part["opened"] = true;
            }
        } else {
            var exercise = part["exercise"] as Dictionary;
            var number = w[1] as Number;
            old = number;
            slot = w[0];
            row = w[3];
            var completed = (slot as Dictionary)["completed"];
            var mine = LiveLogic.text(exercise, number);
            stored = row == null ? null : (row as Array)[1];
            if (Model.sameString(stored, Liftosaur.LIVE_GONE) ||
                Model.sameString(stored, Liftosaur.LIVE_NEW)) {
                stored = completed == null ? null : Liftosaur.LIVE_UNKNOWN;
            }
            var answer = null;
            var fill = defaults(exercise, row);
            if (!unreadable && !(theirs.equals(mine) && (stored == null ? theirs.length() == 0 :
                    theirs.equals(stored)))) {
                answer = resolve(ctx, part, w as Array, mine, stored as String?, theirs, fill);
            }
            if (answer == :open) {
                var lap = SessionLogic.lapPayload(exercise, number) as Dictionary;
                lap["void"] = 1;
                (part["laps"] as Array).add(lap);
                put(part["moves"], number, -1);
                old = null;
                stored = null;
                slot = openedSlot(type, slot as Dictionary);
                part["visible"] = true;
                part["opened"] = true;
                seen.remove(id);
            } else {
                if (answer == :apply) {
                    var copy = SessionLogic.copyDictionary(slot as Dictionary);
                    var done;
                    if (completed == null) {
                        done = completedFrom(ctx, part, type, server as Array);
                    } else {
                        done = SessionLogic.copyDictionary(completed as Dictionary);
                        setValues(done, type, server as Array);
                        done["updatedAt"] = ctx["now"];
                    }
                    copy["completed"] = done;
                    applyDraft(shape, copy);
                    slot = copy;
                    stored = fullText(shape, done, warmup);
                    (part["logged"] as Array).add(id);
                    part["visible"] = true;
                } else if (answer != null) {
                    stored = answer.equals("") ? null : answer;
                }
                if (server != null) {
                    seen[id] = theirs;
                }
                if ((slot as Dictionary)["completed"] == null) {
                    if (part["reshape"] == true) {
                        slot = freshSlot(part, target, next, warmup);
                        if (slot == null) {
                            put(part["moves"], number, -1);
                            return;
                        }
                    } else if (!unreadable) {
                        slot = retarget(part, slot as Dictionary, number, target, next[2], loaded);
                    }
                }
            }
        }
        if ((slot as Dictionary)["sid"] == null) {
            slot = SessionLogic.copyDictionary(slot as Dictionary);
            slot["sid"] = id;
        }
        var made = [id, stored, next[3]];
        (lists[0] as Array).add(slot);
        (lists[1] as Array).add(row != null && LiveLogic.sameRow(row as Array, made) ? row : made);
        (lists[2] as Array).add(old);
    }

    // What to do with a set both sides have: null or a text for the record (the watch's version
    // stays; "" for an open one), :apply (the reply's values) or :open.
    function resolve(ctx as Dictionary, part as Dictionary, w as Array, mine as String,
                     stored as String?, theirs as String,
                     fill as Array) as String or Symbol or Null {
        var completed = (w[0] as Dictionary)["completed"] as Dictionary?;
        if (matches(mine, theirs, fill)) {
            return loggedText(stored) && matches(stored as String, theirs, fill) ? null : mine;
        }
        var phone = completed != null && completed["phone"] == true;
        if (phone && theirs.length() == 0) {
            return :open;
        }
        var unread = Model.sameString(stored, Liftosaur.LIVE_UNKNOWN) ||
            Model.sameString(stored, Liftosaur.LIVE_DELETED);
        var base = stored == null ? "" : stored;
        if (!unread && matches(base, theirs, fill)) {
            return null;
        }
        if (!unread && fields(base).equals(fields(mine))) {
            if (theirs.length() > 0) {
                return :apply;
            }
            return deliberate(ctx, part, w, base, fill) ? :open : Liftosaur.LIVE_UNKNOWN;
        }
        // Both changed: the watch's version, sent with its values.
        return stored == null ? Liftosaur.LIVE_UNKNOWN : null;
    }

    // Whether a set logged on the watch that opened or went was taken back on the phone.
    function deliberate(ctx as Dictionary, part as Dictionary, w as Array,
                        stored as String, fill as Array) as Boolean {
        var completed = (w[0] as Dictionary)["completed"] as Dictionary;
        var shown = (ctx["seen"] as Dictionary)[w[2]];
        return part["signs"] == true && loggedText(stored) && shown != null &&
            matches(stored, shown as String, fill) &&
            (ctx["now"] as Number) - (completed["completedAt"] as Number) > 60;
    }

    // A watch set the reply lacks; false when it goes.
    function goneSet(ctx as Dictionary, part as Dictionary, w as Array,
                     lists as Array) as Boolean {
        var slot = w[0] as Dictionary;
        var number = w[1] as Number;
        var row = w[3] as Array?;
        var completed = slot["completed"] as Dictionary?;
        var id = w[2];
        var made = null;
        var reshaped = part["reshape"] == true && completed == null;
        if (reshaped && number >= Model.WARMUP_BASE) {
            (ctx["seen"] as Dictionary).remove(id);
            put(part["moves"], number, -1);
            part["visible"] = true;
            return false;
        }
        if (watchOnly(w, part["planned"] as Number)) {
            if (number < Model.WARMUP_BASE) {
                made = [id, Liftosaur.LIVE_NEW];
            }
        } else {
            var stored = (row as Array)[1] as String?;
            var exercise = part["exercise"] as Dictionary;
            if (completed == null || completed["phone"] == true ||
                (loggedText(stored) && fields(stored as String).equals(
                    fields(LiveLogic.text(exercise, number))) &&
                    deliberate(ctx, part, w, stored as String, defaults(exercise, row)))) {
                if (completed != null) {
                    var lap = SessionLogic.lapPayload(exercise, number) as Dictionary;
                    lap["void"] = 1;
                    (part["laps"] as Array).add(lap);
                }
                put(part["moves"], number, -1);
                (ctx["seen"] as Dictionary).remove(id);
                part["visible"] = true;
                return false;
            }
            made = [id, Liftosaur.LIVE_GONE];
        }
        if (reshaped) {
            // The open sets are the new exercise's.
            var shape = part["shape"] as Dictionary;
            var targets = shape["planTargets"] as Array;
            slot = Catalog.slotFor(targets[targets.size() - 1] as Dictionary,
                Model.sameString(shape["loadType"], "timed"));
            slot["sid"] = id;
        }
        if (id != null && slot["sid"] == null) {
            slot = SessionLogic.copyDictionary(slot);
            slot["sid"] = id;
        }
        (lists[0] as Array).add(slot);
        (lists[1] as Array).add(made != null && row != null && LiveLogic.sameRow(row, made) ?
            row : made);
        (lists[2] as Array).add(number);
        return true;
    }

    // An open slot with the reply's target and typed weight, null for a warmup the watch cannot
    // hold.
    function freshSlot(part as Dictionary, target as Dictionary, next as Array,
                       warmup as Boolean) as Dictionary? {
        var shape = part["shape"] as Dictionary;
        var type = shape["loadType"] as String;
        var loaded = type.equals("weight") || type.equals("assistance");
        var slot = null;
        if (warmup) {
            var made = Catalog.warmupSlotsFor(type, [target],
                (shape["planTargets"] as Array)[0] as Dictionary);
            if (made.size() == 0) {
                return null;
            }
            slot = made[0] as Dictionary;
        } else {
            slot = Catalog.slotFor(target, type.equals("timed"));
            // A weight the plan does not give: the one the lifter entered for the set before.
            if (loaded && shape["askLoad"] != true && target["load100"] == 0 &&
                part["reshape"] != true) {
                var slots = (part["exercise"] as Dictionary)["slots"] as Array;
                var last = (slots[slots.size() - 1]["draft"] as Dictionary)["load100"];
                if (last != null) {
                    put(slot["draft"], "load100", last);
                }
            }
        }
        slot["sid"] = next[0];
        if (loaded && next[2] != null && (next[1] as String).length() == 0) {
            put(slot["draft"], "load100", next[2]);
        }
        return slot;
    }

    // An open set follows a target the phone changed and a weight typed there, except for values
    // the lifter changed on this set.
    function retarget(part as Dictionary, slot as Dictionary, number as Number,
                      target as Dictionary, typed as Object?, loaded as Boolean) as Dictionary {
        var exercise = part["exercise"] as Dictionary;
        var warmup = number >= Model.WARMUP_BASE;
        var list = exercise[warmup ? "warmups" : "planTargets"];
        var index = warmup ? number - Model.WARMUP_BASE : number;
        var old = list instanceof Array && index < (list as Array).size() ?
            (list as Array)[index] as Dictionary : null;
        var draft = slot["draft"] as Dictionary;
        var changes = {};
        var timed = Model.sameString(exercise["loadType"], "timed");
        if (loaded) {
            if (draft["ownLoad"] != true) {
                if (old != null && target["load100"] != null && target["load100"] != old["load100"]) {
                    changes["load100"] = target["load100"];
                }
                if (typed != null) {
                    changes["load100"] = typed;
                }
            }
        }
        if (old != null && !timed && draft["ownReps"] != true && target["reps"] != null &&
            target["reps"] != old["reps"]) {
            changes["reps"] = target["reps"];
        }
        if (old != null && timed && draft["durationEdited"] != true &&
            target["durationSec"] != null && target["durationSec"] != old["durationSec"]) {
            changes["durationSec"] = target["durationSec"];
        }
        var names = changes.keys();
        for (var i = names.size() - 1; i >= 0; i--) {
            if (draft[names[i]] == changes[names[i]]) {
                changes.remove(names[i]);
            }
        }
        var rest = old != null && target["restSec"] != old["restSec"] &&
            target["restSec"] != slot["restSec"];
        var amrap = old != null && target["amrap"] != old["amrap"] &&
            target["amrap"] != slot["amrap"];
        if (changes.size() == 0 && !rest && !amrap) {
            return slot;
        }
        var copy = SessionLogic.copyDictionary(slot);
        var next = SessionLogic.copyDictionary(draft);
        names = changes.keys();
        for (var i = 0; i < names.size(); i++) {
            next[names[i]] = changes[names[i]];
        }
        if (changes.hasKey("durationSec")) {
            next["measuredSec"] = 0;
            next["targetAlertConsumed"] = false;
        }
        copy["draft"] = next;
        if (rest) {
            putOrRemove(copy, "restSec", target["restSec"]);
        }
        if (amrap) {
            putOrRemove(copy, "amrap", target["amrap"]);
        }
        part["visible"] = true;
        return copy;
    }

    // Monkey C takes no statement that starts with a cast.
    function put(values as Object, key as Object, value as Object?) as Void {
        (values as Dictionary).put(key, value);
    }

    function putOrRemove(values as Dictionary, key as String, value as Object?) as Void {
        if (value == null) {
            values.remove(key);
        } else {
            values[key] = value;
        }
    }

    // A set taken back: the logged values stay in it, as the lifter's own.
    function openedSlot(type as String, slot as Dictionary) as Dictionary {
        var copy = SessionLogic.copyDictionary(slot);
        var done = slot["completed"] as Dictionary;
        var draft = SessionLogic.copyDictionary(slot["draft"] as Dictionary);
        if (type.equals("timed")) {
            draft["durationSec"] = done["durationSec"];
            draft["durationEdited"] = true;
        } else {
            draft["reps"] = done["reps"];
            draft["ownReps"] = true;
        }
        if (done["load100"] != null) {
            draft["load100"] = done["load100"];
            draft["ownLoad"] = true;
        }
        copy["draft"] = draft;
        copy["completed"] = null;
        return copy;
    }

    // "slot" is filled in by renumber.
    function completedFrom(ctx as Dictionary, part as Dictionary, type as String,
                           values as Array) as Dictionary {
        var sequence = part["sequence"] as Number;
        part["sequence"] = sequence + 1;
        var now = ctx["now"] as Number;
        var started = (ctx["session"] as Dictionary)["startedAt"] as Number;
        var at = now < started ? started : now;
        var done = {"slot" => -1, "sequence" => sequence, "completedAt" => at,
            "updatedAt" => at, "phone" => true};
        setValues(done, type, values);
        return done;
    }

    // values: the five of a reply's text, representable.
    function setValues(done as Dictionary, type as String, values as Array) as Void {
        var timed = type.equals("timed");
        var loaded = type.equals("weight") || type.equals("assistance");
        done["load100"] = loaded ? values[1].toNumber() : null;
        done["reps"] = timed ? null : values[0].toNumber();
        done["durationSec"] = timed ? values[3].toNumber() : null;
        if (timed) {
            done["durationSource"] = "manual";
        }
        putOrRemove(done, "rpe10", values[2].toNumber());
        putOrRemove(done, "durationLeftSec", timed ? values[4].toNumber() : null);
    }

    // The draft of a logged set holds what was logged.
    function applyDraft(exercise as Dictionary, slot as Dictionary) as Void {
        var draft = SessionLogic.copyDictionary(slot["draft"] as Dictionary);
        slot["draft"] = draft;
        SessionLogic.applyActual(exercise, slot, slot["completed"] as Dictionary);
        if (Model.sameString(exercise["loadType"], "timed")) {
            draft.remove("leftSec");
            draft["measuredSec"] = 0;
            draft["durationEdited"] = false;
            draft["targetAlertConsumed"] = false;
        }
    }

    function fullText(exercise as Dictionary, done as Dictionary, warmup as Boolean) as String {
        return LiveLogic.rowText(UploadLogic.jobRow(exercise["loadType"] as String, done),
            warmup ? null : exercise["userVars"]);
    }

    // The five logged values of a text, without prompted answers; "" stays "".
    function fields(text as String) as String {
        if (text.length() == 0) {
            return text;
        }
        var parts = LiveLogic.split(text, "|");
        return joined(parts.size() > 5 ? parts.slice(0, 5) : parts);
    }

    function joined(parts as Array) as String {
        var result = parts[0] as String;
        for (var i = 1; i < parts.size(); i++) {
            result += "|" + parts[i];
        }
        return result;
    }

    // Whether Liftosaur's values are the watch's. Where the watch has none for the RPE or the left
    // side, Liftosaur's default is no difference.
    // watch and server are row texts. A value the watch did not give is the same as the one
    // NextSet fills in when it sends (UploadLogic.mappedCompleted): the target RPE or 8, and a
    // one-sided hold's other side. Liftosaur fills in neither by itself, so anything else is new.
    function matches(watch as String, server as String, fill as Array) as Boolean {
        if (watch.length() == 0 || server.length() == 0) {
            return watch.length() == server.length();
        }
        var a = LiveLogic.split(watch, "|");
        var b = LiveLogic.split(server, "|");
        if (a.size() < 5 || b.size() < 5) {
            return watch.equals(server);
        }
        for (var i = 0; i < 5; i++) {
            var given = a[i];
            if (given.length() == 0 && i == 2 && fill[0] != null) {
                given = fill[0];
            } else if (given.length() == 0 && i == 4 && fill[1] == true) {
                given = a[3];
            }
            // Without a filled value a server value that is none counts too: not sent yet.
            if (!given.equals(b[i]) && !a[i].equals(b[i])) {
                return false;
            }
        }
        return true;
    }

    // [the RPE text sent for a set logged without one or null, whether it is one-sided].
    function defaults(exercise as Dictionary, row as Array?) as Array {
        var keep = row != null && row.size() > 2 && row[2] instanceof Dictionary ?
            row[2] as Dictionary : {};
        var rpe = null;
        if (keep["logRpe"] == true) {
            var target = keep["rpe"];
            rpe = Math.round((target == null ? 8 : target as Numeric) * 10.0).toNumber().toString();
        }
        return [rpe, exercise["unilateral"] == true || keep["isUnilateral"] == true];
    }

    // The link calls this after merging the reply to sent sets: that reply does not count as
    // having shown them (docs/LIVE_WORKOUT_PLAN.md, "Un-ticked or lost?").
    function forgetSent(seen as Dictionary, record as Dictionary, keys as Array) as Void {
        var rows = record["sets"] as Dictionary;
        for (var i = 0; i < keys.size(); i++) {
            var row = rows[keys[i]];
            if (row instanceof Array) {
                seen.remove((row as Array)[0]);
            }
        }
    }

    function representable(values as Array, type as String) as Boolean {
        if (values.size() < 5) {
            return false;
        }
        var timed = type.equals("timed");
        var loaded = type.equals("weight") || type.equals("assistance");
        if (!Model.inRange(values[0].toNumber(), 1, Model.MAX_REPS, false) ||
            (loaded && !Model.inRange(values[1].toNumber(), 0, Model.MAX_LOAD100, false))) {
            return false;
        }
        if (!Model.inRange(values[2].toNumber(), 10, 100, true)) {
            return false;
        }
        return !timed || (Model.inRange(values[3].toNumber(), 1, Model.MAX_DURATION_SEC, false) &&
            Model.inRange(values[4].toNumber(), 1, Model.MAX_DURATION_SEC, true));
    }

    function hasWeight(slots as Array) as Boolean {
        for (var i = 0; i < slots.size(); i++) {
            var slot = slots[i] as Dictionary;
            var values = slot["completed"] != null ? slot["completed"] : slot["draft"];
            if (values["load100"] instanceof Number && (values["load100"] as Number) > 0) {
                return true;
            }
        }
        return false;
    }

    function sameSlots(left as Array, right as Array) as Boolean {
        if (left.size() != right.size()) {
            return false;
        }
        for (var i = 0; i < left.size(); i++) {
            if (left[i] != right[i]) {
                return false;
            }
        }
        return true;
    }

    function sameTargets(left as Array, right as Array) as Boolean {
        if (left.size() != right.size()) {
            return false;
        }
        var names = ["load100", "reps", "minReps", "durationSec", "restSec", "amrap", "rpe10",
            "logRpe"];
        for (var i = 0; i < left.size(); i++) {
            for (var n = 0; n < names.size(); n++) {
                var a = left[i][names[n]];
                var b = right[i][names[n]];
                if (a == null ? b != null : !a.equals(b)) {
                    return false;
                }
            }
        }
        return true;
    }

    // Rest, last set and timed run follow their set; moves: entryId => {old slot => new, -1 gone
    // or open again}.
    function movePointers(session as Dictionary, moves as Dictionary) as Void {
        var rest = session["rest"];
        if (rest instanceof Dictionary) {
            var to = moved(moves, rest as Dictionary);
            if (to != null) {
                session["rest"] = to < 0 ? null : withSlot(rest as Dictionary, to);
            }
        }
        var last = session["lastCompleted"];
        if (last instanceof Dictionary) {
            var to = moved(moves, last as Dictionary);
            if (to != null) {
                session["lastCompleted"] = to < 0 ? SessionLogic.latestPointer(session) :
                    withSlot(last as Dictionary, to);
            }
        }
        var run = session["timedRun"];
        if (run instanceof Dictionary) {
            var to = moved(moves, run as Dictionary);
            var slot = (run as Dictionary)["slot"] as Number;
            if (to != null) {
                slot = to;
            }
            var index = SessionLogic.exerciseIndex(session, (run as Dictionary)["entryId"] as String);
            var exercise = (session["exercises"] as Array)[index] as Dictionary;
            var target = slot < 0 ? null : Model.slotAt(exercise, slot);
            if (target == null || (target as Dictionary)["completed"] != null ||
                !Model.sameString(exercise["loadType"], "timed")) {
                session["timedRun"] = null;
            } else if (to != null) {
                session["timedRun"] = withSlot(run as Dictionary, slot);
            }
        }
    }

    // The new slot of a pointer, null when it stays.
    function moved(moves as Dictionary, pointer as Dictionary) as Number? {
        var map = moves[pointer["entryId"]];
        if (map == null) {
            return null;
        }
        var to = (map as Dictionary)[pointer["slot"]] as Number?;
        return to == pointer["slot"] ? null : to;
    }

    function withSlot(pointer as Dictionary, slot as Number) as Dictionary {
        var copy = SessionLogic.copyDictionary(pointer);
        copy["slot"] = slot;
        return copy;
    }
}
