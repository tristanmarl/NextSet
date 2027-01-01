import Toybox.Lang;
import Toybox.Test;

// Random phone changes on a random session (LiveMergeTests' day).
module LiveMergeFuzzTests {

    // Changes the reply the way Liftosaur's phone could.
    function change(next as Dictionary) as Void {
        var entries = LiveMergeTests.entriesOf(next);
        var entry = entries[Fuzz.rand(entries.size())] as Dictionary;
        var sets = entry["sets"] as Array;
        if (sets.size() == 0) {
            return;
        }
        var target = sets[Fuzz.rand(sets.size())] as Dictionary;
        var weights = ["0kg", "20kg", "42.5kg", "60kg", "135lb"];
        var weight = weights[Fuzz.rand(weights.size())] as String;
        switch (Fuzz.rand(11)) {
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

    // The ids of the logged sets; of the watch's own only when phone is false.
    function logged(session as Dictionary) as Array {
        var result = [];
        var exercises = session["exercises"] as Array;
        for (var e = 0; e < exercises.size(); e++) {
            var lists = [exercises[e]["slots"], exercises[e]["warmupSlots"]];
            for (var l = 0; l < lists.size(); l++) {
                var slots = lists[l];
                for (var s = 0; slots instanceof Array && s < (slots as Array).size(); s++) {
                    var slot = (slots as Array)[s] as Dictionary;
                    var completed = slot["completed"];
                    if (completed != null && completed["phone"] != true) {
                        result.add(slot["sid"]);
                    }
                }
            }
        }
        return result;
    }

    function oneCase(seed as Number) as Boolean {
        Fuzz.begin(seed);
        var state = LiveMergeTests.start(LiveMergeTests.day());
        var next = LiveMergeTests.day();
        for (var round = 0; round < 4; round++) {
            press(state);
            press(state);
            change(next);
            var before = logged(state["session"] as Dictionary);
            var seen = state["seen"] as Dictionary;
            var nothingShown = seed % 2 == 0;
            if (nothingShown) {
                seen = {};
            }
            state["seen"] = seen;
            var result = LiveMergeTests.apply(state, next);
            if (!LiveMergeTests.valid(state)) {
                return false;
            }
            // Without a reply that showed it, no set logged on the watch is lost.
            if (nothingShown) {
                var after = logged(state["session"] as Dictionary);
                for (var i = 0; i < before.size(); i++) {
                    if (before[i] != null && !UploadLogic.containsString(after, before[i])) {
                        return false;
                    }
                }
            }
            // The same reply again changes nothing.
            var again = LiveMergeTests.merge(state["session"] as Dictionary,
                state["record"] as Dictionary, next, seen);
            if (again != null && (again["session"] != state["session"] ||
                    again["record"] != state["record"])) {
                return false;
            }
        }
        return true;
    }

    function run(logger as Test.Logger, from as Number) as Boolean {
        var failed = 0;
        for (var seed = from; seed < from + 40; seed++) {
            if (!oneCase(seed)) {
                logger.debug("FUZZ merge seed=" + seed.toString());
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
