import Toybox.Application;
import Toybox.Attention;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.System;
import Toybox.Time;
import Toybox.Timer;
import Toybox.WatchUi;

// Annotated for the background process of the upload reminder (Reminder.mc). That process runs
// initialize, onStart and onStop too, where the controller, storage, resources and timers must not
// be touched: they are made in launch() or on first use, both foreground only.
(:background)
class NextSetApp extends Application.AppBase {
    private var _controller as SessionController? = null;
    private var _timer as Timer.Timer? = null;
    private var _startTimer as Timer.Timer? = null;
    private var _timerStarted as Boolean = false;
    private var _startPending as Boolean = false;
    private var _finishPending as Boolean = false;
    private var _startRoutineId as String? = null;
    private var _suppressFirstAlert as Boolean = false;
    private var _pendingKeyText as String? = null;
    private var _pendingKeySync as Boolean = false;
    // In-memory time of the last START-logged set; shared so the 800 ms guard survives view switches.
    public var lastSetSavedAt as Number? = null;
    // Set by OverviewView.onShow/onHide: the Overview's elapsed time needs a periodic redraw.
    public var overviewShown as Boolean = false;
    // The set screen shows "MENU: change load" until the lifter has switched once.
    // One-time "Hold UP: change load" hint; remembered in the small storage key "hint.load".
    public var focusHintSeen as Boolean = false;
    // Transient "Set 2 · 65 kg × 8" confirmation (in memory, ~2 s).
    public var confirmText as String? = null;
    // The last key (System.getTimer) and what the phone changed, for the workout screens.
    public var keyAt as Number? = null;
    private var _phoneText as String? = null;
    private var _phoneIds as Array? = null;
    private var _phoneUntil as Number = 0;
    private var _confirmUntil as Number? = null;
    private var _tickCount as Number = 0;
    // System.getTimer() time when the second buzz of the superset cue is due (null = none).
    private var _buzzRepeatAt as Number? = null;
    private var _lastHr as Number = 0;
    // Heart-rate samples of the running workout (memory only) for the summary's avg and max.
    private var _hrSession as String? = null;
    private var _hrSum as Number = 0;
    private var _hrCount as Number = 0;
    private var _hrMax as Number = 0;

    public function initialize() {
        AppBase.initialize();
    }

    // Called from a key press (never from a tick), so the one small write is safe here.
    public function markFocusHintSeen() as Void {
        if (focusHintSeen) {
            return;
        }
        focusHintSeen = true;
        try {
            Application.Storage.setValue("hint.load", true);
        } catch (error) {
            // Not stored: the hint shows once more after a restart.
        }
    }

    public function onStart(state as Dictionary?) as Void {
        AppBase.onStart(state);
    }

    // The foreground launch, once, from getInitialView.
    public function launch() as Void {
        Reminder.cancel();
        var controller = controller();
        try {
            focusHintSeen = Application.Storage.getValue("hint.load") == true;
        } catch (error) {
            // Unreadable: the hint shows again.
        }
        var version = Breadcrumb.versionCode(WatchUi.loadResource($.Rez.Strings.AppVersion) as String);
        var stopped = Breadcrumb.onLaunch(version);
        // Work that stopped the app does not start by itself again.
        var hold = Breadcrumb.hold(Breadcrumb.last(), version);
        // The link is held for the workout that was running then, not for later ones.
        controller.holdAfterCrash(hold == Breadcrumb.HOLD_LIVE && !stopped ? Breadcrumb.HOLD_NONE : hold);
        controller.migratePrefs();
        controller.restoreWebhookNotice();
        controller.resumeUploads();
        controller.launchRefresh(Time.now().value());
        if (controller.hasPendingFinalization()) {
            retryPendingFinalization();
        } else if (controller.isWorkoutRunning()) {
            controller.ensureRecordingSegment();
            startTimer(true);
        }
    }

    public function onStop(state as Dictionary?) as Void {
        // Background process, or closed before launch: there is nothing to put away.
        if (_controller == null) {
            AppBase.onStop(state);
            return;
        }
        var controller = controller();
        controller.flushDraft();
        controller.stopLive();
        Breadcrumb.leave();
        if (_startPending) {
            startTimerOnce().stop();
            controller.cancelWorkoutStart();
            _startPending = false;
            _startRoutineId = null;
        }
        startTimerOnce().stop();
        _finishPending = false;
        stopTimer();
        controller.saveRecordingSegment();
        // Last, after everything that has to be saved.
        try {
            if (controller.uploadWaiting()) {
                Reminder.schedule(Time.now().value());
            }
        } catch (error) {
            // No reminder: the upload waits for the next launch.
        }
        AppBase.onStop(state);
    }

    // Settings from the phone. Light: no request and no heavy storage work here.
    public function onSettingsChanged() as Void {
        if (_controller == null) {
            return;
        }
        Prefs.reload();
        controller().settingsChanged();
        WatchUi.requestUpdate();
    }

    public function getServiceDelegate() as [System.ServiceDelegate] {
        return [new ReminderService()];
    }

    public function getInitialView() as [Views] or [Views, InputDelegates] {
        launch();
        if (controller().hasPendingFinalization()) {
            var progress = new FinishingWorkoutView();
            return [progress, new FinishingWorkoutDelegate()];
        }
        var view = new HomeView();
        return [view, new HomeDelegate(view)];
    }

    // Foreground only: making it reads storage.
    public function controller() as SessionController {
        if (_controller == null) {
            _controller = new SessionController(new Store());
        }
        return _controller as SessionController;
    }

    // The workout tick.
    private function tickTimer() as Timer.Timer {
        if (_timer == null) {
            _timer = new Timer.Timer();
        }
        return _timer as Timer.Timer;
    }

    // The one-shot steps (START, saving, key entry).
    private function startTimerOnce() as Timer.Timer {
        if (_startTimer == null) {
            _startTimer = new Timer.Timer();
        }
        return _startTimer as Timer.Timer;
    }

    public function startTimer(suppressFirstAlert as Boolean) as Void {
        if (_timerStarted || !controller().isWorkoutRunning()) {
            return;
        }
        _suppressFirstAlert = suppressFirstAlert;
        tickTimer().start(method(:onTick), 1000, true);
        _timerStarted = true;
    }

    public function stopTimer() as Void {
        if (_timerStarted) {
            tickTimer().stop();
            _timerStarted = false;
        }
    }

    public function requestWorkoutStart(templateId as String) as Void {
        if (_startPending) {
            return;
        }
        _startPending = true;
        _startRoutineId = templateId;
        Navigator.startingWorkout();
        startTimerOnce().start(method(:prepareWorkoutStart), 150, false);
    }

    public function prepareWorkoutStart() as Void {
        if (!_startPending || _startRoutineId == null) {
            return;
        }
        if (!controller().prepareWorkoutStart(_startRoutineId as String, Time.now().value())) {
            finishWorkoutStart(false);
            return;
        }
        startTimerOnce().start(method(:reserveWorkoutStart), 150, false);
    }

    public function reserveWorkoutStart() as Void {
        if (!_startPending) {
            return;
        }
        if (controller().continueWorkoutStart()) {
            startTimerOnce().start(method(:reserveWorkoutStart), 150, false);
            return;
        }
        if (!controller().reserveWorkoutStart()) {
            finishWorkoutStart(false);
            return;
        }
        startTimerOnce().start(method(:commitWorkoutStart), 150, false);
    }

    public function commitWorkoutStart() as Void {
        if (!_startPending) {
            return;
        }
        finishWorkoutStart(controller().commitWorkoutStart(Time.now().value()));
    }

    // Same pattern for the Liftosaur key; the text is handed over once and not kept.
    public function afterKeyEntry(text as String, autoSync as Boolean) as Void {
        _pendingKeyText = text;
        _pendingKeySync = autoSync;
        startTimerOnce().start(method(:runAfterKeyEntry), 250, false);
    }

    public function runAfterKeyEntry() as Void {
        var text = _pendingKeyText;
        _pendingKeyText = null;
        var problem = controller().saveKey(text);
        if (problem == null && _pendingKeySync) {
            // Onboarding from Home: the stack is just Home, so no Settings refresh.
            controller().syncRoutines();
            Navigator.feedback("Key saved · syncing");
            return;
        }
        Navigator.settings();
        Navigator.feedback(problem == null ? "Key saved" : problem as String);
    }

    public function requestWorkoutFinish(outcome as String) as Void {
        if (_finishPending || _startPending) {
            return;
        }
        if (controller().hasPendingFinalization()) {
            retryPendingFinalization();
            return;
        }
        if (!controller().finish(outcome, Time.now().value())) {
            var message = controller().errorMessage();
            Navigator.feedback(message == null ? "Workout could not be finished" : message as String);
            return;
        }
        Navigator.finishingWorkout();
        retryPendingFinalization();
    }

    public function retryPendingFinalization() as Void {
        if (_finishPending || !controller().retryFinalization()) {
            return;
        }
        _finishPending = true;
        // The workout is over (finish() stopped the draft timer with its commit): without the tick,
        // saving uses at most this timer and the sync timer.
        stopTimer();
        startTimerOnce().start(method(:advanceFinalization), 150, false);
    }

    public function advanceFinalization() as Void {
        _finishPending = false;
        if (!controller().hasPendingFinalization()) {
            return;
        }
        if (controller().advanceFinalization()) {
            var session = controller().session() as Dictionary;
            Navigator.finalized(session["status"] as String);
            controller().resumeUploads();
        } else if (controller().errorMessage() == null) {
            retryPendingFinalization();
        } else {
            WatchUi.requestUpdate();
        }
    }

    private function finishWorkoutStart(succeeded as Boolean) as Void {
        _startPending = false;
        _startRoutineId = null;
        if (succeeded) {
            startTimer(false);
            Navigator.overview();
            return;
        }
        controller().cancelWorkoutStart();
        Navigator.home();
    }

    // "Changed on phone" and the like in the bottom row for 4 s; ids: only over these exercises.
    public function phoneNote(text as String, ids as Array?) as Void {
        _phoneText = text;
        _phoneIds = ids;
        _phoneUntil = System.getTimer() + 4000;
        WatchUi.requestUpdate();
    }

    // The note over the screen that shows this exercise, null for none. "" in _phoneIds marks a
    // list change (add, remove, reorder) that shows over the Overview whatever exercise is focused.
    public function phoneText(entryId as String) as String? {
        if (_phoneText == null || LiftosaurLogic.isDue(_phoneUntil, System.getTimer())) {
            return null;
        }
        if (_phoneIds != null) {
            var ids = _phoneIds as Array;
            if (ids.indexOf(entryId) < 0 && !(overviewShown && ids.indexOf("") >= 0)) {
                return null;
            }
        }
        return _phoneText;
    }

    // Since Connect IQ 4.2: the app is in front again.
    public function onActive(state as Dictionary?) as Void {
        if (_controller != null && controller().isWorkoutRunning()) {
            controller().liftosaurSync().live().lookSoon();
        }
    }

    public function showConfirmation(text as String) as Void {
        confirmText = text;
        _confirmUntil = System.getTimer() + 2000;
    }

    public function clearConfirmation() as Void {
        confirmText = null;
    }

    private function sampleHr(hr as Number) as Void {
        var session = controller().session();
        var id = session == null ? null : (session as Dictionary)["id"];
        if (!(id instanceof String)) {
            return;
        }
        if (!Model.sameString(id, _hrSession)) {
            _hrSession = id as String;
            _hrSum = 0;
            _hrCount = 0;
            _hrMax = 0;
        }
        if (hr > 0) {
            _hrSum += hr;
            _hrCount++;
            _hrMax = hr > _hrMax ? hr : _hrMax;
        }
    }

    // [avg, max] heart rate of the given workout, or null without samples (e.g. after a relaunch).
    public function hrStats(sessionId as Object?) as Array<Number>? {
        if (_hrCount == 0 || !Model.sameString(sessionId, _hrSession)) {
            return null;
        }
        return [(_hrSum + _hrCount / 2) / _hrCount, _hrMax];
    }

    // Short vibration (respects the vibration setting); double = distinct superset switch cue.
    // Single-profile only: the second buzz of a double cue is fired by a later onTick (see
    // BuzzLogic). Without a running tick timer the cue is a single buzz.
    public function buzz(double as Boolean) as Void {
        _buzzRepeatAt = null;
        if (!controller().vibrationEnabled() || !(Attention has :vibrate)) {
            return;
        }
        try {
            Attention.vibrate([new Attention.VibeProfile(double ? 80 : 50, double ? 200 : 120)]);
        } catch (error) {
            // The app works without this vibration.
        }
        if (double && _timerStarted) {
            _buzzRepeatAt = BuzzLogic.repeatAt(System.getTimer());
        }
    }

    // The phone ended the workout: the medium length, never from the tick.
    public function buzzPhoneEnded() as Void {
        if (!controller().vibrationEnabled() || !(Attention has :vibrate)) {
            return;
        }
        try {
            Attention.vibrate([new Attention.VibeProfile(100, 400)]);
        } catch (error) {
            // The screen opens without it.
        }
    }

    public function onTick() as Void {
        if (!controller().isWorkoutRunning()) {
            stopTimer();
            return;
        }
        _tickCount++;
        var confirming = confirmText != null;
        if (confirming && LiftosaurLogic.isDue(_confirmUntil, System.getTimer())) {
            confirmText = null;
        }
        if (_phoneText != null && LiftosaurLogic.isDue(_phoneUntil, System.getTimer())) {
            _phoneText = null;
            WatchUi.requestUpdate();
        }
        var checkpointDue = controller().checkpointDue(Time.now().value());
        var vibrate = controller().onTick(Time.now().value(), !_suppressFirstAlert);
        var preAlert = controller().takePreRestAlert(Time.now().value(), !_suppressFirstAlert);
        _suppressFirstAlert = false;
        if (preAlert && controller().vibrationEnabled() && Attention has :vibrate) {
            try {
                Attention.vibrate([new Attention.VibeProfile(100, 400)]);
            } catch (error) {
                // The app works without this vibration.
            }
        }
        if (vibrate && controller().vibrationEnabled() && Attention has :vibrate) {
            try {
                Attention.vibrate([new Attention.VibeProfile(100, 1000)]);
            } catch (error) {
                // The app works without this vibration.
            }
        }
        // Second buzz of the superset cue: never in a tick that vibrates or writes storage.
        var nowMs = System.getTimer();
        if (_buzzRepeatAt != null) {
            var blocked = vibrate || preAlert || checkpointDue;
            if (BuzzLogic.repeatDue(_buzzRepeatAt, nowMs, blocked)) {
                _buzzRepeatAt = null;
                if (controller().vibrationEnabled() && Attention has :vibrate) {
                    try {
                        Attention.vibrate([new Attention.VibeProfile(80, 200)]);
                    } catch (error) {
                        // The app works without this vibration.
                    }
                }
            } else if (BuzzLogic.repeatStale(_buzzRepeatAt, nowMs)) {
                _buzzRepeatAt = null;
            }
        }
        // The set screen and the Overview show the live heart rate: redraw when it changes.
        var hr = UiFormat.heartRate();
        sampleHr(hr);
        var top = WatchUi.getCurrentView()[0];
        var hrChanged = hr != _lastHr && (top instanceof ExerciseView || top instanceof OverviewView);
        _lastHr = hr;
        if (controller().hasRestShown() || controller().hasRunningTimed() || vibrate || confirming ||
            hrChanged) {
            WatchUi.requestUpdate();
        }
    }
}

function getApp() as NextSetApp {
    return Application.getApp() as NextSetApp;
}
