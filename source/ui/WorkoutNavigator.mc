import Toybox.Lang;
import Toybox.WatchUi;

// Workout menus and finish-flow entry points: the rest of the Navigator module (Monkey C merges
// declarations of a module across files). Split out of Navigator.mc.
module Navigator {
    // End of the BACK chain: Resume / Save / Discard (Resume selected). With no set logged Save
    // only says so; Discard still works.
    function review() as Void {
        if (getApp().controller().session() == null) {
            return;
        }
        var view = new FinishChoiceView();
        WatchUi.pushView(view, new FinishChoiceDelegate(view), WatchUi.SLIDE_UP);
    }

    // The phone finished or deleted the workout: one vibration and Resume / Save / Discard. Only
    // over a workout screen, so no editor, question, confirmation or menu is interrupted; false
    // then. An open finish choice is replaced: its new selection waits out the guard too.
    function phoneEnded(deleted as Boolean) as Boolean {
        var top = WatchUi.getCurrentView()[0];
        var open = top instanceof FinishChoiceView;
        if (!(open || top instanceof OverviewView || top instanceof ExerciseView)) {
            return false;
        }
        var view = new FinishChoiceView();
        view.phoneEnded(deleted);
        var delegate = new FinishChoiceDelegate(view);
        if (open) {
            WatchUi.switchToView(view, delegate, WatchUi.SLIDE_IMMEDIATE);
        } else {
            WatchUi.pushView(view, delegate, WatchUi.SLIDE_UP);
        }
        getApp().buzzPhoneEnded();
        return true;
    }

    // Key-only Keep/Discard question; Keep is selected first. Keep returns to the workout.
    function confirmDiscard() as Void {
        var view = new ConfirmView("Discard workout?", "Keep", "Discard");
        WatchUi.pushView(view, new ConfirmDelegate(view, new DiscardWorkoutAction()),
            WatchUi.SLIDE_UP);
    }

    function activityResultActions() as Void {
        var menu = new WatchUi.Menu2({:title=>"Workout saved"});
        if (getApp().controller().canRetryActivitySave()) {
            menu.addItem(new WatchUi.MenuItem("Retry Garmin save", null, "retry", null));
        }
        if (getApp().controller().syncActionable()) {
            menu.addItem(new WatchUi.MenuItem("Sync to Liftosaur", null, "sync", null));
        }
        menu.addItem(new WatchUi.MenuItem("Keep local log and exit", null, "exit", null));
        WatchUi.pushView(menu, new ActivityResultDelegate(), WatchUi.SLIDE_UP);
    }
}
