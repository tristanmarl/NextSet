import Toybox.Application;
import Toybox.Lang;
import Toybox.Time;
import Toybox.Timer;
import Toybox.WatchUi;

// Screenshot build (monkey.demo.jungle, separate app id): fills the simulator with a made-up
// program, starts a workout with two logged sets and shows the main screens in turn, 3 s each,
// so they can be captured without button input. Never shipped.
(:background)
class DemoApp extends NextSetApp {
    // One timer for both jobs: the app itself uses up to three, and a fourth ends it.
    private var _demoTimer as Timer.Timer? = null;
    private var _added as Number = 0;
    private var _screen as Number = 0;

    public function initialize() {
        NextSetApp.initialize();
    }

    // Chest Press: three warmups and seven working sets, all dots; one set per tick (watchdog).
    public function addDemoSet() as Void {
        controller().addSet(demoEntry("Chest Press"));
        _added++;
        if (_added >= 4) {
            (_demoTimer as Timer.Timer).stop();
            (_demoTimer as Timer.Timer).start(method(:nextScreen), 3000, true);
        }
    }

    // The data is seeded before the controller is made.
    public function launch() as Void {
        Application.Storage.clearValues();
        seed();
        UiFormat.demoHeartRate = 128;
        var controller = controller();
        var now = Time.now().value();
        var routineId = controller.routineIds()[0] as String;
        if (controller.prepareWorkoutStart(routineId, now) && controller.reserveWorkoutStart() &&
            controller.commitWorkoutStart(now)) {
            var row = demoEntry("Seated Row");
            controller.completeDraft(row, Model.WARMUP_BASE, now);
            controller.completeDraft(row, 0, now);
            controller.completeDraft(row, 1, now);
        }
        NextSetApp.launch();
        _demoTimer = new Timer.Timer();
        (_demoTimer as Timer.Timer).start(method(:addDemoSet), 700, true);
    }

    public function getInitialView() as [WatchUi.Views] or [WatchUi.Views, WatchUi.InputDelegates] {
        launch();
        return [new ExerciseView(demoEntry("Seated Row")), new WatchUi.BehaviorDelegate()];
    }

    public function nextScreen() as Void {
        _screen = (_screen + 1) % 11;
        var view = null;
        var row = demoEntry("Seated Row");
        var press = demoEntry("Chest Press");
        var timed = demoEntry("Leg Press");
        if (_screen == 0) {
            view = new ExerciseView(row);
        } else if (_screen == 1) {
            // Plain set screen (first warmup up next, seven sets); the rest is skipped for the next ones.
            var resting = controller().session() as Dictionary;
            resting["rest"] = null;
            view = new ExerciseView(press);
        } else if (_screen == 2) {
            // Timed set: hold UP changes the time (clock icon).
            view = new ExerciseView(timed);
        } else if (_screen == 3) {
            view = new FinishChoiceView();
        } else if (_screen == 4) {
            var choice = new FinishChoiceView();
            choice.selected = FinishLogic.DISCARD;
            view = choice;
        } else if (_screen == 5) {
            view = new ConfirmView("Discard workout?", "Keep", "Discard");
        } else if (_screen == 6) {
            view = new OverviewView();
        } else if (_screen == 7) {
            // Saved, Garmin fine, the Liftosaur upload still pending (queued, never sent here).
            var session = controller().session() as Dictionary;
            session["fitState"] = "saved";
            controller().saveKey("lftsk_demo_not_a_real_key_000000");
            new Store().saveUploadQueue([session["id"]]);
            view = new SummaryView("completed");
        } else if (_screen == 8) {
            // "Change weight": the one-field editor, directly in EDIT.
            var exercise = UiFormat.exercise(controller().session() as Dictionary, press) as Dictionary;
            view = new SetEditView(press, SessionLogic.activeSlot(exercise), false, true);
        } else if (_screen == 9) {
            // "Edit last set": the two-level editor.
            var exercise = UiFormat.exercise(controller().session() as Dictionary, row) as Dictionary;
            view = new SetEditView(row, SessionLogic.lastLoggedSlot(exercise), true, false);
        } else {
            view = new HomeView();
        }
        WatchUi.switchToView(view, new WatchUi.BehaviorDelegate(), WatchUi.SLIDE_IMMEDIATE);
    }

    private function demoEntry(name as String) as String {
        var session = controller().session() as Dictionary;
        var exercises = session["exercises"] as Array;
        for (var i = 0; i < exercises.size(); i++) {
            if (Model.sameString((exercises[i] as Dictionary)["name"], name)) {
                return (exercises[i] as Dictionary)["entryId"] as String;
            }
        }
        return (exercises[0] as Dictionary)["entryId"] as String;
    }

    // Routines and config stored the way a routine sync leaves them.
    private function seed() as Void {
        var store = new Store();
        var dayA = Catalog.parseRoutine(WatchUi.loadResource(Rez.JsonData.DemoDayA), 1, 1) as Dictionary;
        var dayB = Catalog.parseRoutine(WatchUi.loadResource(Rez.JsonData.DemoDayB), 1, 2) as Dictionary;
        store.commitPair("routine." + (dayA["id"] as String), dayA);
        store.commitPair("routine." + (dayB["id"] as String), dayB);
        store.commitPair("config", {
            "schemaVersion" => 4,
            "nextSessionSeq" => 18,
            "settings" => {"defaultRestSec" => 90, "vibrationEnabled" => true},
            "incrementOverrides" => {},
            "routineIds" => [dayA["id"], dayB["id"]],
            "routineSyncSeq" => 1,
            "programId" => "demoprog",
            "programName" => "Full Body AB",
            "nextRoutineId" => dayA["id"]
        });
    }
}
