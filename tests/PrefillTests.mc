import Toybox.Lang;
import Toybox.Test;

module PrefillTests {

    function makePrefillSnapshot(id as String, type as String, unit as String?, count as Number,
                                 load as Number?, reps as Number?, duration as Number?) as Dictionary {
        var slots = [];
        for (var i = 0; i < count; i++) {
            var draft = {"load100" => load, "reps" => reps, "durationSec" => duration};
            slots.add({"draft" => draft, "completed" => null});
        }
        return {"exerciseId" => id, "loadType" => type, "loadUnit" => unit,
            "targetRepsMin" => reps, "targetRepsMax" => reps == null ? null : reps + 4,
            "targetDurationSec" => duration, "slots" => slots, "last" => null};
    }

    function makeCacheExercise(id as String, type as String, unit as String?, setValues as Array) as Dictionary {
        var slots = [];
        for (var i = 0; i < setValues.size(); i++) {
            var values = setValues[i];
            var completed = null;
            if (values != null) {
                completed = {"load100" => values[0], "reps" => values[1], "durationSec" => values[2]};
            }
            slots.add({"completed" => completed});
        }
        return {"exerciseId" => id, "loadType" => type, "loadUnit" => unit, "slots" => slots};
    }

    function makeEndedSession(id as String, seq as Number, status as String, endedAt as Number,
                              exercises as Array) as Dictionary {
        return {"id" => id, "sessionSeq" => seq, "status" => status, "completionKind" => "partial",
            "endedAt" => endedAt, "exercises" => exercises};
    }

    (:test)
    function testLastPerformanceMergeAndSparsePrefill(logger as Test.Logger) as Boolean {
        var prior = {"exerciseId" => "row", "loadType" => "weight", "unit" => "kg",
            "sourceSessionId" => "session-4", "sourceSessionSeq" => 4, "sourceEndedAt" => 200,
            "sets" => [[0, 5000, 8, null], [1, 5500, 8, null]]};
        var untouched = {"exerciseId" => "other", "loadType" => "bodyweight", "unit" => null,
            "sourceSessionId" => "session-3", "sourceSessionSeq" => 3, "sourceEndedAt" => 150,
            "sets" => [[0, null, 10, null]]};
        var cache = {"row" => prior, "other" => untouched};
        var row = makeCacheExercise("row", "weight", "kg", [
            [0, 3, null], null, [6500, 7, null]
        ]);
        var session = makeEndedSession("session-5", 5, "completed", 300, [row]);
        var merged = LastPerformance.merge(cache, session);
        var entry = merged["row"] as Dictionary;
        var sets = entry["sets"] as Array;
        var snapshot = makePrefillSnapshot("row", "weight", "kg", 5, 5000, 8, null);
        var matched = LastPerformance.matchingSets(snapshot, entry) as Array;
        var s0 = LastPerformance.setFor(matched, 0);
        var s1 = LastPerformance.setFor(matched, 1);
        var s2 = LastPerformance.setFor(matched, 2);
        var s4 = LastPerformance.setFor(matched, 4);
        var kept = LastPerformance.cloneEntry(entry, matched);

        return WorkoutTests.check(logger, sets.size() == 2 && (sets[0] as Array)[0] == 0 &&
                (sets[0] as Array)[1] == 0 && (sets[1] as Array)[0] == 2,
                "cache replaces old sets and keeps performed slot order, including zero load") &&
            WorkoutTests.check(logger, merged["other"] == untouched && prior["sourceSessionSeq"] == 4,
                "merge preserves untouched entries and the source cache") &&
            WorkoutTests.check(logger, s0[1] == 0 && s0[2] == 3 && s1[1] == 6500 && s1[2] == 7 &&
                s2[1] == 6500,
                "prefill matches sparse slots and repeats the last performed set") &&
            WorkoutTests.check(logger, s4[2] == 7 && (kept["sets"] as Array).size() == 2,
                "grown plan repeats the last set and the frozen baseline is complete");
    }

    (:test)
    function testLastPerformanceEligibilityAndOrdering(logger as Test.Logger) as Boolean {
        var cache = {"row" => {"exerciseId" => "row", "loadType" => "weight", "unit" => "kg",
            "sourceSessionId" => "session-8", "sourceSessionSeq" => 8, "sourceEndedAt" => 800,
            "sets" => [[0, 6000, 8, null]]}};
        var older = makeEndedSession("session-7", 7, "completed", 700,
            [makeCacheExercise("row", "weight", "kg", [[4500, 8, null]])]);
        var aborted = makeEndedSession("session-9", 9, "aborted", 900,
            [makeCacheExercise("row", "weight", "kg", [[7000, 8, null]])]);
        var mergedOlder = LastPerformance.merge(cache, older);
        var mergedAborted = LastPerformance.merge(cache, aborted);
        return WorkoutTests.check(logger, mergedOlder["row"]["sourceSessionSeq"] == 8,
                "older sequence must not replace a newer cached performance") &&
            WorkoutTests.check(logger, mergedAborted["row"]["sourceSessionSeq"] == 8,
                "aborted session must never update previous performance");
    }

    (:test)
    function testLastPerformanceTypesAndMismatch(logger as Test.Logger) as Boolean {
        var assistance = makePrefillSnapshot("assist", "assistance", "kg", 1, 2000, 10, null);
        var assistEntry = {"exerciseId" => "assist", "loadType" => "assistance", "unit" => "kg",
            "sourceSessionId" => "session-2", "sourceSessionSeq" => 2, "sourceEndedAt" => 200,
            "sets" => [[0, 3000, 8, null]]};
        var assisted = LastPerformance.matchingSets(assistance, assistEntry) as Array;
        var mismatch = LastPerformance.matchingSets(assistance, {"exerciseId" => "assist",
            "loadType" => "weight", "unit" => "kg", "sets" => [[0, 5000, 9, null]]});
        var unitMismatch = LastPerformance.matchingSets(assistance, {"exerciseId" => "assist",
            "loadType" => "assistance", "unit" => "lb", "sets" => [[0, 3000, 8, null]]});
        var none = LastPerformance.matchingSets(assistance, null);
        return WorkoutTests.check(logger, LastPerformance.setFor(assisted, 0)[1] == 3000,
                "assistance must carry its actual value without progression") &&
            WorkoutTests.check(logger, mismatch == null && unitMismatch == null && none == null,
                "type or unit mismatch must not prefill from another load semantic");
    }

    (:test)
    function testLastPerformanceCacheBound(logger as Test.Logger) as Boolean {
        var cache = {};
        for (var i = 1; i <= 34; i++) {
            var exercise = {"exerciseId" => "exercise-" + i.toString(),
                "loadType" => "bodyweight", "loadUnit" => null,
                "slots" => [{"completed" => {"reps" => 8}}]};
            var ended = {"id" => "session-" + i.toString(), "sessionSeq" => i,
                "endedAt" => i, "status" => "completed", "completionKind" => "partial",
                "exercises" => [exercise]};
            cache = LastPerformance.merge(cache, ended);
        }
        return WorkoutTests.check(logger, cache.keys().size() == LastPerformance.MAX_CACHE_ENTRIES &&
                cache["exercise-1"] == null && cache["exercise-34"] != null,
            "the prefill cache must retain only the most recent bounded exercise records");
    }

    (:test)
    function testMalformedPrefillEntryDoesNotDiscardValidEntries(logger as Test.Logger) as Boolean {
        var cache = {};
        for (var i = 1; i <= 2; i++) {
            var exercise = {"exerciseId" => "exercise-" + i.toString(),
                "loadType" => "bodyweight", "loadUnit" => null,
                "slots" => [{"completed" => {"reps" => 8}}]};
            var ended = {"id" => "session-" + i.toString(), "sessionSeq" => i,
                "endedAt" => i, "status" => "completed", "completionKind" => "partial",
                "exercises" => [exercise]};
            cache = LastPerformance.merge(cache, ended);
        }
        cache["exercise-1"] = {"exerciseId" => "exercise-1", "loadType" => "bodyweight",
            "unit" => null, "sets" => ["malformed"]};
        var clean = LastPerformance.sanitizeCache(cache);
        return WorkoutTests.check(logger, clean["exercise-1"] == null && clean["exercise-2"] != null,
            "an invalid saved prefill entry must not discard other valid exercise entries");
    }
}
