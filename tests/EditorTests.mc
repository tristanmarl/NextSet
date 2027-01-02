import Toybox.Lang;
import Toybox.Test;

module EditorTests {

    (:test)
    function testEditorFieldsPerLoadType(logger as Test.Logger) as Boolean {
        var weight = EditorLogic.fields("weight");
        var assistance = EditorLogic.fields("assistance");
        var bodyweight = EditorLogic.fields("bodyweight");
        var timed = EditorLogic.fields("timed");
        var weightOk = weight.size() == 2 && Model.sameString(weight[0], "load100") &&
            Model.sameString(weight[1], "reps");
        var assistOk = assistance.size() == 2 && Model.sameString(assistance[0], "load100");
        var bodyOk = bodyweight.size() == 1 && Model.sameString(bodyweight[0], "reps");
        var timedOk = timed.size() == 1 && Model.sameString(timed[0], "durationSec");
        return WorkoutTests.check(logger, weightOk, "weight exercises edit weight then reps") &&
            WorkoutTests.check(logger, assistOk, "assistance exercises edit assistance then reps") &&
            WorkoutTests.check(logger, bodyOk, "bodyweight exercises edit reps only") &&
            WorkoutTests.check(logger, timedOk, "timed exercises edit the duration only") &&
            WorkoutTests.check(logger, EditorLogic.initialSelection() == 0, "the first row is preselected");
    }

    (:test)
    function testEditorModeTransitions(logger as Test.Logger) as Boolean {
        var enter = EditorLogic.modeAfterStart(EditorLogic.MODE_SELECT);
        var confirm = EditorLogic.modeAfterStart(EditorLogic.MODE_EDIT);
        var revert = EditorLogic.modeAfterBack(EditorLogic.MODE_EDIT);
        var closes = EditorLogic.backClosesEditor(EditorLogic.MODE_SELECT);
        var staysOpen = EditorLogic.backClosesEditor(EditorLogic.MODE_EDIT);
        return WorkoutTests.check(logger, enter == EditorLogic.MODE_EDIT, "START in SELECT enters the field") &&
            WorkoutTests.check(logger, confirm == EditorLogic.MODE_SELECT, "START in EDIT confirms and returns to SELECT") &&
            WorkoutTests.check(logger, revert == EditorLogic.MODE_SELECT, "BACK in EDIT returns to SELECT") &&
            WorkoutTests.check(logger, closes, "BACK in SELECT closes the editor") &&
            WorkoutTests.check(logger, !staysOpen, "BACK in EDIT does not close the editor");
    }

    (:test)
    function testEditorSelectionMoves(logger as Test.Logger) as Boolean {
        var down = EditorLogic.moveSelection(0, 2, 1);
        var up = EditorLogic.moveSelection(0, 2, -1);
        var single = EditorLogic.moveSelection(0, 1, 1);
        var none = EditorLogic.moveSelection(0, 0, 1);
        return WorkoutTests.check(logger, down == 1 && up == 1, "two fields wrap in both directions") &&
            WorkoutTests.check(logger, single == 0 && none == 0, "one or no field keeps the selection at 0");
    }

    (:test)
    function testSingleFieldEditorRules(logger as Test.Logger) as Boolean {
        var weight = EditorLogic.singleField("weight");
        var assist = EditorLogic.singleField("assistance");
        var timed = EditorLogic.singleField("timed");
        var body = EditorLogic.singleField("bodyweight");
        var fieldsOk = Model.sameString(weight, "load100") && Model.sameString(assist, "load100") &&
            Model.sameString(timed, "durationSec");
        var opens = EditorLogic.initialMode(true) == EditorLogic.MODE_EDIT &&
            EditorLogic.initialMode(false) == EditorLogic.MODE_SELECT;
        var startSavesSingle = EditorLogic.startSaves(true, EditorLogic.MODE_EDIT);
        var startKeepsTwoLevel = !EditorLogic.startSaves(false, EditorLogic.MODE_EDIT) &&
            !EditorLogic.startSaves(false, EditorLogic.MODE_SELECT);
        return WorkoutTests.check(logger, fieldsOk, "weight, assistance and timed have one field to change") &&
            WorkoutTests.check(logger, body == null, "bodyweight has no one-field editor") &&
            WorkoutTests.check(logger, opens, "the one-field editor opens in EDIT, the two-level one in SELECT") &&
            WorkoutTests.check(logger, startSavesSingle && startKeepsTwoLevel, "START saves only in the one-field editor");
    }

    (:test)
    function testAutomaticWeightStepDefault(logger as Test.Logger) as Boolean {
        var kg = Model.defaultIncrement100("kg");
        var lb = Model.defaultIncrement100("lb");
        var none = Model.defaultIncrement100(null);
        return WorkoutTests.check(logger, kg == 250 && none == 250, "the automatic step is 2.5 kg") &&
            WorkoutTests.check(logger, lb == 500, "the automatic step is 5 lb");
    }

    (:test)
    function testLastSetEditorRowsPerLoadType(logger as Test.Logger) as Boolean {
        var weight = EditorLogic.rows("weight");
        var assistance = EditorLogic.rows("assistance");
        var bodyweight = EditorLogic.rows("bodyweight");
        var timed = EditorLogic.rows("timed");
        var weightOk = weight.size() == 4 && Model.sameString(weight[0], "continue") &&
            Model.sameString(weight[1], "load100") && Model.sameString(weight[2], "reps") &&
            Model.sameString(weight[3], "delete");
        var assistOk = assistance.size() == 4 && Model.sameString(assistance[0], "continue") &&
            Model.sameString(assistance[3], "delete");
        var bodyOk = bodyweight.size() == 3 && Model.sameString(bodyweight[0], "continue") &&
            Model.sameString(bodyweight[1], "reps") && Model.sameString(bodyweight[2], "delete");
        var timedOk = timed.size() == 3 && Model.sameString(timed[0], "continue") &&
            Model.sameString(timed[1], "durationSec") && Model.sameString(timed[2], "delete");
        var deleteRow = EditorLogic.isDeleteRow(weight, 3) && !EditorLogic.isDeleteRow(weight, 1) &&
            !EditorLogic.isDeleteRow(weight, 4) && !EditorLogic.isDeleteRow(timed, -1);
        var continueRow = EditorLogic.isContinueRow(weight, 0) && !EditorLogic.isContinueRow(weight, 1) &&
            !EditorLogic.isContinueRow(timed, 3) && !EditorLogic.isContinueRow(timed, -1);
        var fieldsUnchanged = EditorLogic.fields("weight").size() == 2 && EditorLogic.fields("timed").size() == 1;
        var offsets = EditorLogic.fieldOffset(weight) == 1 && EditorLogic.fieldOffset(EditorLogic.fields("weight")) == 0;
        return WorkoutTests.check(logger, weightOk, "weight rows: Continue, weight, reps, Delete") &&
            WorkoutTests.check(logger, assistOk, "assistance rows start with Continue and end with Delete") &&
            WorkoutTests.check(logger, bodyOk, "bodyweight rows: Continue, reps, Delete") &&
            WorkoutTests.check(logger, timedOk, "timed rows: Continue, duration, Delete") &&
            WorkoutTests.check(logger, deleteRow, "only the last row is Delete") &&
            WorkoutTests.check(logger, continueRow, "only the first row is Continue") &&
            WorkoutTests.check(logger, offsets, "the Continue row shifts the field index by one") &&
            WorkoutTests.check(logger, fieldsUnchanged, "Continue and Delete are not stored fields");
    }

    (:test)
    function testLastSetEditorPreselectsContinue(logger as Test.Logger) as Boolean {
        var weight = EditorLogic.rows("weight");
        var timed = EditorLogic.rows("timed");
        var first = EditorLogic.initialSelection();
        var playOnContinue = Model.sameString(EditorLogic.startIcon(weight, 0, EditorLogic.MODE_SELECT), "play");
        var checkOnField = Model.sameString(EditorLogic.startIcon(weight, 1, EditorLogic.MODE_SELECT), "check");
        var checkOnDelete = Model.sameString(EditorLogic.startIcon(timed, 2, EditorLogic.MODE_SELECT), "check");
        var checkInEdit = Model.sameString(EditorLogic.startIcon(weight, 1, EditorLogic.MODE_EDIT), "check");
        var nextSet = Model.sameString(EditorLogic.startIcon(EditorLogic.fields("weight"), 0, EditorLogic.MODE_SELECT), "play");
        return WorkoutTests.check(logger, EditorLogic.isContinueRow(weight, first), "the last-set editor opens on Continue") &&
            WorkoutTests.check(logger, EditorLogic.isContinueRow(timed, first), "timed sets open on Continue too") &&
            WorkoutTests.check(logger, playOnContinue, "START shows play on Continue") &&
            WorkoutTests.check(logger, checkOnField && checkOnDelete && checkInEdit, "START shows a WorkoutTests.check on the other rows") &&
            WorkoutTests.check(logger, nextSet, "the next-set editor keeps the play icon");
    }

    (:test)
    function testHoldUpActionPerLoadType(logger as Test.Logger) as Boolean {
        var weight = Model.sameString(EditorLogic.holdUpAction("weight"), "weight");
        var assist = Model.sameString(EditorLogic.holdUpAction("assistance"), "weight");
        var timed = Model.sameString(EditorLogic.holdUpAction("timed"), "time");
        var body = Model.sameString(EditorLogic.holdUpAction("bodyweight"), "none");
        var unknown = Model.sameString(EditorLogic.holdUpAction(null), "none");
        return WorkoutTests.check(logger, weight && assist, "hold UP changes the weight of weight and assistance sets") &&
            WorkoutTests.check(logger, timed, "hold UP changes the time of timed sets") &&
            WorkoutTests.check(logger, body && unknown, "bodyweight has no hold-UP action");
    }

    (:test)
    function testBackOnSetScreenOpensLastLoggedSet(logger as Test.Logger) as Boolean {
        var none = {"slots" => [{"completed" => null}, {"completed" => null}],
            "warmupSlots" => [{"completed" => null}]};
        var working = {"slots" => [{"completed" => {"sequence" => 3}}, {"completed" => {"sequence" => 5}},
            {"completed" => null}], "warmupSlots" => [{"completed" => {"sequence" => 9}}]};
        var warmupOnly = {"slots" => [{"completed" => null}],
            "warmupSlots" => [{"completed" => {"sequence" => 1}}, {"completed" => {"sequence" => 2}}]};
        var noWarmups = {"slots" => [{"completed" => {"sequence" => 1}}, {"completed" => null}]};
        var noneSlot = SessionLogic.lastLoggedSlot(none);
        var workingSlot = SessionLogic.lastLoggedSlot(working);
        var warmupSlot = SessionLogic.lastLoggedSlot(warmupOnly);
        var plainSlot = SessionLogic.lastLoggedSlot(noWarmups);
        return WorkoutTests.check(logger, noneSlot == -1 && !EditorLogic.backOpensEditor(noneSlot),
                "with nothing logged BACK goes straight to the Overview") &&
            WorkoutTests.check(logger, workingSlot == 1 && EditorLogic.backOpensEditor(workingSlot),
                "BACK opens the working set logged last, not a later warmup") &&
            WorkoutTests.check(logger, warmupSlot == Model.WARMUP_BASE + 1, "warmups count only before any working set") &&
            WorkoutTests.check(logger, plainSlot == 0, "an exercise without warmups opens its logged set");
    }

    (:test)
    function testLastLoggedSlotFollowsDeleteAndLog(logger as Test.Logger) as Boolean {
        var made = Phase2Tests.phase2SupersetSession();
        if (made == null) {
            return WorkoutTests.check(logger, false, "fixture session is created");
        }
        var session = made as Dictionary;
        var id = Phase2Tests.phase2FirstSuperset(session)[0] as String;
        var actual = {"load100" => 5000, "reps" => 8};
        var one = SessionLogic.completeSet(session, id, 0, actual, 1790752200) as Dictionary;
        var two = SessionLogic.completeSet(one, id, 1, actual, 1790752300) as Dictionary;
        var afterUndo = SessionLogic.undoSet(two, id, 1) as Dictionary;
        var emptied = SessionLogic.undoSet(afterUndo, id, 0) as Dictionary;
        var slotTwo = SessionLogic.lastLoggedSlot(UiFormat.exercise(two, id) as Dictionary);
        var slotAfterUndo = SessionLogic.lastLoggedSlot(UiFormat.exercise(afterUndo, id) as Dictionary);
        var slotEmptied = SessionLogic.lastLoggedSlot(UiFormat.exercise(emptied, id) as Dictionary);
        return WorkoutTests.check(logger, slotTwo == 1, "the second set is the last logged") &&
            WorkoutTests.check(logger, slotAfterUndo == 0, "after deleting it the first set is the last") &&
            WorkoutTests.check(logger, slotEmptied == -1, "after deleting both nothing is logged");
    }

    (:test)
    function testOverviewAddSetRules(logger as Test.Logger) as Boolean {
        var made = Phase2Tests.phase2SupersetSession();
        if (made == null) {
            return WorkoutTests.check(logger, false, "fixture session is created");
        }
        var session = made as Dictionary;
        var id = Phase2Tests.phase2FirstSuperset(session)[0] as String;
        var before = UiFormat.exercise(session, id) as Dictionary;
        var plannedBefore = before["plannedSetCount"] as Number;
        var can = SessionLogic.canAddSet(session, id);
        var added = SessionLogic.addSet(session, id);
        var after = added == null ? null : UiFormat.exercise(added as Dictionary, id);
        var grew = after != null && (after as Dictionary)["plannedSetCount"] == plannedBefore + 1;
        var unknown = SessionLogic.canAddSet(session, "no-such-entry");
        var full = SessionLogic.copyDictionary(before);
        var fullSlots = [];
        for (var i = 0; i < Model.MAX_SETS; i++) {
            fullSlots.add({"draft" => {}, "completed" => null});
        }
        full["slots"] = fullSlots;
        var fullSession = SessionLogic.copyDictionary(session);
        var list = [];
        var original = session["exercises"] as Array;
        for (var i = 0; i < original.size(); i++) {
            list.add(Model.sameString((original[i] as Dictionary)["entryId"], id) ? full : original[i]);
        }
        fullSession["exercises"] = list;
        var atLimit = SessionLogic.canAddSet(fullSession, id);
        return WorkoutTests.check(logger, can && grew, "a set can be added to an exercise below the limit") &&
            WorkoutTests.check(logger, !unknown, "no set is added to an unknown exercise") &&
            WorkoutTests.check(logger, !atLimit && SessionLogic.addSet(fullSession, id) == null,
                "no set is added at the per-exercise limit");
    }

    // Presses UP (1) / DOWN (-1) from `value` and compares each result.
    function walk(logger as Test.Logger, value as Number, directions as Array, expected as Array,
                  step as Number, unit as String, opened as Number, label as String) as Boolean {
        var ok = true;
        for (var i = 0; i < directions.size(); i++) {
            value = EditorLogic.stepLoad(value, directions[i] as Number, step, 1, unit, opened);
            ok = WorkoutTests.check(logger, value == expected[i],
                label + " press " + (i + 1).toString() + " gives " + value.toString()) && ok;
        }
        return ok;
    }

    (:test)
    function testStepLandsOnRoundNumbers(logger as Test.Logger) as Boolean {
        var ok = walk(logger, 10250, [1, 1, -1, -1, -1], [10500, 11000, 10500, 10250, 10000],
            500, "lb", 10250, "5 lb from 102.5");
        ok = walk(logger, 4125, [1, 1, -1, -1, -1], [4250, 4500, 4250, 4125, 4000],
            250, "kg", 4125, "2.5 kg from 41.25") && ok;
        ok = walk(logger, 4125, [-1, 1, 1], [4000, 4125, 4250],
            250, "kg", 4125, "2.5 kg from 41.25 down first") && ok;
        ok = walk(logger, 2250, [1, 1, -1, -1, -1], [2300, 2400, 2300, 2250, 2200],
            100, "kg", 2250, "1 kg from 22.5") && ok;
        ok = walk(logger, 13500, [1, 1, -1], [14500, 15500, 14500],
            1000, "lb", 13500, "10 lb from 135") && ok;
        ok = walk(logger, 10250, [1, 1, -1, -1, -1], [10500, 11500, 10500, 10250, 10000],
            1000, "lb", 10250, "10 lb from 102.5") && ok;
        ok = walk(logger, 6250, [1, 1], [6750, 7250], 500, "kg", 6250, "5 kg from 62.5 stays on 2.5") && ok;
        // Steps only an old per-exercise override can hold: they must not drift onto 2.5 kg.
        ok = walk(logger, 6000, [1, 1, 1, -1], [6400, 6800, 7200, 6800],
            400, "kg", 6000, "4 kg from 60") && ok;
        return walk(logger, 6200, [1, -1, -1], [6400, 6200, 6000], 400, "kg", 6200, "4 kg from 62") && ok;
    }

    (:test)
    function testStepOnGridIsAFullStep(logger as Test.Logger) as Boolean {
        var up = EditorLogic.stepLoad(6000, 1, 250, 1, "kg", 6000);
        var down = EditorLogic.stepLoad(6000, -1, 250, 1, "kg", 6000);
        var fast = EditorLogic.stepLoad(6000, 1, 250, 4, "kg", 6000);
        var pounds = EditorLogic.stepLoad(13500, -1, 500, 2, "lb", 13500);
        var ok = WorkoutTests.check(logger, up == 6250 && down == 5750, "single steps as before");
        return WorkoutTests.check(logger, fast == 7000 && pounds == 12500, "multiplied steps as before") && ok;
    }

    (:test)
    function testStepMultipliedFromOffGrid(logger as Test.Logger) as Boolean {
        var twoUp = EditorLogic.stepLoad(10250, 1, 500, 2, "lb", 10250);
        var fourUp = EditorLogic.stepLoad(10250, 1, 500, 4, "lb", 10250);
        var twoDown = EditorLogic.stepLoad(10250, -1, 500, 2, "lb", 10250);
        var fourDown = EditorLogic.stepLoad(10250, -1, 500, 4, "lb", 10250);
        // A fast press may pass the opening value.
        var passes = EditorLogic.stepLoad(11000, -1, 500, 2, "lb", 10250);
        var ok = WorkoutTests.check(logger, twoUp == 11000 && fourUp == 12000, "up: to the grid, then full steps");
        ok = WorkoutTests.check(logger, twoDown == 9500 && fourDown == 8500, "down: to the grid, then full steps") && ok;
        return WorkoutTests.check(logger, passes == 10000, "no stop at the opening value when multiplied") && ok;
    }

    (:test)
    function testStepClampsAndBadStep(logger as Test.Logger) as Boolean {
        var floor = EditorLogic.stepLoad(0, -1, 250, 1, "kg", 0);
        var floorOff = EditorLogic.stepLoad(100, -1, 250, 4, "kg", 100);
        var top = EditorLogic.stepLoad(Model.MAX_LOAD100, 1, 250, 1, "kg", Model.MAX_LOAD100);
        var topFast = EditorLogic.stepLoad(Model.MAX_LOAD100 - 10, 1, 500, 4, "lb", 0);
        var none = EditorLogic.stepLoad(4125, 1, 0, 1, "kg", 4125);
        var negative = EditorLogic.stepLoad(4125, -1, -250, 2, "kg", 4125);
        var ok = WorkoutTests.check(logger, floor == 0 && floorOff == 0, "not below 0");
        ok = WorkoutTests.check(logger, top == Model.MAX_LOAD100 && topFast == Model.MAX_LOAD100, "not above MAX") && ok;
        return WorkoutTests.check(logger, none == 4125 && negative == 4125, "a step of 0 or less changes nothing") && ok;
    }

    (:test)
    function testPromptedWeightSteps(logger as Test.Logger) as Boolean {
        var up = QuestionLogic.stepValue(102.5, 1, 5, "lb", 102.5);
        var down = QuestionLogic.stepValue(up, -1, 5, "lb", 102.5);
        var kg = QuestionLogic.stepValue(100, 1, 2.5, "kg", 100);
        var kgOff = QuestionLogic.stepValue(101, -1, 2.5, "kg", 101);
        var floor = QuestionLogic.stepValue(0, -1, 5, "lb", 0);
        var shown = QuestionLogic.format(up, true) + " " + QuestionLogic.format(kg, true);
        var ok = WorkoutTests.check(logger, up == 105 && down == 102.5, "lb: round number, then back to the suggestion");
        ok = WorkoutTests.check(logger, kg == 102.5 && kgOff == 100 && floor == 0, "kg steps and the floor") && ok;
        return WorkoutTests.check(logger, Model.sameString(shown, "105 102.5"), "shown as " + shown) && ok;
    }

    (:test)
    function testPromptedOtherValuesStepAsBefore(logger as Test.Logger) as Boolean {
        var percent = QuestionLogic.stepValue(80.5, 1, 1, "%", 80.5);
        var plain = QuestionLogic.stepValue(0, -1, 1, "", 0);
        var huge = QuestionLogic.stepValue(1102, 1, 5, "lb", 1102);
        var ok = WorkoutTests.check(logger, percent == 81.5 && plain == 0, "no grid without kg or lb");
        return WorkoutTests.check(logger, huge == 1107, "a weight above the set limit is not cut") && ok;
    }

    // Overview selection follows entryId across reorders/inserts, and takes the replacement when gone.
    (:test)
    function testOverviewSelectionTracksEntryId(logger as Test.Logger) as Boolean {
        var list = [{"entryId" => "e1"}, {"entryId" => "e2"}, {"entryId" => "e3"}];
        var moved = [{"entryId" => "e3"}, {"entryId" => "e1"}, {"entryId" => "e2"}];
        var inserted = [{"entryId" => "e4"}, {"entryId" => "e1"}, {"entryId" => "e2"}, {"entryId" => "e3"}];
        var removedMid = [{"entryId" => "e1"}, {"entryId" => "e3"}];
        var removedLast = [{"entryId" => "e1"}, {"entryId" => "e2"}];
        Test.assertEqual(2, UiFormat.selectedIndex(moved, "e2", 1));
        Test.assertEqual(2, UiFormat.selectedIndex(inserted, "e2", 1));
        // e2 removed at index 1: e3 took its place at index 1.
        Test.assertEqual(1, UiFormat.selectedIndex(removedMid, "e2", 1));
        // e3 removed at index 2 (last): clamps to new last index 1.
        Test.assertEqual(1, UiFormat.selectedIndex(removedLast, "e3", 2));
        Test.assertEqual(0, UiFormat.selectedIndex([], "e1", 0));
        return true;
    }
}
