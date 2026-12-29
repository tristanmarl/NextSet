import Toybox.Graphics;
import Toybox.Lang;
import Toybox.WatchUi;

// The editor of one number of the settings (today: the default rest), opened from Settings.
class NumberEditView extends WatchUi.View {
    private var _kind as String;
    private var _parentId as String;
    private var _id as String;
    private var _field as String;
    private var _title as String;
    private var _value as Number = 0;
    private var _stepMode as Number = 0;
    private var _error as String? = null;

    public function initialize(kind as String, parentId as String, id as String,
                               field as String, title as String) {
        _kind = kind;
        _parentId = parentId;
        _id = id;
        _field = field;
        _title = title;
        View.initialize();
        var value = getApp().controller().numericConfigValue(_kind, _parentId, _id, _field);
        if (value == null) {
            _error = "Value unavailable";
        } else {
            _value = value as Number;
        }
    }

    public function onUpdate(dc as Dc) as Void {
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_BLACK);
        dc.clear();
        // One label, the big value in the set screen's place; the bottom row shows an error in
        // red, else the step (MENU cycles it) in gray.
        var h = dc.getHeight();
        UiFormat.drawTitle(dc, _title, h * 25 / 100);
        UiFormat.drawBig(dc, [[_value.toString(), "num"], ["s", "unit"]], h * 57 / 100, 0,
            Graphics.COLOR_WHITE);
        if (_error != null) {
            UiFormat.drawHrRow(dc, h * 79 / 100, _error);
        } else {
            dc.setColor(Graphics.COLOR_LT_GRAY, Graphics.COLOR_BLACK);
            dc.drawText(dc.getWidth() / 2, h * 79 / 100, UiFormat.captionFont(),
                "Step " + step().toString() + " s",
                Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
            dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_BLACK);
        }
        Icons.startMarker(dc, "check");
        Icons.backMarker(dc);
        Icons.focusMarkers(dc);
    }

    public function adjust(direction as Number) as Void {
        var candidate = _value + direction * step();
        _value = candidate < 0 ? 0 : (candidate > Model.MAX_REST_SEC ? Model.MAX_REST_SEC : candidate);
        _error = null;
        WatchUi.requestUpdate();
    }

    public function save() as Void {
        var controller = getApp().controller();
        if (controller.updateNumericConfig(_kind, _parentId, _id, _field, _value)) {
            WatchUi.popView(WatchUi.SLIDE_DOWN);
            Navigator.settings();
        } else {
            _error = controller.errorCode() == Err.SETTINGS_SAVE_FAILED ? "Save failed" :
                "Invalid value";
            WatchUi.requestUpdate();
        }
    }

    public function cancel() as Void {
        WatchUi.popView(WatchUi.SLIDE_DOWN);
    }

    public function cycleStep() as Void {
        _stepMode = (_stepMode + 1) % 3;
        WatchUi.requestUpdate();
    }

    private function step() as Number {
        return _stepMode == 1 ? 10 : (_stepMode == 2 ? 30 : 1);
    }
}

class NumberEditDelegate extends KeyDelegate {
    private var _view as NumberEditView;

    public function initialize(view as NumberEditView) {
        _view = view;
        KeyDelegate.initialize();
    }

    public function onUpKey() as Boolean {
        _view.adjust(1);
        return true;
    }

    public function onDownKey() as Boolean {
        _view.adjust(-1);
        return true;
    }

    public function onStartKey() as Boolean {
        _view.save();
        return true;
    }

    public function onMenuKey() as Boolean {
        _view.cycleStep();
        return true;
    }

    public function onBackKey() as Boolean {
        _view.cancel();
        return true;
    }
}
