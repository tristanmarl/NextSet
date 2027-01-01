import Toybox.Application;
import Toybox.Lang;

// The phone settings (resources/settings) and the only place that touches Application.Properties.
// A missing, wrongly typed or out-of-range value reads as the default. Values are cached until
// reload() or a write. Never log or draw the key or the webhook address.
module Prefs {
    const KEY = "liftosaurKey";
    const REST = "defaultRestSec";
    const STEP_KG = "stepKg";
    const STEP_LB = "stepLb";
    const VIBRATION = "vibration";
    const WEBHOOK = "webhookUrl";
    const SAVE_ACTIVITY = "saveGarminActivity";
    const LIVE_SYNC = "liveSync";

    // Tests only: replaces the property store, so they never touch the simulator's real values.
    var override as Dictionary? = null;
    var _cache as Dictionary = {};

    function useTestStore(values as Dictionary) as Void {
        override = values;
        reload();
    }

    function reload() as Void {
        _cache = {};
    }

    // null: missing or unreadable.
    function value(id as String) as Object? {
        if (_cache.hasKey(id)) {
            return _cache[id];
        }
        var result = null;
        try {
            result = override != null ? (override as Dictionary)[id] :
                Application.Properties.getValue(id);
        } catch (error) {
            return null;
        }
        _cache[id] = result;
        return result;
    }

    // The cache entry is dropped, not replaced: the next read shows what the store really holds.
    function setValue(id as String, next as String or Number or Boolean) as Boolean {
        _cache.remove(id);
        try {
            if (override != null) {
                (override as Dictionary)[id] = next;
            } else {
                Application.Properties.setValue(id, next);
            }
            return true;
        } catch (error) {
            // Not stored: the caller gets false.
        }
        return false;
    }

    // The key as stored ("" = none entered); null when it cannot be read.
    function apiKey() as String? {
        var result = value(KEY);
        return result instanceof String ? result as String : null;
    }

    function setApiKey(text as String) as Boolean {
        return setValue(KEY, text);
    }

    function defaultRestSec() as Number {
        var result = value(REST);
        return result instanceof Number && result >= 0 && result <= Model.MAX_REST_SEC ?
            result as Number : 90;
    }

    function setDefaultRestSec(seconds as Number) as Boolean {
        return setValue(REST, seconds);
    }

    function vibration() as Boolean {
        var result = value(VIBRATION);
        return result instanceof Boolean ? result as Boolean : true;
    }

    function setVibration(enabled as Boolean) as Boolean {
        return setValue(VIBRATION, enabled);
    }

    function saveGarminActivity() as Boolean {
        var result = value(SAVE_ACTIVITY);
        return result instanceof Boolean ? result as Boolean : true;
    }

    // "Live workout": 0 off, 1 send sets, 2 send and receive.
    function liveSync() as Number {
        var result = value(LIVE_SYNC);
        return result instanceof Number && (result == 1 || result == 2) ? result as Number : 0;
    }

    function step(id as String, allowed as Array<Number>, fallback as Number) as Number {
        var result = value(id);
        return result instanceof Number && allowed.indexOf(result as Number) >= 0 ?
            result as Number : fallback;
    }

    // Weight steps in hundredths of the unit; the values of the settings lists.
    function stepKg100() as Number {
        return step(STEP_KG, [50, 100, 125, 200, 250, 500], Model.defaultIncrement100("kg"));
    }

    function stepLb100() as Number {
        return step(STEP_LB, [100, 250, 500, 1000], Model.defaultIncrement100("lb"));
    }

    // Trimmed; "" when none is set. WebhookLogic.validUrl says whether it may be called.
    function webhookUrl() as String {
        var result = value(WEBHOOK);
        return result instanceof String ? LiftosaurLogic.trim(result as String) : "";
    }
}
