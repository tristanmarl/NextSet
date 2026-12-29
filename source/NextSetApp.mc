import Toybox.Application;
import Toybox.Attention;
import Toybox.Graphics;
import Toybox.Lang;
import Toybox.System;
import Toybox.Time;
import Toybox.Timer;
import Toybox.WatchUi;

class NextSetApp extends Application.AppBase {
    private var _controller as SessionController;
    private var _timer as Timer.Timer;
    private var _startTimer as Timer.Timer;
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
        _controller = new SessionController(new Store());
        _timer = new Timer.Timer();
        _startTimer = new Timer.Timer();
        try {
            focusHintSeen = Application.Storage.getValue("hint.load") == true;
        } catch (error) {
        }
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
        }
    }

    public function onStart(state as Dictionary?) as Void {
        AppBase.onStart(state);
        var version = Breadcrumb.versionCode(WatchUi.loadResource($.Rez.Strings.AppVersion) as String);
        Breadcrumb.onLaunch(version);
        // Work that stopped the app does not start by itself again.
        _controller.holdAfterCrash(Breadcrumb.hold(Breadcrumb.last(), version));
        _controller.migratePrefs();
        _controller.restoreWebhookNotice();
        _controller.resumeUploads();
        _controller.launchRefresh(Time.now().value());
        if (_controller.hasPendingFinalization()) {
            retryPendingFinalization();
        } else if (_controller.isWorkoutRunning()) {
            _controller.ensureRecordingSegment();
            startTimer(true);
        }
    }

    public function onStop(state as Dictionary?) as Void {
        _controller.flushDraft();
        Breadcrumb.leave();
        if (_startPending) {
            _startTimer.stop();
            _controller.cancelWorkoutStart();
            _startPending = false;
            _startRoutineId = null;
        }
        _startTimer.stop();
        _finishPending = false;
        stopTimer();
        _controller.saveRecordingSegment();
        AppBase.onStop(state);
    }

    // Settings from the phone. Light: no request and no heavy storage work here.
    public function onSettingsChanged() as Void {
        Prefs.reload();
        _controller.settingsChanged();
        WatchUi.requestUpdate();
    }

    public function getInitialView() as [Views] or [Views, InputDelegates] {
        if (_controller.hasPendingFinalization()) {
            var progress = new FinishingWorkoutView();
            return [progress, new FinishingWorkoutDelegate()];
        }
        var view = new HomeView();
        return [view, new HomeDelegate(view)];
    }

    public function controller() as SessionController {
        return _controller;
    }

    public function startTimer(suppressFirstAlert as Boolean) as Void {
        if (_timerStarted || !_controller.isWorkoutRunning()) {
            return;
        }
        _suppressFirstAlert = suppressFirstAlert;
        _timer.start(method(:onTick), 1000, true);
        _timerStarted = true;
    }

    public function stopTimer() as Void {
        if (_timerStarted) {
            _timer.stop();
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
        _startTimer.start(method(:prepareWorkoutStart), 150, false);
    }

    public function prepareWorkoutStart() as Void {
        if (!_startPending || _startRoutineId == null) {
            return;
        }
        if (!_controller.prepareWorkoutStart(_startRoutineId as String, Time.now().value())) {
            finishWorkoutStart(false);
            return;
        }
        _startTimer.start(method(:reserveWorkoutStart), 150, false);
    }

    public function reserveWorkoutStart() as Void {
        if (!_startPending) {
            return;
        }
        if (_controller.continueWorkoutStart()) {
            _startTimer.start(method(:reserveWorkoutStart), 150, false);
            return;
        }
        if (!_controller.reserveWorkoutStart()) {
            finishWorkoutStart(false);
            return;
        }
        _startTimer.start(method(:commitWorkoutStart), 150, false);
    }

    public function commitWorkoutStart() as Void {
        if (!_startPending) {
            return;
        }
        finishWorkoutStart(_controller.commitWorkoutStart(Time.now().value()));
    }

    // Same pattern for the Liftosaur key; the text is handed over once and not kept.
    public function afterKeyEntry(text as String, autoSync as Boolean) as Void {
        _pendingKeyText = text;
        _pendingKeySync = autoSync;
        _startTimer.start(method(:runAfterKeyEntry), 250, false);
    }

    public function runAfterKeyEntry() as Void {
        var text = _pendingKeyText;
        _pendingKeyText = null;
        var problem = _controller.saveKey(text);
        if (problem == null && _pendingKeySync) {
            // Onboarding from Home: the stack is just Home, so no Settings refresh.
            _controller.syncRoutines();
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
        if (_controller.hasPendingFinalization()) {
            retryPendingFinalization();
            return;
        }
        if (!_controller.finish(outcome, Time.now().value())) {
            var message = _controller.errorMessage();
            Navigator.feedback(message == null ? "Workout could not be finished" : message as String);
            return;
        }
        Navigator.finishingWorkout();
        retryPendingFinalization();
    }

    public function retryPendingFinalization() as Void {
        if (_finishPending || !_controller.retryFinalization()) {
            return;
        }
        _finishPending = true;
        // The workout is over (finish() stopped the draft timer with its commit): without the tick,
        // saving uses at most this timer and the sync timer.
        stopTimer();
        _startTimer.start(method(:advanceFinalization), 150, false);
    }

    public function advanceFinalization() as Void {
        _finishPending = false;
        if (!_controller.hasPendingFinalization()) {
            return;
        }
        if (_controller.advanceFinalization()) {
            var session = _controller.session() as Dictionary;
            Navigator.finalized(session["status"] as String);
            _controller.resumeUploads();
        } else if (_controller.errorMessage() == null) {
            retryPendingFinalization();
        } else {
            WatchUi.requestUpdate();
        }
    }

    private function finishWorkoutStart(succeeded as Boolean) as Void {
        var templateId = _startRoutineId;
        _startPending = false;
        _startRoutineId = null;
        if (succeeded) {
            startTimer(false);
            Navigator.overview();
            return;
        }
        _controller.cancelWorkoutStart();
        Navigator.home();
    }

    public function showConfirmation(text as String) as Void {
        confirmText = text;
        _confirmUntil = System.getTimer() + 2000;
    }

    public function clearConfirmation() as Void {
        confirmText = null;
    }

    private function sampleHr(hr as Number) as Void {
        var session = _controller.session();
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
        if (!_controller.vibrationEnabled() || !(Attention has :vibrate)) {
            return;
        }
        try {
            Attention.vibrate([new Attention.VibeProfile(double ? 80 : 50, double ? 200 : 120)]);
        } catch (error) {
        }
        if (double && _timerStarted) {
            _buzzRepeatAt = BuzzLogic.repeatAt(System.getTimer());
        }
    }

    public function onTick() as Void {
        if (!_controller.isWorkoutRunning()) {
            stopTimer();
            return;
        }
        _tickCount++;
        var confirming = confirmText != null;
        if (confirming && LiftosaurLogic.isDue(_confirmUntil, System.getTimer())) {
            confirmText = null;
        }
        var checkpointDue = _controller.checkpointDue(Time.now().value());
        var vibrate = _controller.onTick(Time.now().value(), !_suppressFirstAlert);
        var preAlert = _controller.takePreRestAlert(Time.now().value(), !_suppressFirstAlert);
        _suppressFirstAlert = false;
        if (preAlert && _controller.vibrationEnabled() && Attention has :vibrate) {
            try {
                Attention.vibrate([new Attention.VibeProfile(100, 400)]);
            } catch (error) {
            }
        }
        if (vibrate && _controller.vibrationEnabled() && Attention has :vibrate) {
            try {
                Attention.vibrate([new Attention.VibeProfile(100, 1000)]);
            } catch (error) {
            }
        }
        // Second buzz of the superset cue: never in a tick that vibrates or writes storage.
        var nowMs = System.getTimer();
        if (_buzzRepeatAt != null) {
            var blocked = vibrate || preAlert || checkpointDue;
            if (BuzzLogic.repeatDue(_buzzRepeatAt, nowMs, blocked)) {
                _buzzRepeatAt = null;
                if (_controller.vibrationEnabled() && Attention has :vibrate) {
                    try {
                        Attention.vibrate([new Attention.VibeProfile(80, 200)]);
                    } catch (error) {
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
        if (_controller.hasRestShown() || _controller.hasRunningTimed() || vibrate || confirming ||
            hrChanged) {
            WatchUi.requestUpdate();
        }
    }
}

function getApp() as NextSetApp {
    return Application.getApp() as NextSetApp;
}
