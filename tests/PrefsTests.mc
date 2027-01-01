import Toybox.Lang;
import Toybox.Test;

// The phone settings, the key's move from storage to the property, and the weight step.
module PrefsTests {

    const KEY = "lftsk_test_fake_0000";
    const OTHER = "lftsk_test_fake_1111";

    // A store that still has the key in the 0.6.x domain.
    function legacyStore() as UploadStoreTests.UploadMemoryStore {
        var store = new UploadStoreTests.UploadMemoryStore();
        store.commitPair("apikey", {"key" => KEY});
        return store;
    }

    function hasLegacy(store as UploadStoreTests.UploadMemoryStore) as Boolean {
        return store.loadPair("apikey") != null;
    }

    (:test)
    function testDefaultsAndBadValues(logger as Test.Logger) as Boolean {
        Prefs.useTestStore({});
        var missing = Prefs.defaultRestSec() == 90 && Prefs.vibration() && Prefs.saveGarminActivity();
        var steps = Prefs.stepKg100() == 250 && Prefs.stepLb100() == 500;
        var texts = Prefs.apiKey() == null && Model.sameString(Prefs.webhookUrl(), "") &&
            Prefs.liveSync() == 0;
        var ok = WorkoutTests.check(logger, missing && steps && texts, "missing values are the defaults");
        Prefs.useTestStore({"defaultRestSec" => "60", "vibration" => 0, "saveGarminActivity" => "no",
            "stepKg" => "100", "stepLb" => true, "liftosaurKey" => 7, "webhookUrl" => 7,
            "liveSync" => "1"});
        var wrong = Prefs.defaultRestSec() == 90 && Prefs.vibration() && Prefs.saveGarminActivity() &&
            Prefs.stepKg100() == 250 && Prefs.stepLb100() == 500 && Prefs.liveSync() == 0;
        ok = WorkoutTests.check(logger, wrong && Prefs.apiKey() == null &&
            Model.sameString(Prefs.webhookUrl(), ""), "wrong types are the defaults") && ok;
        Prefs.useTestStore({"defaultRestSec" => -1, "stepKg" => 300, "stepLb" => 200,
            "liveSync" => 3});
        var range = Prefs.defaultRestSec() == 90 && Prefs.stepKg100() == 250 && Prefs.stepLb100() == 500 &&
            Prefs.liveSync() == 0;
        Prefs.useTestStore({"defaultRestSec" => Model.MAX_REST_SEC + 1});
        range = range && Prefs.defaultRestSec() == 90;
        return WorkoutTests.check(logger, range, "out of range is the default") && ok;
    }

    (:test)
    function testValuesCacheAndReload(logger as Test.Logger) as Boolean {
        var values = {"defaultRestSec" => 0, "vibration" => false, "saveGarminActivity" => false,
            "stepKg" => 125, "stepLb" => 1000, "liveSync" => 1, "webhookUrl" => "  https://example.invalid/a \n"};
        Prefs.useTestStore(values);
        var read = Prefs.defaultRestSec() == 0 && !Prefs.vibration() && !Prefs.saveGarminActivity() &&
            Prefs.stepKg100() == 125 && Prefs.stepLb100() == 1000 && Prefs.liveSync() == 1;
        var trimmed = Model.sameString(Prefs.webhookUrl(), "https://example.invalid/a");
        var ok = WorkoutTests.check(logger, read && trimmed, "valid values are read, the address trimmed");
        values["defaultRestSec"] = 30;
        var cached = Prefs.defaultRestSec() == 0;
        Prefs.reload();
        var fresh = Prefs.defaultRestSec() == 30;
        var written = Prefs.setDefaultRestSec(45) && Prefs.defaultRestSec() == 45 &&
            values["defaultRestSec"] == 45;
        return WorkoutTests.check(logger, cached && fresh && written, "cached until reload or write") && ok;
    }

    (:test)
    function testKeyMovesAndOldCopyStaysOneLaunch(logger as Test.Logger) as Boolean {
        var store = legacyStore();
        var first = Model.sameString(store.loadApiKey(), KEY);
        var copied = Model.sameString(store.readKeyProperty(), KEY);
        var again = Model.sameString(store.loadApiKey(), KEY) && hasLegacy(store);
        var ok = WorkoutTests.check(logger, first && copied && again,
            "copied, and kept while the property may not be on disk");
        // Killed before the property reached the disk: it is empty at the next launch.
        var lost = SyncStageTests.relaunch(store);
        lost.values().remove("prop.key");
        var recovered = Model.sameString(lost.loadApiKey(), KEY) && hasLegacy(lost);
        ok = WorkoutTests.check(logger, recovered, "a lost property is filled again") && ok;
        // The next launch finds it: now the old copy goes.
        var next = SyncStageTests.relaunch(lost);
        var kept = Model.sameString(next.loadApiKey(), KEY);
        return WorkoutTests.check(logger, kept && !hasLegacy(next) &&
            Model.sameString(next.loadApiKey(), KEY), "deleted once the property is proven") && ok;
    }

    (:test)
    function testKeyBothPresent(logger as Test.Logger) as Boolean {
        var store = legacyStore();
        store.writeKeyProperty("  " + OTHER + "\n");
        var won = Model.sameString(store.loadApiKey(), OTHER);
        var ok = WorkoutTests.check(logger, won && !hasLegacy(store), "the property wins, trimmed");
        // Something that is no key leaves the old one in use and both in place.
        var bad = legacyStore();
        bad.writeKeyProperty("not a key");
        var old = Model.sameString(bad.loadApiKey(), KEY);
        var untouched = Model.sameString(bad.readKeyProperty(), "not a key") && hasLegacy(bad);
        ok = WorkoutTests.check(logger, old && untouched, "an invalid property does not replace it") && ok;
        bad.deleteApiKey();
        return WorkoutTests.check(logger, bad.loadApiKey() == null && !hasLegacy(bad),
            "clear removes both") && ok;
    }

    (:test)
    function testKeyWriteFailureKeepsOld(logger as Test.Logger) as Boolean {
        var store = legacyStore();
        store.keyWriteFails = true;
        var works = Model.sameString(store.loadApiKey(), KEY) && Model.sameString(store.loadApiKey(), KEY);
        var next = SyncStageTests.relaunch(store);
        next.keyWriteFails = true;
        var still = Model.sameString(next.loadApiKey(), KEY) && hasLegacy(next);
        var ok = WorkoutTests.check(logger, works && still, "a failed write deletes nothing");
        next.failNextWrite("apikey.b");
        var refused = !next.saveApiKey(OTHER) && !next.deleteApiKey();
        return WorkoutTests.check(logger, refused, "save and clear report the failure") && ok;
    }

    (:test)
    function testKeyReadBackDiffersKeepsOld(logger as Test.Logger) as Boolean {
        var store = legacyStore();
        store.keyWriteMangles = true;
        var works = Model.sameString(store.loadApiKey(), KEY);
        var undone = Model.sameString(store.readKeyProperty(), "");
        var next = SyncStageTests.relaunch(store);
        next.keyWriteMangles = true;
        var still = Model.sameString(next.loadApiKey(), KEY) && hasLegacy(next);
        return WorkoutTests.check(logger, works && undone && still,
            "a copy that reads back differently never wins");
    }

    (:test)
    function testKeyClearedOnPhoneInTheCopyLaunch(logger as Test.Logger) as Boolean {
        var store = legacyStore();
        store.loadApiKey();
        store.values()["prop.key"] = "";
        var gone = store.loadApiKey() == null && !hasLegacy(store);
        return WorkoutTests.check(logger, gone, "a key cleared on the phone stays cleared");
    }

    (:test)
    function testTypedKeyThenNormalLaunch(logger as Test.Logger) as Boolean {
        var store = new UploadStoreTests.UploadMemoryStore();
        var controller = QueueTests.fake(store);
        var saved = controller.saveKey(" " + KEY + " ") == null;
        var both = Model.sameString(store.readKeyProperty(), KEY) && hasLegacy(store);
        var next = SyncStageTests.relaunch(store);
        var kept = Model.sameString(next.loadApiKey(), KEY);
        return WorkoutTests.check(logger, saved && both && kept && !hasLegacy(next),
            "a safety copy for one launch, then only the property");
    }

    // The property after a crash: empty, or whatever was last on disk.
    function crashed(store as UploadStoreTests.UploadMemoryStore, onDisk as String)
        as UploadStoreTests.UploadMemoryStore {
        var next = SyncStageTests.relaunch(store);
        next.values()["prop.key"] = onDisk;
        return next;
    }

    (:test)
    function testTypedKeySurvivesCrash(logger as Test.Logger) as Boolean {
        var store = new UploadStoreTests.UploadMemoryStore();
        store.saveApiKey(KEY);
        var next = crashed(store, "");
        var typed = Model.sameString(next.loadApiKey(), KEY) && Model.sameString(next.readKeyProperty(), KEY);
        var ok = WorkoutTests.check(logger, typed, "the typed key after a crash");
        // An older key is on disk, a new one is typed, then another, then the app dies.
        var old = new UploadStoreTests.UploadMemoryStore();
        old.writeKeyProperty(KEY);
        old.saveApiKey(OTHER + "a");
        old.saveApiKey(OTHER);
        var after = crashed(old, KEY);
        var newest = Model.sameString(after.loadApiKey(), OTHER) &&
            Model.sameString(after.readKeyProperty(), OTHER) && hasLegacy(after);
        ok = WorkoutTests.check(logger, newest, "the new key, not the older one on disk") && ok;
        var last = SyncStageTests.relaunch(after);
        return WorkoutTests.check(logger, Model.sameString(last.loadApiKey(), OTHER) && !hasLegacy(last),
            "then only the property") && ok;
    }

    (:test)
    function testKeyReplaced(logger as Test.Logger) as Boolean {
        var store = new UploadStoreTests.UploadMemoryStore();
        store.saveApiKey(KEY);
        var next = SyncStageTests.relaunch(store);
        next.loadApiKey();
        next.saveApiKey(OTHER);
        var replaced = Model.sameString(next.loadApiKey(), OTHER);
        var last = SyncStageTests.relaunch(next);
        var kept = Model.sameString(last.loadApiKey(), OTHER) && !hasLegacy(last);
        // Changed on the phone after that: the property wins.
        store = new UploadStoreTests.UploadMemoryStore();
        store.saveApiKey(KEY);
        var phone = crashed(store, OTHER);
        var won = Model.sameString(phone.loadApiKey(), OTHER) && !hasLegacy(phone);
        return WorkoutTests.check(logger, replaced && kept && won, "replaced on the watch or the phone");
    }

    (:test)
    function testTypedKeyClearedOnPhone(logger as Test.Logger) as Boolean {
        var store = new UploadStoreTests.UploadMemoryStore();
        store.saveApiKey(KEY);
        store.values()["prop.key"] = "";
        return WorkoutTests.check(logger, store.loadApiKey() == null && !hasLegacy(store),
            "cleared on the phone in the same launch");
    }

    (:test)
    function testTypedKeyChangedBackOnPhone(logger as Test.Logger) as Boolean {
        var store = new UploadStoreTests.UploadMemoryStore();
        store.writeKeyProperty(KEY);
        store.saveApiKey(OTHER);
        store.values()["prop.key"] = KEY;
        var phone = Model.sameString(store.loadApiKey(), KEY) &&
            Model.sameString(store.readKeyProperty(), KEY) && !hasLegacy(store);
        var next = SyncStageTests.relaunch(store);
        var stays = Model.sameString(next.loadApiKey(), KEY);
        var ok = WorkoutTests.check(logger, phone && stays, "the phone's older key wins in the same launch");
        // A second key whose property write fails is still the newest one.
        var failing = new UploadStoreTests.UploadMemoryStore();
        failing.saveApiKey(KEY);
        failing.keyWriteFails = true;
        var saved = failing.saveApiKey(OTHER) && Model.sameString(failing.loadApiKey(), OTHER);
        return WorkoutTests.check(logger, saved && hasLegacy(failing), "a failed property write keeps the copy") && ok;
    }

    (:test)
    function testOneFailedWriteStillSaves(logger as Test.Logger) as Boolean {
        var store = new UploadStoreTests.UploadMemoryStore();
        store.failNextWrite("apikey.a");
        var saved = store.saveApiKey(KEY) && Model.sameString(store.loadApiKey(), KEY);
        var ok = WorkoutTests.check(logger, saved, "the property alone is enough");
        var old = new UploadStoreTests.UploadMemoryStore();
        old.writeKeyProperty(KEY);
        old.keyWriteFails = true;
        var copied = old.saveApiKey(OTHER) && Model.sameString(old.loadApiKey(), OTHER);
        var next = SyncStageTests.relaunch(old);
        var moved = Model.sameString(next.loadApiKey(), OTHER) &&
            Model.sameString(next.readKeyProperty(), OTHER);
        return WorkoutTests.check(logger, copied && moved,
            "the copy alone is enough and is copied at the next launch") && ok;
    }

    function entryIncrement(unit as String, settings as Dictionary, overrides as Dictionary?) as Number {
        var routine = Catalog.parseRoutine(ProbeTests.dayReply("A", 1, 1, "s"), 1, 1) as Dictionary;
        var entry = (routine["entries"] as Array)[0] as Dictionary;
        entry["unit"] = unit;
        entry["increment100"] = Model.defaultIncrement100(unit);
        var config = {"routines" => [routine], "settings" => settings};
        if (overrides != null) {
            var named = {};
            named[entry["name"]] = overrides["step"];
            config["incrementOverrides"] = named;
        }
        var session = Catalog.createSession(routine["id"] as String, "st-1", 1, 1790752141, null,
            config) as Dictionary;
        return (session["exercises"] as Array)[0]["weightIncrement100"] as Number;
    }

    (:test)
    function testStepPerUnitAndOverride(logger as Test.Logger) as Boolean {
        var settings = {"defaultRestSec" => 90, "stepKg100" => 125, "stepLb100" => 1000};
        var units = entryIncrement("kg", settings, null) == 125 &&
            entryIncrement("lb", settings, null) == 1000;
        var override = entryIncrement("kg", settings, {"step" => 500}) == 500;
        var none = entryIncrement("kg", {"defaultRestSec" => 90}, null) == 250;
        return WorkoutTests.check(logger, units && override && none,
            "the step of the unit; a stored override wins");
    }

    (:test)
    function testWorkoutTakesTheSettings(logger as Test.Logger) as Boolean {
        var controller = QueueTests.fake(RefreshTests.cachedStore());
        Prefs.useTestStore({"stepKg" => 100, "defaultRestSec" => 42, "saveGarminActivity" => false});
        var id = (controller.routineDays()[0] as Dictionary)["id"] as String;
        var started = controller.prepareWorkoutStart(id, 1790752141) && controller.reserveWorkoutStart() &&
            controller.commitWorkoutStart(1790752141);
        var exercise = ((controller.session() as Dictionary)["exercises"] as Array)[0] as Dictionary;
        var step = exercise["weightIncrement100"] == 100;
        Prefs.setValue("stepKg", 500);
        controller.settingsChanged();
        exercise = ((controller.session() as Dictionary)["exercises"] as Array)[0] as Dictionary;
        return WorkoutTests.check(logger, started && step && exercise["weightIncrement100"] == 100,
            "read at the start; a running workout is not changed");
    }

    (:test)
    function testMigratePrefs(logger as Test.Logger) as Boolean {
        var store = RefreshTests.cachedStore();
        var config = SessionLogic.copyDictionary(store.loadPair("config") as Dictionary);
        config["settings"] = {"defaultRestSec" => 45, "vibrationEnabled" => false};
        store.commitPair("config", config);
        var controller = QueueTests.fake(store);
        controller.migratePrefs();
        var copied = controller.defaultRestSec() == 45 && !controller.vibrationEnabled();
        var stored = ((store.loadPair("config") as Dictionary)["settings"] as Dictionary)["defaultRestSec"] == 45;
        Prefs.setValue("defaultRestSec", 90);
        controller.migratePrefs();
        var once = controller.defaultRestSec() == 90;
        var ok = WorkoutTests.check(logger, copied && stored && once, "non-default values move once");
        var other = SyncStageTests.relaunch(store);
        other.values().remove("prefs.migrated");
        Prefs.useTestStore({"defaultRestSec" => 120});
        QueueTests.fake(other).migratePrefs();
        return WorkoutTests.check(logger, Prefs.defaultRestSec() == 120,
            "a value set on the phone is kept") && ok;
    }

    (:test)
    function testNewKeyStartsASync(logger as Test.Logger) as Boolean {
        LiftosaurLogic.saveSyncTime(1790752141);
        var store = RefreshTests.cachedStore();
        var controller = QueueTests.fake(store);
        controller.hasKey();
        controller.settingsChanged();
        QueueTests.drive(controller);
        var same = QueueTests.idle(controller);
        store.writeKeyProperty(OTHER);
        controller.settingsChanged();
        var later = QueueTests.idle(controller);
        QueueTests.drive(controller);
        var synced = QueueTests.asking(controller, Liftosaur.REQ_SYNC_NEXT, null);
        return WorkoutTests.check(logger, same && later && synced,
            "a new key syncs from the timer; the same key does not");
    }

    (:test)
    function testFirstKeyFromPhoneStartsASync(logger as Test.Logger) as Boolean {
        var store = new UploadStoreTests.UploadMemoryStore();
        var controller = QueueTests.fake(store);
        controller.retryUploads();
        controller.launchRefresh(1790752141);
        store.writeKeyProperty(KEY);
        controller.settingsChanged();
        QueueTests.drive(controller);
        return WorkoutTests.check(logger, QueueTests.asking(controller, Liftosaur.REQ_SYNC_NEXT, null),
            "the first key syncs");
    }

    (:test)
    function testNewKeyDuringWorkoutDoesNotSync(logger as Test.Logger) as Boolean {
        var store = RefreshTests.cachedStore();
        var controller = QueueTests.fake(store);
        controller.hasKey();
        var id = (controller.routineDays()[0] as Dictionary)["id"] as String;
        controller.prepareWorkoutStart(id, 1790752141);
        controller.reserveWorkoutStart();
        controller.commitWorkoutStart(1790752141);
        store.writeKeyProperty(OTHER);
        controller.settingsChanged();
        QueueTests.drive(controller);
        var idle = QueueTests.idle(controller);
        var label = controller.keyLabel();
        controller.finish("aborted", 1790752150);
        RecordingOffTests.finalizeAll(controller);
        return WorkoutTests.check(logger, idle && Model.sameString(label, LiftosaurLogic.maskKey(OTHER)),
            "only the cached key is refreshed");
    }
}
