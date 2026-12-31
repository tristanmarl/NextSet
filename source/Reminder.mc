import Toybox.Activity;
import Toybox.Application;
import Toybox.Background;
import Toybox.Lang;
import Toybox.System;
import Toybox.Time;

// Reminder for an upload that still waits when the app closes. Uploading in the background is not
// possible (the start reply is larger than a background process), so a temporal event waits for a
// connected phone and then asks once to open the app, whose launch sends the queue.
// Nothing here may affect the app, and nothing is logged.
(:background)
module Reminder {
    // Unix seconds after which the reminder is dropped.
    const KEY = "remind.until";
    // A little more than the 5 minutes Connect IQ asks for between temporal events.
    const FIRST_SEC = 305;
    const INTERVAL_SEC = 900;
    const WINDOW_SEC = 43200;
    const MESSAGE = "Workout not uploaded. Open NextSet?";

    const STOP = 0;
    const LATER = 1;
    const ASK = 2;

    // `until` is the stored value as read: anything but a Number inside the window ends it.
    function decide(until as Object?, now as Number, phoneConnected as Boolean,
                    doNotDisturb as Boolean, activityRunning as Boolean) as Number {
        if (!(until instanceof Number) || (until as Number) <= now ||
            (until as Number) - now > WINDOW_SEC) {
            return STOP;
        }
        return phoneConnected && !doNotDisturb && !activityRunning ? ASK : LATER;
    }

    // When the app closes with an upload waiting.
    function schedule(now as Number) as Void {
        try {
            Application.Storage.setValue(KEY, now + WINDOW_SEC);
            Background.registerForTemporalEvent(new Time.Moment(now + FIRST_SEC));
        } catch (error) {
            // No reminder: the upload waits for the next launch.
        }
    }

    // At launch.
    function cancel() as Void {
        try {
            Background.deleteTemporalEvent();
        } catch (error) {
            // Nothing to cancel, or it fires once and finds no upload window.
        }
        try {
            if (Application.Storage.getValue(KEY) != null) {
                Application.Storage.deleteValue(KEY);
            }
        } catch (error) {
            // A leftover key is replaced by the next schedule().
        }
    }

    // The temporal event, in the background process. It reads storage and writes none.
    function onEvent(now as Number) as Void {
        var until = Application.Storage.getValue(KEY);
        var settings = System.getDeviceSettings();
        var quiet = settings has :doNotDisturb && settings.doNotDisturb == true;
        var action = decide(until as Object?, now, settings.phoneConnected == true, quiet,
            activityRunning());
        if (action == LATER) {
            Background.registerForTemporalEvent(new Time.Moment(now + INTERVAL_SEC));
        } else if (action == ASK && Background has :requestApplicationWake) {
            Background.requestApplicationWake(MESSAGE);
        }
    }

    // A recording of any app, running or paused: no dialog over it. False when it cannot be told.
    function activityRunning() as Boolean {
        try {
            if (Toybox has :Activity && Activity has :getActivityInfo) {
                var info = Activity.getActivityInfo();
                if (info != null && info has :timerState && info.timerState != null) {
                    return info.timerState != 0; // Activity.TIMER_STATE_OFF
                }
            }
        } catch (error) {
            // Cannot be told: false, as above.
        }
        return false;
    }
}

(:background)
class ReminderService extends System.ServiceDelegate {
    public function initialize() {
        ServiceDelegate.initialize();
    }

    public function onTemporalEvent() as Void {
        try {
            Reminder.onEvent(Time.now().value());
        } catch (error) {
            // No dialog this time; exit() below must always run.
        }
        Background.exit(null);
    }
}
