import Toybox.Activity;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.Math;
import Toybox.Time;

module UiFormat {
    var _captionFont as Graphics.FontType? = null;

    function captionFont() as Graphics.FontType {
        if (_captionFont == null) {
            // Many MIP watches (e.g. fr255s) have no vector fonts: calling it there is a Symbol Not Found crash.
            if (Graphics has :getVectorFont) {
                _captionFont = Graphics.getVectorFont({:font => Graphics.FONT_XTINY, :scale => 0.75});
            }
            if (_captionFont == null) {
                _captionFont = Graphics.FONT_XTINY;
            }
        }
        return _captionFont as Graphics.FontType;
    }

    // Big centred value such as "55 kg × 9": parts are [text, kind] with kind "num" (big number
    // font), "unit" (small text with leading space), "sep" (small text with spaces) or "plain"
    // (small text without extra space). `focus` is the index of the part drawn yellow and
    // underlined (-1 for none). Numbers shrink until the row fits; parts share a baseline.
    // Returns [left, right, top, bottom] of the drawn row (for tap targets).
    function drawBig(dc as Dc, parts as Array, cy as Number, focus as Number,
                     color as Number) as Array<Number> {
        return drawBigFrom(dc, parts, cy, focus, color, 0);
    }

    // Same, starting at a smaller number font (first = 1 skips NUMBER_MEDIUM) for two big rows.
    function drawBigFrom(dc as Dc, parts as Array, cy as Number, focus as Number,
                         color as Number, first as Number) as Array<Number> {
        var fonts = [Graphics.FONT_NUMBER_MEDIUM, Graphics.FONT_NUMBER_MILD, Graphics.FONT_LARGE,
            Graphics.FONT_MEDIUM];
        var maxWidth = dc.getWidth() * 72 / 100;
        var big = fonts[first] as Graphics.FontType;
        var small = Graphics.FONT_SMALL;
        var total = 0;
        for (var f = first; f < fonts.size(); f++) {
            big = fonts[f] as Graphics.FontType;
            small = f < 2 ? Graphics.FONT_SMALL : Graphics.FONT_XTINY;
            total = bigWidth(dc, parts, big, small);
            if (total <= maxWidth) {
                break;
            }
        }
        var baseline = cy + ascent(dc, big) / 2;
        var x = (dc.getWidth() - total) / 2;
        var left = x;
        for (var i = 0; i < parts.size(); i++) {
            var part = parts[i] as Array;
            var isNumber = Model.sameString(part[1], "num");
            var font = isNumber ? big : small;
            var text = Model.sameString(part[1], "sep") ? " " + part[0] + " " :
                (Model.sameString(part[1], "unit") ? " " + part[0] : part[0] as String);
            var width = dc.getTextWidthInPixels(text, font);
            dc.setColor(i == focus ? Graphics.COLOR_YELLOW : (isNumber ? color : Graphics.COLOR_LT_GRAY),
                Graphics.COLOR_BLACK);
            dc.drawText(x, baseline - ascent(dc, font), font, text, Graphics.TEXT_JUSTIFY_LEFT);
            if (i == focus) {
                dc.setPenWidth(3);
                dc.drawLine(x, baseline + 4, x + width, baseline + 4);
                dc.setPenWidth(1);
            }
            x += width;
        }
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_BLACK);
        return [left, x, baseline - ascent(dc, big), baseline + 6];
    }

    function bigWidth(dc as Dc, parts as Array, big as Graphics.FontType,
                      small as Graphics.FontType) as Number {
        var total = 0;
        for (var i = 0; i < parts.size(); i++) {
            var part = parts[i] as Array;
            var kind = part[1];
            var text = Model.sameString(kind, "sep") ? " " + part[0] + " " :
                (Model.sameString(kind, "unit") ? " " + part[0] : part[0] as String);
            total += dc.getTextWidthInPixels(text, Model.sameString(kind, "num") ? big : small);
        }
        return total;
    }

    // Height of the glyphs above the baseline (font ascent where the API has it).
    function ascent(dc as Dc, font as Graphics.FontType) as Number {
        if (Graphics has :getFontAscent) {
            return Graphics.getFontAscent(font);
        }
        return dc.getFontHeight(font) * 3 / 4;
    }

    // Exercise name: one line in the medium font, else the small font in at most two lines
    // (never smaller). Centred on cy; two lines sit a quarter line higher so they stay clear of
    // the row below.
    function drawTitle(dc as Dc, name as String, cy as Number) as Void {
        var font = Graphics.FONT_MEDIUM;
        var lines = [name];
        if (dc.getTextWidthInPixels(name, font) > dc.getWidth() * 66 / 100) {
            font = Graphics.FONT_SMALL;
            lines = wrapTitle(dc, name, font, dc.getWidth() * 66 / 100);
        }
        var height = dc.getFontHeight(font);
        var y = cy - lines.size() * height / 2 - (lines.size() > 1 ? height / 4 : 0);
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_BLACK);
        for (var i = 0; i < lines.size(); i++) {
            dc.drawText(dc.getWidth() / 2, y, font, lines[i] as String, Graphics.TEXT_JUSTIFY_CENTER);
            y += height;
        }
    }

    // A short note in the bottom row, instead of the heart rate.
    function drawNote(dc as Dc, cy as Number, text as String) as Void {
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_BLACK);
        dc.drawText(dc.getWidth() / 2, cy, captionFont(), text,
            Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }

    // Heart and the live heart rate (from the running activity), or the given error in red.
    function drawHrRow(dc as Dc, cy as Number, error as String?) as Void {
        var font = Graphics.FONT_SMALL;
        if (error != null) {
            dc.setColor(Graphics.COLOR_RED, Graphics.COLOR_BLACK);
            dc.drawText(dc.getWidth() / 2, cy, captionFont(), error as String,
                Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
            dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_BLACK);
            return;
        }
        var hr = heartRate();
        var text = hr > 0 ? hr.toString() : "--";
        var s = Icons.unit(dc);
        var width = dc.getTextWidthInPixels(text, font);
        var iconWidth = s * 4;
        var x = (dc.getWidth() - width - iconWidth - s) / 2;
        Icons.heart(dc, x + iconWidth / 2, cy, s);
        dc.setColor(hr > 0 ? Graphics.COLOR_WHITE : Graphics.COLOR_DK_GRAY, Graphics.COLOR_BLACK);
        dc.drawText(x + iconWidth + s, cy, font, text, Graphics.TEXT_JUSTIFY_LEFT | Graphics.TEXT_JUSTIFY_VCENTER);
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_BLACK);
    }

    // Demo build only (screenshots; the simulator has no heart rate): a fixed value when above 0.
    var demoHeartRate as Number = 0;

    // Current heart rate in bpm from the recording activity, 0 when there is none.
    function heartRate() as Number {
        if (demoHeartRate > 0) {
            return demoHeartRate;
        }
        var info = Activity.getActivityInfo();
        var hr = info == null ? null : info.currentHeartRate;
        return hr instanceof Number && hr >= 30 && hr <= 250 ? hr as Number : 0;
    }

    // "kg" or "lb": the unit Liftosaur sent for this exercise.
    function unit(exercise as Dictionary) as String {
        return Model.sameString(exercise["loadUnit"], "lb") ? "lb" : "kg";
    }

    // Big-value parts for the draft of a set (see drawBig). Timed sets: running and paused show
    // the held seconds against the target.
    function valueParts(exercise as Dictionary, slot as Number, timedNow as Number?,
                        targetSec as Number) as Array {
        var draft = (Model.slotAt(exercise, slot) as Dictionary)["draft"] as Dictionary;
        var type = exercise["loadType"];
        if (Model.sameString(type, "timed")) {
            if (timedNow != null) {
                return [[timedNow.toString(), "num"], ["/ " + targetSec.toString() + " s", "unit"]];
            }
            if (draft["measuredSec"] instanceof Number && draft["measuredSec"] > 0) {
                return [[draft["measuredSec"].toString(), "num"], ["/ " + targetSec.toString() + " s", "unit"]];
            }
            return [[draft["durationSec"].toString(), "num"], ["s", "unit"]];
        }
        var reps = repsText(exercise, slot);
        var repsPart = [reps, Model.sameString(reps, NO_LOAD) ? "plain" : "num"];
        if (Model.sameString(type, "bodyweight")) {
            return [["BW", "unit"], ["×", "sep"], repsPart];
        }
        // The number fonts hold digits and few signs, so the dash uses the small font.
        var load = draftLoad(exercise, draft["load100"] as Number);
        return [[load, Model.sameString(load, NO_LOAD) ? "unit" : "num"],
            [unit(exercise) + (Model.sameString(type, "assistance") ? " assist" : ""), "unit"], ["×", "sep"], repsPart];
    }

    // Return the bottom of the font box so the next row cannot erase this one.
    function drawLine(dc as Dc, value as String, y as Number,
                      font as Graphics.FontType) as Number {
        dc.drawText(dc.getWidth() / 2, y, font, safeText(dc, value, y, font),
            Graphics.TEXT_JUSTIFY_CENTER);
        return y + dc.getFontHeight(font);
    }

    function safeText(dc as Dc, value as String, y as Number,
                      font as Graphics.FontType) as String {
        var width = dc.getWidth();
        var height = dc.getHeight();
        var radius = (width < height ? width : height) / 2 - 12;
        var topOffset = (y - height / 2).abs();
        var bottomOffset = (y + dc.getFontHeight(font) - height / 2).abs();
        var offset = topOffset > bottomOffset ? topOffset : bottomOffset;
        var remaining = radius * radius - offset * offset;
        if (remaining <= 0) {
            return "";
        }
        return fitText(dc, value, font, 2 * Math.sqrt(remaining) - 16);
    }

    function fitText(dc as Dc, value as String, font as Graphics.FontType,
                     maxWidth as Numeric) as String {
        if (maxWidth < dc.getTextWidthInPixels("...", font)) {
            return "";
        }
        var text = value;
        while (text.length() > 3 && dc.getTextWidthInPixels(text, font) > maxWidth) {
            text = text.substring(0, text.length() - 4) + "...";
        }
        return text;
    }

    function wrapTitle(dc as Dc, value as String, font as Graphics.FontType,
                       maxWidth as Numeric) as Array {
        if (dc.getTextWidthInPixels(value, font) <= maxWidth) {
            return [value];
        }
        var splitAt = -1;
        var bestDifference = 999999;
        for (var i = 1; i < value.length() - 1; i++) {
            if (!Model.sameString(value.substring(i, i + 1), " ")) {
                continue;
            }
            var first = value.substring(0, i);
            var second = value.substring(i + 1, value.length());
            var firstWidth = dc.getTextWidthInPixels(first, font);
            var secondWidth = dc.getTextWidthInPixels(second, font);
            if (firstWidth <= maxWidth && secondWidth <= maxWidth) {
                var difference = (firstWidth - secondWidth).abs();
                if (difference < bestDifference) {
                    splitAt = i;
                    bestDifference = difference;
                }
            }
        }
        if (splitAt < 0) {
            return [fitText(dc, value, font, maxWidth)];
        }
        return [value.substring(0, splitAt), value.substring(splitAt + 1, value.length())];
    }

    // Greedy word wrap into as many lines as needed (a word wider than maxWidth is cut by
    // characters). Used by the Feedback screen; titles keep using wrapTitle.
    function wrapLines(dc as Dc, value as String, font as Graphics.FontType,
                       maxWidth as Numeric) as Array {
        return TextWrap.breakLines(value, new DcMeasure(dc, font), maxWidth);
    }

    function load100(value as Number) as String {
        var whole = value / 100;
        var fraction = value % 100;
        if (fraction == 0) {
            return whole.toString();
        }
        if (fraction % 10 == 0) {
            return whole.toString() + "." + (fraction / 10).toString();
        }
        return whole.toString() + "." + (fraction < 10 ? "0" : "") + fraction.toString();
    }

    function exercise(session as Dictionary, entryId as String) as Dictionary? {
        var index = SessionLogic.exerciseIndex(session, entryId);
        return index < 0 ? null : (session["exercises"] as Array)[index] as Dictionary;
    }

    // "1 set", "12 sets".
    function plural(count as Number, noun as String) as String {
        return count.toString() + " " + noun + (count == 1 ? "" : "s");
    }

    // Numbers on the finish review screen: workout time so far, sets done and exercises with at
    // least one set done.
    function reviewStats(session as Dictionary, now as Number) as Dictionary {
        var exercises = session["exercises"] as Array;
        var worked = 0;
        for (var i = 0; i < exercises.size(); i++) {
            if (SessionLogic.completedCount(exercises[i] as Dictionary) > 0) {
                worked++;
            }
        }
        return {
            "elapsedSec" => WorkoutClock.elapsed(session, now),
            "sets" => SessionLogic.totals(session)["done"],
            "exercises" => worked
        };
    }

    // "m:ss" (minutes capped at 99).
    function clockText(seconds as Number) as String {
        var total = seconds < 0 ? 0 : (seconds > 5999 ? 5999 : seconds);
        return (total / 60).toString() + ":" + (total % 60 < 10 ? "0" : "") + (total % 60).toString();
    }

    // Confirmation after logging: "Set 2 · 65 kg × 8", "Warmup 1 · …".
    function confirmText(exercise as Dictionary, slot as Number) as String? {
        var found = Model.slotAt(exercise, slot);
        var done = found == null ? null : (found as Dictionary)["completed"];
        if (!(done instanceof Dictionary)) {
            return null;
        }
        var label = slot >= Model.WARMUP_BASE ? "Warmup " + (slot - Model.WARMUP_BASE + 1).toString() :
            "Set " + (slot + 1).toString();
        var type = exercise["loadType"];
        var value = Model.sameString(type, "timed") ? done["durationSec"].toString() + " s" :
            (Model.sameString(type, "bodyweight") ? "BW × " + done["reps"].toString() :
                load100(done["load100"] as Number) + " " + unit(exercise) + " × " + done["reps"].toString());
        return label + " · " + value;
    }

    const NO_LOAD = "–";

    // A draft's load; a dash while the weight was never entered (askLoad, see SessionLogic).
    function draftLoad(exercise as Dictionary, value as Number) as String {
        return exercise["askLoad"] == true && value == 0 ? NO_LOAD : load100(value);
    }

    function draftLine(exercise as Dictionary, slotIndex as Number) as String {
        var draft = (Model.slotAt(exercise, slotIndex) as Dictionary)["draft"] as Dictionary;
        var type = exercise["loadType"];
        if (Model.sameString(type, "weight")) {
            return draftLoad(exercise, draft["load100"] as Number) + " " + unit(exercise) + " × " + repsText(exercise, slotIndex);
        }
        if (Model.sameString(type, "assistance")) {
            return draftLoad(exercise, draft["load100"] as Number) + " " + unit(exercise) + " assist × " + repsText(exercise, slotIndex);
        }
        if (Model.sameString(type, "bodyweight")) {
            return "Bodyweight × " + repsText(exercise, slotIndex);
        }
        return draft["durationSec"].toString() + " sec";
    }

    // Reps of a set's draft, "–" while reps were never entered (askReps), "3+" for AMRAP.
    function repsText(exercise as Dictionary, slotIndex as Number) as String {
        var slot = Model.slotAt(exercise, slotIndex) as Dictionary;
        var draft = slot["draft"] as Dictionary;
        if ((slotIndex < Model.WARMUP_BASE && exercise["askReps"] == true &&
                slot["completed"] == null) || !(draft["reps"] instanceof Number)) {
            return NO_LOAD;
        }
        return draft["reps"].toString() + (slot["amrap"] == true ? "+" : "");
    }

    // Position of selectedId in exercises; when it is gone, the exercise that took its place
    // (fallback clamped to the list).
    function selectedIndex(exercises as Array, selectedId as String?,
                           fallback as Number) as Number {
        if (exercises.size() == 0) {
            return 0;
        }
        if (selectedId != null) {
            for (var i = 0; i < exercises.size(); i++) {
                if (Model.sameString((exercises[i] as Dictionary)["entryId"], selectedId)) {
                    return i;
                }
            }
        }
        if (fallback < 0) {
            return 0;
        }
        return fallback >= exercises.size() ? exercises.size() - 1 : fallback;
    }

    // "3" for working set 3, "W2" for the second warmup.
    function slotLabel(slot as Number) as String {
        return slot >= Model.WARMUP_BASE ? "W" + (slot - Model.WARMUP_BASE + 1).toString() :
            (slot + 1).toString();
    }
}
