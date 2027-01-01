import Toybox.Graphics;
import Toybox.Lang;
import Toybox.System;
import Toybox.Time;
import Toybox.WatchUi;

// Key-only finish flow: FinishChoiceView (Resume / Save / Discard) -> Discard opens the
// Keep/Discard ConfirmView. The same ConfirmView (with a ConfirmAction) guards the other
// destructive choices. No Menu2: menus accept taps.

// START presses this soon after a screen opened are ignored (the set-logging press that opened
// the end-of-workout prompt must not also confirm it).
module FinishGuard {
    const OPEN_GUARD_MS = 800;

    function tooSoon(openedAt as Number, now as Number) as Boolean {
        return now >= openedAt && now - openedAt < OPEN_GUARD_MS;
    }
}

// The end of the BACK chain, like a native Garmin activity: Resume (selected first), Save,
// Discard. UP/DOWN move, START confirms, BACK resumes. A small caption shows the workout time
// and sets so far.
class FinishChoiceView extends WatchUi.View {
    public var selected as Number = FinishLogic.RESUME;
    // Why the screen opened by itself, instead of the time and sets.
    private var _caption as String? = null;

    public function initialize() {
        View.initialize();
    }

    public function phoneEnded(deleted as Boolean) as Void {
        selected = deleted ? FinishLogic.DISCARD : FinishLogic.SAVE;
        _caption = deleted ? "Discarded on phone" : "Finished on phone";
    }

    public function onUpdate(dc as Dc) as Void {
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_BLACK);
        dc.clear();
        var session = getApp().controller().session();
        if (session == null) {
            UiFormat.drawLine(dc, "No active workout", dc.getHeight() / 2 - 10, Graphics.FONT_SMALL);
            return;
        }
        var stats = UiFormat.reviewStats(session as Dictionary, Time.now().value());
        var h = dc.getHeight();
        UiFormat.drawTitle(dc, "Workout", h * 20 / 100);
        var sets = stats["sets"] as Number;
        dc.setColor(_caption == null ? Graphics.COLOR_LT_GRAY : Graphics.COLOR_WHITE,
            Graphics.COLOR_BLACK);
        dc.drawText(dc.getWidth() / 2, h * 33 / 100, UiFormat.captionFont(), _caption != null ?
            _caption as String :
            UiFormat.clockText(stats["elapsedSec"] as Number) + " · " + UiFormat.plural(sets, "set"),
            Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        var font = Graphics.FONT_MEDIUM;
        for (var i = 0; i < FinishLogic.CHOICE_COUNT; i++) {
            var active = i == selected;
            var label = FinishLogic.label(i);
            var y = h * (50 + 15 * i) / 100;
            dc.setColor(active ? Graphics.COLOR_YELLOW : Graphics.COLOR_LT_GRAY, Graphics.COLOR_BLACK);
            dc.drawText(dc.getWidth() / 2, y, font, label,
                Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
            if (active) {
                var width = dc.getTextWidthInPixels(label, font);
                dc.setPenWidth(3);
                dc.drawLine((dc.getWidth() - width) / 2, y + dc.getFontHeight(font) / 2,
                    (dc.getWidth() + width) / 2, y + dc.getFontHeight(font) / 2);
                dc.setPenWidth(1);
            }
        }
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_BLACK);
        Icons.startMarker(dc, "check");
        Icons.backMarker(dc);
        Icons.browseMarkers(dc);
    }
}

class FinishChoiceDelegate extends KeyDelegate {
    private var _view as FinishChoiceView;
    private var _openedAt as Number;

    public function initialize(view as FinishChoiceView) {
        KeyDelegate.initialize();
        _view = view;
        _openedAt = System.getTimer();
    }

    public function onUpKey() as Boolean {
        return moveSelection(-1);
    }

    public function onDownKey() as Boolean {
        return moveSelection(1);
    }

    private function moveSelection(delta as Number) as Boolean {
        if (!Navigator.staleWorkoutView()) {
            _view.selected = FinishLogic.move(_view.selected, delta);
            WatchUi.requestUpdate();
        }
        return true;
    }

    public function onStartKey() as Boolean {
        if (Navigator.staleWorkoutView() || FinishGuard.tooSoon(_openedAt, System.getTimer())) {
            return true;
        }
        var session = getApp().controller().session();
        var done = session == null ? 0 : SessionLogic.totals(session as Dictionary)["done"] as Number;
        var action = FinishLogic.actionFor(_view.selected, done);
        if (Model.sameString(action, FinishLogic.ACT_SAVE)) {
            getApp().requestWorkoutFinish("completed");
        } else if (Model.sameString(action, FinishLogic.ACT_NEED_SET)) {
            Navigator.feedback(Err.message(Err.LOG_A_SET_BEFORE_SAVING) as String);
        } else if (Model.sameString(action, FinishLogic.ACT_CONFIRM_DISCARD)) {
            Navigator.confirmDiscard();
        } else {
            WatchUi.popView(WatchUi.SLIDE_DOWN);
        }
        return true;
    }

    // BACK resumes the workout.
    public function onBackKey() as Boolean {
        if (!Navigator.staleWorkoutView()) {
            WatchUi.popView(WatchUi.SLIDE_DOWN);
        }
        return true;
    }
}

// What a ConfirmView does when its second choice is confirmed. The action pops or replaces the
// confirmation itself (some also close the menu below it).
class ConfirmAction {
    public function initialize() {
    }

    // True for actions on the running workout: a stale view is redirected to Home instead.
    public function isWorkout() as Boolean {
        return false;
    }

    // Views to pop when the first (safe) choice is confirmed.
    public function keepPops() as Number {
        return 1;
    }

    // START on the first choice.
    public function keep() as Void {
        for (var i = 0; i < keepPops(); i++) {
            WatchUi.popView(WatchUi.SLIDE_DOWN);
        }
    }

    public function run() as Void {
    }
}

class DiscardWorkoutAction extends ConfirmAction {
    public function initialize() {
        ConfirmAction.initialize();
    }

    public function isWorkout() as Boolean {
        return true;
    }

    // Keep: back to the workout (the confirmation and the choice screen close).
    public function keepPops() as Number {
        return 2;
    }

    // Replaces the confirmation with the "Finishing" screen like a normal finish.
    public function run() as Void {
        getApp().requestWorkoutFinish("aborted");
    }
}

// Delete set N? from the editor of a logged set. Done: confirmation and editor close and the
// set screen below shows the set as the next one to log. Failed: the editor stays with an error.
class DeleteSetAction extends ConfirmAction {
    private var _entryId as String;
    private var _slot as Number;
    private var _editor as SetEditView;

    public function initialize(entryId as String, slot as Number, editor as SetEditView) {
        ConfirmAction.initialize();
        _entryId = entryId;
        _slot = slot;
        _editor = editor;
    }

    public function isWorkout() as Boolean {
        return true;
    }

    public function run() as Void {
        var deleted = getApp().controller().undoSet(_entryId, _slot);
        WatchUi.popView(WatchUi.SLIDE_DOWN);
        if (!deleted) {
            _editor.showError("Not deleted");
            return;
        }
        WatchUi.popView(WatchUi.SLIDE_DOWN);
        WatchUi.requestUpdate();
    }
}

// Destructive upload-queue / key actions; local workout history is never touched.
class QueueAction extends ConfirmAction {
    private var _action as String;

    public function initialize(action as String) {
        ConfirmAction.initialize();
        _action = action;
    }

    public function run() as Void {
        WatchUi.popView(WatchUi.SLIDE_DOWN);
        var controller = getApp().controller();
        if (Model.sameString(_action, "clear_key")) {
            // Back to a refreshed Settings (the key label and key items change).
            controller.clearKey();
            Navigator.settings();
            return;
        }
        var done = Model.sameString(_action, "clear_queue") ? controller.clearUploadQueue() :
            controller.skipUpload();
        // Also leave the parent menu so Home shows the result.
        WatchUi.popView(WatchUi.SLIDE_DOWN);
        if (!done) {
            Navigator.feedback("Could not change the upload queue");
        }
    }
}

// "Already in Liftosaur": both choices answer; BACK leaves the upload waiting.
class SameDayAction extends ConfirmAction {
    private var _id as String;
    private var _fromMenu as Boolean;

    public function initialize(id as String, fromMenu as Boolean) {
        ConfirmAction.initialize();
        _id = id;
        _fromMenu = fromMenu;
    }

    public function keep() as Void {
        answer(false);
    }

    public function run() as Void {
        answer(true);
    }

    private function answer(add as Boolean) as Void {
        WatchUi.popView(WatchUi.SLIDE_DOWN);
        var done = getApp().controller().answerSameDay(_id, add);
        if (_fromMenu) {
            WatchUi.popView(WatchUi.SLIDE_DOWN);
        }
        if (!done) {
            Navigator.feedback("Could not change the upload queue");
        }
    }
}

// Two choices, the safe one first and selected: UP/DOWN move, START confirms, BACK goes back.
class ConfirmView extends WatchUi.View {
    public var selected as Number = 0;
    private var _title as String;
    private var _keepLabel as String;
    private var _actionLabel as String;

    public function initialize(title as String, keepLabel as String, actionLabel as String) {
        View.initialize();
        _title = title;
        _keepLabel = keepLabel;
        _actionLabel = actionLabel;
    }

    public function onUpdate(dc as Dc) as Void {
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_BLACK);
        dc.clear();
        var h = dc.getHeight();
        UiFormat.drawTitle(dc, _title, h * 25 / 100);
        // The selected choice is yellow and underlined (what START will do); the other is gray.
        var items = [_keepLabel, _actionLabel];
        var font = Graphics.FONT_MEDIUM;
        for (var i = 0; i < 2; i++) {
            var active = i == selected;
            var y = h * (50 + 17 * i) / 100;
            dc.setColor(active ? Graphics.COLOR_YELLOW : Graphics.COLOR_LT_GRAY, Graphics.COLOR_BLACK);
            dc.drawText(dc.getWidth() / 2, y, font, items[i] as String,
                Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
            if (active) {
                var width = dc.getTextWidthInPixels(items[i] as String, font);
                dc.setPenWidth(3);
                dc.drawLine((dc.getWidth() - width) / 2, y + dc.getFontHeight(font) / 2,
                    (dc.getWidth() + width) / 2, y + dc.getFontHeight(font) / 2);
                dc.setPenWidth(1);
            }
        }
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_BLACK);
        Icons.startMarker(dc, "check");
        Icons.backMarker(dc);
        Icons.browseMarkers(dc);
    }
}

class ConfirmDelegate extends KeyDelegate {
    private var _view as ConfirmView;
    private var _action as ConfirmAction;
    private var _openedAt as Number;

    public function initialize(view as ConfirmView, action as ConfirmAction) {
        KeyDelegate.initialize();
        _view = view;
        _action = action;
        _openedAt = System.getTimer();
    }

    public function onUpKey() as Boolean {
        return toggle();
    }

    public function onDownKey() as Boolean {
        return toggle();
    }

    private function toggle() as Boolean {
        if (_action.isWorkout() && Navigator.staleWorkoutView()) {
            return true;
        }
        _view.selected = (_view.selected + 1) % 2;
        WatchUi.requestUpdate();
        return true;
    }

    public function onStartKey() as Boolean {
        if (_action.isWorkout() && Navigator.staleWorkoutView()) {
            return true;
        }
        if (FinishGuard.tooSoon(_openedAt, System.getTimer())) {
            return true;
        }
        if (_view.selected == 0) {
            _action.keep();
            return true;
        }
        _action.run();
        return true;
    }

    public function onBackKey() as Boolean {
        if (_action.isWorkout() && Navigator.staleWorkoutView()) {
            return true;
        }
        WatchUi.popView(WatchUi.SLIDE_DOWN);
        return true;
    }
}

class ActivityResultDelegate extends WatchUi.Menu2InputDelegate {
    public function initialize() {
        Menu2InputDelegate.initialize();
    }

    public function onSelect(item as MenuItem) as Void {
        if (Model.sameString(item.getId(), "retry")) {
            if (getApp().controller().retryActivitySave()) {
                WatchUi.popView(WatchUi.SLIDE_DOWN);
                WatchUi.requestUpdate();
            } else {
                Navigator.feedback("Garmin save failed; local log is safe");
            }
        } else if (Model.sameString(item.getId(), "sync")) {
            WatchUi.popView(WatchUi.SLIDE_DOWN);
            getApp().controller().retryUploads();
            WatchUi.requestUpdate();
        } else if (Model.sameString(item.getId(), "exit")) {
            if (getApp().controller().keepLocalLogAndCloseActivity()) {
                Navigator.exitApp();
            } else {
                Navigator.feedback("Local log remains safe; activity could not be closed");
            }
        }
    }

    public function onBack() as Void {
        WatchUi.popView(WatchUi.SLIDE_DOWN);
    }
}
