import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Math;
import Toybox.WatchUi;

class SummaryView extends WatchUi.View {
    private var _outcome as String;

    public function initialize(outcome as String) {
        _outcome = outcome;
        View.initialize();
    }

    public function onUpdate(dc as Dc) as Void {
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_BLACK);
        dc.clear();
        var session = getApp().controller().session();
        if (session == null) {
            return;
        }
        // Title, sets, the workout time big, heart rate, and one status row: a check per part
        // when all is well, words only for a problem.
        var current = session as Dictionary;
        var totals = SessionLogic.totals(current);
        var h = dc.getHeight();
        var complete = Model.sameString(_outcome, "completed");
        UiFormat.drawTitle(dc, complete ? "Saved" : "Cancelled", h * 25 / 100);
        dc.setColor(Graphics.COLOR_LT_GRAY, Graphics.COLOR_BLACK);
        dc.drawText(dc.getWidth() / 2, h * 39 / 100, Graphics.FONT_SMALL,
            totals["done"].toString() + "/" + totals["planned"].toString() + " sets",
            Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        if (current["elapsedSec"] instanceof Number) {
            UiFormat.drawBig(dc, [[UiFormat.clockText(current["elapsedSec"] as Number), "num"]],
                h * 55 / 100, -1, Graphics.COLOR_WHITE);
        }
        var hr = getApp().hrStats(current["id"]);
        var caption = UiFormat.captionFont();
        if (hr != null) {
            var text = (hr as Array)[0].toString() + " avg · " + (hr as Array)[1].toString() + " max";
            var s = Icons.unit(dc);
            var width = dc.getTextWidthInPixels(text, caption);
            Icons.heart(dc, (dc.getWidth() - width) / 2 - s * 3, h * 70 / 100, s);
            dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_BLACK);
            dc.drawText(dc.getWidth() / 2, h * 70 / 100, caption, text,
                Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        }
        var unresolved = hasUnresolvedActivity();
        var sync = !unresolved && getApp().controller().syncActionable();
        drawStatus(dc, current, h * (sync ? 78 : 81) / 100, caption, sync);
        if (sync) {
            // The one place where words for an action earn their place.
            // Transparent: the box must not clip a two-line problem above.
            dc.setColor(Graphics.COLOR_GREEN, Graphics.COLOR_TRANSPARENT);
            var y = h * 89 / 100;
            var label = "START: Sync to Liftosaur";
            // The long text only where the round screen is wide enough at this height.
            var dy = y - h / 2;
            var half = Math.sqrt((h * h / 4 - dy * dy).toFloat()).toNumber();
            if (getApp().controller().summarySameDay() != null) {
                label = "START: Choose";
            } else if (dc.getTextWidthInPixels(label, caption) + 8 > half * 2) {
                label = "START: Sync";
            }
            dc.drawText(dc.getWidth() / 2, y, caption, label,
                Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
            dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_BLACK);
        }
        // START exits, syncs to Liftosaur, or opens the retry choice for an unresolved Garmin
        // activity (that choice comes first).
        Icons.startMarker(dc, (unresolved || sync) ? "play" : "check");
    }

    // "✓ Garmin  ✓ Liftosaur" when both are fine; otherwise the first problem in words (red).
    private function drawStatus(dc as Dc, session as Dictionary, y as Number,
                                font as Graphics.FontType, sync as Boolean) as Void {
        var fit = session["fitState"];
        var garminOk = Model.sameString(fit, "saved") || Model.sameString(fit, "segment_saved");
        // "off": no Garmin activity was wanted; only the Liftosaur part is shown.
        var recorded = !Model.sameString(fit, "off");
        var unknown = session["fitUnknownSegments"];
        var problem = null;
        if (recorded && !garminOk) {
            problem = activityLabel(fit);
        } else if (unknown instanceof Number && unknown > 0) {
            problem = "One Garmin part unknown";
        }
        var upload = getApp().controller().uploadSummary();
        var uploadIcon = upload == null ? null : (upload as Dictionary)["icon"] as String;
        if (problem == null && uploadIcon != null && Model.sameString(uploadIcon, "cross")) {
            // Hold UP does nothing on this screen, so its "MENU …" hint is left out.
            problem = LiftosaurLogic.withoutMenuHint((upload as Dictionary)["text"] as String);
        }
        if (problem != null) {
            drawProblem(dc, problem as String, y, font, sync);
            dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_BLACK);
            return;
        }
        var s = Icons.unit(dc);
        var left = recorded ? "Garmin" : null;
        var right = upload == null ? null : "Liftosaur";
        var gap = s * 4;
        var leftWidth = left == null ? 0 : s * 3 + dc.getTextWidthInPixels(left as String, font);
        var rightWidth = right == null ? 0 : s * 3 + dc.getTextWidthInPixels(right as String, font);
        var both = left != null && right != null;
        var x = (dc.getWidth() - leftWidth - rightWidth - (both ? gap : 0)) / 2;
        if (left != null) {
            Icons.check(dc, x + s, y, s, Graphics.COLOR_GREEN);
            dc.setColor(Graphics.COLOR_LT_GRAY, Graphics.COLOR_BLACK);
            dc.drawText(x + s * 3, y, font, left as String,
                Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
        }
        if (right != null) {
            x += leftWidth + (both ? gap : 0);
            drawUploadIcon(dc, uploadIcon as String, x + s, y);
            dc.setColor(Graphics.COLOR_LT_GRAY, Graphics.COLOR_BLACK);
            dc.drawText(x + s * 3, y, font, right as String,
                Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
        }
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_BLACK);
    }

    // One line at y, or two when wider than the round screen there. Between the heart rate and
    // the sync words the two lines are centred in the gap and set closer.
    private function drawProblem(dc as Dc, text as String, y as Number, font as Graphics.FontType,
                                 sync as Boolean) as Void {
        dc.setColor(Graphics.COLOR_RED, Graphics.COLOR_TRANSPARENT);
        var rowHeight = dc.getFontHeight(font);
        var step = rowHeight;
        var lines = [text] as Array;
        if (dc.getTextWidthInPixels(text, font) > chordWidth(dc, y, rowHeight)) {
            if (sync) {
                step = Graphics.getFontAscent(font);
                y = (dc.getHeight() * 70 / 100 + dc.getHeight() * 89 / 100 - step) / 2;
            }
            lines = TextWrap.notice(text, new DcMeasure(dc, font), chordWidth(dc, y, rowHeight),
                chordWidth(dc, y + step, rowHeight));
        }
        for (var i = 0; i < lines.size(); i++) {
            dc.drawText(dc.getWidth() / 2, y + i * step, font, lines[i] as String,
                Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
        }
    }

    // Width for a text line centred at y on the round screen, as on Home.
    private function chordWidth(dc as Dc, y as Number, rowHeight as Number) as Number {
        var radius = (dc.getWidth() < dc.getHeight() ? dc.getWidth() : dc.getHeight()) / 2;
        var dy = (y - dc.getHeight() / 2).abs() + rowHeight / 4;
        var rest = radius * radius - dy * dy;
        return rest <= 0 ? 0 : 2 * Math.sqrt(rest).toNumber() - 8;
    }

    // Liftosaur upload state: check (uploaded), arrow (uploading), clock (waiting).
    private function drawUploadIcon(dc as Dc, icon as String, x as Number, y as Number) as Void {
        var s = Icons.unit(dc);
        if (Model.sameString(icon, "check")) {
            Icons.check(dc, x, y, s, Graphics.COLOR_GREEN);
        } else if (Model.sameString(icon, "arrow")) {
            Icons.arrow(dc, x, y, s, true, Graphics.COLOR_WHITE);
        } else {
            Icons.clock(dc, x, y, s, Graphics.COLOR_WHITE);
        }
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_BLACK);
    }

    private function activityLabel(fitState as Object?) as String {
        if (Model.sameString(fitState, "saved") || Model.sameString(fitState, "segment_saved")) {
            return "Garmin activity saved";
        }
        if (Model.sameString(fitState, "failed")) {
            return "Garmin activity failed";
        }
        if (Model.sameString(fitState, "unknown")) {
            return "Garmin activity unknown";
        }
        return "Garmin activity not saved";
    }

    private function hasUnresolvedActivity() as Boolean {
        var session = getApp().controller().session();
        return session != null && (Model.sameString((session as Dictionary)["fitState"], "failed") ||
            Model.sameString((session as Dictionary)["fitState"], "unknown"));
    }
}

class SummaryDelegate extends KeyDelegate {
    public function initialize() {
        KeyDelegate.initialize();
    }

    private function unresolvedActivity() as Boolean {
        var session = getApp().controller().session();
        return session != null && (Model.sameString((session as Dictionary)["fitState"], "failed") ||
            Model.sameString((session as Dictionary)["fitState"], "unknown"));
    }

    // Order: an unresolved Garmin activity first (its choice offers the Liftosaur sync too), then
    // "Sync to Liftosaur" while the upload is not done, else exit. Nothing while it is uploading.
    public function onStartKey() as Boolean {
        var controller = getApp().controller();
        if (unresolvedActivity()) {
            Navigator.activityResultActions();
        } else if (controller.syncActionable()) {
            var sameDay = controller.summarySameDay();
            if (sameDay != null) {
                Navigator.askSameDay(sameDay, false);
            } else {
                controller.retryUploads();
                WatchUi.requestUpdate();
            }
        } else if (!controller.uploading()) {
            Navigator.exitApp();
        }
        return true;
    }

    // BACK leaves (or opens the Garmin retry choice); it never starts a sync.
    public function onBackKey() as Boolean {
        if (unresolvedActivity()) {
            Navigator.activityResultActions();
        } else {
            Navigator.exitApp();
        }
        return true;
    }
}
