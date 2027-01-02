import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Time;
import Toybox.WatchUi;

class OverviewView extends WatchUi.View {
    private var _selectedIndex as Number = 0;
    private var _selectedId as String? = null;
    private var _seenNextSetSequence as Number = 0;
    private var _message as String? = null;

    public function initialize() {
        View.initialize();
        var session = getApp().controller().session();
        if (session != null) {
            var current = session as Dictionary;
            if (current["nextSetSequence"] instanceof Number) {
                _seenNextSetSequence = current["nextSetSequence"] as Number;
            }
            var exercises = (session as Dictionary)["exercises"] as Array;
            for (var i = 0; i < exercises.size(); i++) {
                if (SessionLogic.nextSlot(exercises[i] as Dictionary) >= 0) {
                    _selectedIndex = i;
                    break;
                }
            }
            if (exercises.size() > 0) {
                _selectedId = (exercises[_selectedIndex] as Dictionary)["entryId"] as String;
            }
        }
    }

    // Keeps selection on the same entryId across reorders/adds, or on its replacement if gone.
    public function syncSelection(session as Dictionary) as Void {
        var exercises = session["exercises"] as Array;
        _selectedIndex = UiFormat.selectedIndex(exercises, _selectedId, _selectedIndex);
        _selectedId = exercises.size() > 0 ?
            (exercises[_selectedIndex] as Dictionary)["entryId"] as String : null;
    }

    public function onShow() as Void {
        getApp().overviewShown = true;
        var controller = getApp().controller();
        var session = controller.session();
        if (session != null) {
            syncSelection(session as Dictionary);
        }
        if (controller.isWorkoutRunning()) {
            controller.liftosaurSync().live().lookSoon();
        }
    }

    public function onHide() as Void {
        getApp().overviewShown = false;
    }

    public function onUpdate(dc as Dc) as Void {
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_BLACK);
        dc.clear();
        var session = getApp().controller().session();
        if (session == null) {
            dc.drawText(dc.getWidth() / 2, dc.getHeight() / 2, Graphics.FONT_SMALL,
                "No active workout", Graphics.TEXT_JUSTIFY_CENTER);
            return;
        }
        var current = session as Dictionary;
        var exercises = current["exercises"] as Array;
        if (exercises.size() == 0) {
            return;
        }
        syncSelection(current);
        if (current["nextSetSequence"] instanceof Number &&
            current["nextSetSequence"] != _seenNextSetSequence) {
            _seenNextSetSequence = current["nextSetSequence"] as Number;
            if (SessionLogic.nextSlot(exercises[_selectedIndex] as Dictionary) < 0) {
                for (var offset = 1; offset <= exercises.size(); offset++) {
                    var candidateIndex = (_selectedIndex + offset) % exercises.size();
                    if (SessionLogic.nextSlot(exercises[candidateIndex] as Dictionary) >= 0) {
                        _selectedIndex = candidateIndex;
                        _selectedId = (exercises[_selectedIndex] as Dictionary)["entryId"] as String;
                        break;
                    }
                }
            }
        }
        var focused = exercises[_selectedIndex] as Dictionary;
        var focusTitle = focused["name"] as String;
        var groupLabel = SessionLogic.supersetLabel(current, _selectedIndex);
        if (groupLabel != null) {
            focusTitle = (groupLabel as String) + " " + focusTitle;
        }
        // Same rows as the set screen: name (25 %), the shared dots row (39 %, this exercise's
        // warmups and sets, the next open slot is the current one), "Exercise n/N" (small gray),
        // the next set in a small line below it, heart rate (79 %).
        var h = dc.getHeight();
        UiFormat.drawTitle(dc, focusTitle, h * 25 / 100);
        var nextSlot = SessionLogic.activeSlot(focused);
        Icons.setProgress(dc, h * 39 / 100, SessionLogic.warmupCount(focused), SessionLogic.completedWarmups(focused),
            focused["plannedSetCount"] as Number, SessionLogic.completedCount(focused), nextSlot);
        dc.setColor(Graphics.COLOR_LT_GRAY, Graphics.COLOR_BLACK);
        dc.drawText(dc.getWidth() / 2, h * 51 / 100, Graphics.FONT_XTINY,
            "Exercise " + (_selectedIndex + 1).toString() + "/" + exercises.size().toString(),
            Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        if (nextSlot >= 0) {
            dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_BLACK);
            dc.drawText(dc.getWidth() / 2, h * 64 / 100, Graphics.FONT_SMALL,
                (nextSlot >= Model.WARMUP_BASE ? "Warmup " : "") + UiFormat.draftLine(focused, nextSlot),
                Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        }
        var note = _message == null ? getApp().phoneText(focused["entryId"] as String) : null;
        if (note == null) {
            UiFormat.drawHrRow(dc, h * 79 / 100, _message);
        } else {
            UiFormat.drawNote(dc, h * 79 / 100, note as String);
        }
        Icons.startMarker(dc, "play");
        Icons.backMarker(dc);
        Icons.browseMarkers(dc);
        Icons.addMarker(dc);
    }

    // Hold UP: one more working set for the selected exercise, a short buzz as feedback. A
    // refusal (set limit) or failed save shows a short error in the bottom row.
    public function addSet() as Void {
        var controller = getApp().controller();
        var session = controller.session();
        if (session == null) {
            return;
        }
        syncSelection(session as Dictionary);
        var exercises = (session as Dictionary)["exercises"] as Array;
        if (_selectedIndex >= exercises.size()) {
            return;
        }
        var entryId = (exercises[_selectedIndex] as Dictionary)["entryId"] as String;
        if (!SessionLogic.canAddSet(session as Dictionary, entryId)) {
            _message = "Max sets reached";
        } else if (controller.addSet(entryId)) {
            _message = null;
            getApp().buzz(false);
        } else {
            _message = "Could not add set";
        }
        WatchUi.requestUpdate();
    }

    public function moveSelection(direction as Number) as Void {
        var session = getApp().controller().session();
        if (session == null) {
            return;
        }
        var exercises = (session as Dictionary)["exercises"] as Array;
        var count = exercises.size();
        if (count == 0) {
            return;
        }
        syncSelection(session as Dictionary);
        _selectedIndex = (_selectedIndex + direction + count) % count;
        _selectedId = (exercises[_selectedIndex] as Dictionary)["entryId"] as String;
        _message = null;
        WatchUi.requestUpdate();
    }

    public function openSelection() as Void {
        var session = getApp().controller().session();
        if (session == null) {
            return;
        }
        syncSelection(session as Dictionary);
        var exercises = (session as Dictionary)["exercises"] as Array;
        if (_selectedIndex < exercises.size()) {
            Navigator.exercise((exercises[_selectedIndex] as Dictionary)["entryId"] as String);
        }
    }
}

class OverviewDelegate extends KeyDelegate {
    private var _view as OverviewView;

    public function initialize(view as OverviewView) {
        _view = view;
        KeyDelegate.initialize();
    }

    public function onUpKey() as Boolean {
        if (!Navigator.staleWorkoutView()) {
            _view.moveSelection(-1);
        }
        return true;
    }

    public function onDownKey() as Boolean {
        if (!Navigator.staleWorkoutView()) {
            _view.moveSelection(1);
        }
        return true;
    }

    public function onStartKey() as Boolean {
        if (!Navigator.staleWorkoutView()) {
            _view.openSelection();
        }
        return true;
    }

    public function onMenuKey() as Boolean {
        if (!Navigator.staleWorkoutView()) {
            _view.addSet();
        }
        return true;
    }

    public function onBackKey() as Boolean {
        if (!Navigator.staleWorkoutView()) {
            Navigator.review();
        }
        return true;
    }
}
