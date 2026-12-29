import Toybox.Application;
import Toybox.Lang;
import Toybox.Test;

// The controller's day list, Home's use of it, and the reply fields the projection frees.
module HomeDaysTests {

    function reply(name as String, withExtras as Boolean) as Dictionary {
        var result = Phase2Tests.phase2ApiWorkout(name, 1790752141000l, "Row", false, false, "d");
        var workout = (result["data"] as Dictionary)["workout"] as Dictionary;
        var entry = (workout["entries"] as Array)[0] as Dictionary;
        if (withExtras) {
            entry["imageUrl"] = "https://example.invalid/x";
            entry["description"] = "text";
        } else {
            var sets = rawSets(entry);
            for (var i = 0; i < sets.size(); i++) {
                var set = sets[i] as Dictionary;
                set.remove("loading");
                set.remove("plates");
                set.remove("originalWeight");
            }
        }
        return result;
    }

    // Working sets and warmups of a raw entry.
    function rawSets(entry as Dictionary) as Array {
        var all = (entry["sets"] as Array).slice(0, null);
        all.addAll(entry["warmupSets"] as Array);
        return all;
    }

    // Deep equality of two projected routines.
    function same(a as Object?, b as Object?) as Boolean {
        if (a instanceof Dictionary) {
            if (!(b instanceof Dictionary) || (a as Dictionary).size() != (b as Dictionary).size()) {
                return false;
            }
            var keys = (a as Dictionary).keys();
            for (var i = 0; i < keys.size(); i++) {
                if (!(b as Dictionary).hasKey(keys[i]) ||
                    !same((a as Dictionary)[keys[i]], (b as Dictionary)[keys[i]])) {
                    return false;
                }
            }
            return true;
        }
        if (a instanceof Array) {
            if (!(b instanceof Array) || (a as Array).size() != (b as Array).size()) {
                return false;
            }
            for (var i = 0; i < (a as Array).size(); i++) {
                if (!same((a as Array)[i], (b as Array)[i])) {
                    return false;
                }
            }
            return true;
        }
        return a == null ? b == null : b != null && a.equals(b);
    }

    (:test)
    function testProjectionFreesUnusedFields(logger as Test.Logger) as Boolean {
        var full = reply("Day", true);
        var fromFull = Catalog.parseRoutine(full, 1, 1);
        var fromBare = Catalog.parseRoutine(reply("Day", false), 1, 1);
        var workout = (full["data"] as Dictionary)["workout"] as Dictionary;
        var entry = (workout["entries"] as Array)[0] as Dictionary;
        var gone = !entry.hasKey("imageUrl") && !entry.hasKey("description");
        var sets = rawSets(entry);
        for (var i = 0; i < sets.size(); i++) {
            var set = sets[i] as Dictionary;
            gone = gone && !set.hasKey("loading") && !set.hasKey("plates") &&
                !set.hasKey("originalWeight") && set.hasKey("weight");
        }
        var ok = WorkoutTests.check(logger, gone && sets.size() == 3, "unused raw fields are gone");
        return WorkoutTests.check(logger, fromFull != null && same(fromFull, fromBare),
            "the routine equals the one from a reply without them") && ok;
    }

    function routine(seq as Number, day as Number, name as String) as Dictionary {
        var result = Catalog.parseRoutine(Phase2Tests.phase2ApiWorkout(name, 1790752141000l, "Row",
            false, false, "d"), seq, day) as Dictionary;
        result["dayInWeek"] = day;
        return result;
    }

    // Commits the routines and pivots the controller to them, as the end of a sync does.
    function pivot(controller as SessionController, store as Store, seq as Number,
                   names as Array, nextDay as Number) as Boolean {
        var ids = [];
        var first = null;
        for (var i = 0; i < names.size(); i++) {
            var item = routine(seq, i + 1, names[i] as String);
            if (first == null) {
                first = item;
            }
            ids.add(item["id"]);
            if (!store.commitPair("routine." + (item["id"] as String), item)) {
                return false;
            }
        }
        return controller.applyRoutineSync({"sequence" => seq, "phase" => "probed", "index" => ids.size(),
            "programId" => (first as Dictionary)["programId"], "programName" => "P",
            "nextWeek" => (first as Dictionary)["week"], "nextDay" => nextDay, "routineIds" => ids});
    }

    function dayNames(days as Array) as String {
        var text = "";
        for (var i = 0; i < days.size(); i++) {
            var day = days[i] as Dictionary;
            text += (day["name"] as String) + ":" + day["dayInWeek"].toString() + " ";
        }
        return text;
    }

    function routineReads(store as UploadStoreTests.UploadMemoryStore, from as Number) as Number {
        var count = 0;
        for (var i = from; i < store.reads.size(); i++) {
            var key = store.reads[i] as String;
            if (key.find("routine.") == 0 || key.find("config.") == 0) {
                count++;
            }
        }
        return count;
    }

    (:test)
    function testDayListWithoutRoutines(logger as Test.Logger) as Boolean {
        var controller = new SessionController(new UploadStoreTests.UploadMemoryStore());
        return WorkoutTests.check(logger, controller.routineDays().size() == 0 &&
            controller.nextRoutineId() == null, "no synced days");
    }

    (:test)
    function testDayListReadOnce(logger as Test.Logger) as Boolean {
        var store = new UploadStoreTests.UploadMemoryStore();
        var seed = routine(1, 1, "A");
        SyncTests.syncSeedStore(store, seed);
        var controller = new SessionController(store);
        var days = controller.routineDays();
        var day = days[0] as Dictionary;
        var content = days.size() == 1 && Model.sameString(day["id"], seed["id"]) &&
            Model.sameString(day["name"], "A") && day["week"] == seed["week"] &&
            day["dayInWeek"] == 1 && day["empty"] == false && !day.hasKey("entries");
        var ok = WorkoutTests.check(logger, content &&
            Model.sameString(controller.nextRoutineId(), seed["id"]), "list and next id from the config");
        var reads = store.reads.size();
        var kept = controller.routineDays().size() == 1 &&
            Model.sameString(controller.nextRoutineId(), seed["id"]);
        var header = controller.syncConfig();
        var ids = controller.routineIds();
        ok = WorkoutTests.check(logger, kept, "the list is kept") && ok;
        ok = WorkoutTests.check(logger, header != null && ids.size() == 1, "the sync still gets header and ids") && ok;
        var routineLoads = 0;
        for (var i = reads; i < store.reads.size(); i++) {
            if ((store.reads[i] as String).find("routine.") == 0) {
                routineLoads++;
            }
        }
        return WorkoutTests.check(logger, routineLoads == 0, "no routine is read again") && ok;
    }

    (:test)
    function testDayListReplacedByPivot(logger as Test.Logger) as Boolean {
        var store = new UploadStoreTests.UploadMemoryStore();
        SyncTests.syncSeedStore(store, routine(1, 1, "A"));
        var controller = new SessionController(store);
        controller.routineDays();
        var applied = pivot(controller, store, 2, ["B", "C"], 2);
        var reads = store.reads.size();
        var names = dayNames(controller.routineDays());
        var next = controller.nextRoutineId();
        var ok = WorkoutTests.check(logger, applied && Model.sameString(names, "B:1 C:2 "),
            "the pivot replaces the list: " + names);
        ok = WorkoutTests.check(logger, Model.sameString(next, Catalog.routineId(2, 2)), "next id follows") && ok;
        return WorkoutTests.check(logger, routineReads(store, reads) == 0,
            "without loading the config again") && ok;
    }

    // A real HomeView over the app's controller: it keeps the selected week/day across a sync.
    (:test)
    function testHomeKeepsSelectedDayAcrossSync(logger as Test.Logger) as Boolean {
        Application.Storage.clearValues();
        var controller = getApp().controller();
        var store = new Store();
        var first = pivot(controller, store, 5, ["A", "B", "C"], 1);
        var home = new HomeView();
        home.onShow();
        var start = home.selectedTemplateId();
        home.moveRoutine(1);
        var moved = home.selectedTemplateId();
        var second = pivot(controller, store, 6, ["A", "B", "C"], 3);
        home.onShow();
        var after = home.selectedTemplateId();
        var ok = WorkoutTests.check(logger, first && second &&
            Model.sameString(start, Catalog.routineId(5, 1)), "starts on the next day");
        ok = WorkoutTests.check(logger, Model.sameString(moved, Catalog.routineId(5, 2)), "moved to day 2") && ok;
        ok = WorkoutTests.check(logger, Model.sameString(after, Catalog.routineId(6, 2)),
            "day 2 stays selected after the sync") && ok;
        Application.Storage.clearValues();
        return ok;
    }
}
