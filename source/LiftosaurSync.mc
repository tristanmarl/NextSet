import Toybox.Communications;
import Toybox.Lang;
import Toybox.PersistedContent;
import Toybox.System;
import Toybox.Timer;
import Toybox.WatchUi;

// The callback of one request: it carries the request's number, so a late reply is told apart.
// A :context value cannot do that: Communications.cancelAllRequests() calls the pending callback
// with two arguments, and a three-argument callback then dies with "Not Enough Arguments Error".
class RequestTicket {
    private var _number as Number;
    private var _owner as WeakReference;

    public function initialize(number as Number, owner as LiftosaurSync) {
        _number = number;
        _owner = owner.weak();
    }

    public function onReply(responseCode as Number,
                            data as Dictionary or String or PersistedContent.Iterator or Null) as Void {
        var owner = _owner.get();
        if (owner != null) {
            (owner as LiftosaurSync).onApiReply(responseCode, data, _number);
        }
    }
}

// Liftosaur API plumbing: routine sync, upload queue, key storage and key test. Owned by
// SessionController, which supplies the narrow host surface below (error code, workout-state
// queries and the config pivot). One request is in flight at a time; web and timer callbacks are
// public.
class LiftosaurSync {
    private var _store as Store;
    private var _host as SessionController;
    private var _requestInFlight as Boolean = false;
    private var _routineSyncRunning as Boolean = false;
    private var _uploadRequested as Boolean = false;
    private var _refreshAfterUploads as Boolean = false;
    private var _responsePurpose as String? = null;
    private var _responseUploadId as String? = null;
    private var _notice as String? = null;
    private var _storedKey as String? = null;
    private var _clientHeader as String? = null;
    private var _storedKeyLoaded as Boolean = false;
    // At most three timers may run in an app; a fourth ends it ("Too Many Timers", uncatchable).
    // The app has the 1 s tick, the draft and the start / finish timer, never all three with this
    // one, so sync gets exactly ONE timer for its three uses: created on first use, armed for the
    // nearest due time (System.getTimer ms, null = not waiting).
    private var _timer as Timer.Timer? = null;
    private var _requestDue as Number? = null;
    private var _liveDue as Number? = null;
    // The live workout's link; it uses this object's request slot and timer.
    private var _live as LiveLink? = null;
    private var _asyncDue as Number? = null;
    private var _retryDue as Number? = null;
    private var _retryDropped as Boolean = false;
    private var _retryAttempt as Number = 0;
    // Garmin does not always call back: each request has a deadline and a number (RequestTicket).
    private var _requestSeq as Number = 0;
    // Uploads that got a final answer in this run: the queue goes on with the next one. Emptied by
    // every launch or user trigger, so each of those tries every job again.
    private var _failedUploads as Array = [] as Array;
    // One webhook call per run of the queue: set when sent, cleared by every new run.
    private var _hookTried as Boolean = false;
    // Label of a failure to show on Home ("HTTP 412"), while no Garmin activity is saved.
    private var _hookFailLabel as String? = null;
    // A new key arrived from the phone: sync from the timer, not from the settings callback.
    private var _syncRequested as Boolean = false;
    // "Uploaded · 1 exercise missing": kept apart from _notice, which the refresh sync replaces.
    private var _uploadNote as String? = null;
    // The refresh marked at launch, and whether the running sync is such an automatic one with
    // cached routines: its failures show nothing (except a rejected key) and are not retried.
    private var _launchRefresh as Boolean = false;
    private var _quiet as Boolean = false;
    private var _codeBeforeQuiet as Number = Err.NONE;
    // A workout was started after the sync began: the journal waits, and after the workout the
    // upload goes first (its refresh restarts the sync anyway).
    private var _pausedByWorkout as Boolean = false;
    // The last run stopped in a sync / upload step: that work only starts when the user asks.
    // _uploadCrashed stays through a manual retry until an upload is dealt with.
    private var _syncHeld as Boolean = false;
    private var _uploadHeld as Boolean = false;
    private var _uploadCrashed as Boolean = false;
    // Tests only: requests are opened but never sent and the timer is never started.
    private var _fake as Boolean = false;
    private var _fakeTicket as RequestTicket? = null;
    private var _fakeRequest as Dictionary? = null;
    // The journal while a sync runs (loaded once, then replaced by each committed step); only
    // trusted while _routineSyncRunning or a step is staged, else the store is read again.
    private var _journal as Dictionary? = null;
    // A day/program reply is handled in three steps so no callback holds the raw reply together
    // with storage work: the web callback validates and projects (STAGE_ROUTINE or STAGE_JOURNAL
    // follows), then the 150 ms timer commits the routine, then the journal and sends the next
    // request. A relaunch before the journal commit resumes at the same day (the routine is
    // rewritten under the same id).
    private var _stage as Number = 0;
    private var _pendingRoutine as Dictionary? = null;
    private var _pendingJournal as Dictionary? = null;
    private var _pendingReply as Object? = null;
    private var _pendingTag as String = "";
    // An upload reply that carries the whole day (preview, start) is checked in the web callback
    // and mapped from the timer. Apart from the sync stages above: uploads go on during a workout.
    private var _mapPurpose as String? = null;
    private var _mapUploadId as String? = null;
    private var _mapReply as Object? = null;
    // Program name of the last preview, for the history check that follows it.
    private var _previewProgram as Object? = null;
    // Preview matched the program day only (not the exercises, e.g. only phone-added exercises):
    // confirm our open workout still exists via /workout/current before /workout/start.
    private var _previewLiveOnly as Boolean = false;
    private var _deferPump as Boolean = false;
    const STAGE_NONE = 0;
    const STAGE_ROUTINE = 1;
    const STAGE_JOURNAL = 2;
    const STAGE_PROJECT = 3;
    const LIVE_SENT = 0;
    const LIVE_BUSY = 1;
    const LIVE_LATER = 2;
    const LIVE_NO_KEY = 3;
    const LIVE_TIMEOUT_MS = 30000;
    // A live workout's upload is mapped in steps: its record, the job, the mapping, the save.
    private var _mapLive as Dictionary? = null;
    private var _mapLiveRead as Boolean = false;
    private var _mapJob as Dictionary? = null;
    private var _mapResult as Dictionary? = null;
    // The workout of _missingNote, whose summary shows it.
    private var _missingId as String? = null;
    private var _missingNote as String? = null;
    // Tests only: what showPhoneEnded was asked to show, and whether another screen is open.
    private var _fakeEnded as Array = [] as Array;
    private var _fakeScreenTaken as Boolean = false;
    private var _fakeOverview as Boolean = false;
    private var _fakeNotes as Array = [] as Array;

    public function initialize(store as Store, host as SessionController) {
        _store = store;
        _host = host;
        _live = new LiveLink(self, store, host);
    }

    public function live() as LiveLink {
        return _live as LiveLink;
    }

    // ---- What the link borrows ----

    public function liveAt(due as Number) as Void {
        _liveDue = due;
        arm();
    }

    public function liveScheduled() as Boolean {
        return _liveDue != null;
    }

    // For tests: when the link runs next.
    public function liveDue() as Number? {
        return _liveDue;
    }

    public function liveRequestOpen() as Boolean {
        return _requestInFlight && isLiveRequest(_responsePurpose);
    }

    public function closeLive() as Void {
        if (liveRequestOpen()) {
            closeRequest();
        }
    }

    // Whether a live request may go now: nothing else is out or under way, and no older upload
    // still has work to do or may have its workout open in Liftosaur. sessionId: the running
    // workout's, null for a discard, which goes before the uploads.
    public function liveTurn(sessionId as String?) as Boolean {
        if (busy() || _stage != STAGE_NONE || _routineSyncRunning) {
            return false;
        }
        if (sessionId == null) {
            return true;
        }
        if (_uploadRequested) {
            return false;
        }
        var ids = _store.loadUploadQueue();
        for (var i = 0; ids != null && i < ids.size(); i++) {
            var job = _store.peekUpload(ids[i] as String);
            if (job == null || Model.sameString(ids[i], sessionId)) {
                continue;
            }
            var state = job["state"];
            if (Model.sameString(state, Liftosaur.STATE_SETS) || Model.sameString(state, Liftosaur.STATE_FINISH)) {
                return false;
            }
            var error = job["lastError"];
            if (Model.sameString(state, Liftosaur.STATE_START) && ((error == null && !_uploadHeld) ||
                    LiftosaurLogic.retryableError(error) || Model.sameString(error, Liftosaur.ERR_PROGRAM_CHANGED) ||
                    Model.sameString(error, "http--402") || Model.sameString(error, "http--403"))) {
                return false;
            }
        }
        return true;
    }

    public function uploadQueued(sessionId as String) as Boolean {
        var ids = _store.loadUploadQueue();
        return ids != null && UploadLogic.containsString(ids, sessionId);
    }

    // Opens a live request. No error, notice or retry of the host or the upload changes here.
    public function liveSend(purpose as String, method as Communications.HttpRequestMethod,
                             path as String, params as Dictionary?, write as Boolean) as Number {
        if (_requestInFlight) {
            return LIVE_BUSY;
        }
        var key = liftosaurKey();
        if (key == null) {
            return LIVE_NO_KEY;
        }
        var small = Model.sameString(purpose, Liftosaur.REQ_LIVE_HISTORY) ||
            Model.sameString(purpose, Liftosaur.REQ_LIVE_ENDED) ||
            Model.sameString(purpose, Liftosaur.REQ_LIVE_VERIFY) ||
            Model.sameString(purpose, Liftosaur.REQ_LIVE_DISCARD);
        if (!_fake && (!online() ||
                (!small && System.getSystemStats().freeMemory < LiftosaurLogic.SYNC_NEED_DAY))) {
            return LIVE_LATER;
        }
        var shown = _host.errorCode();
        var headers = apiHeaders(write);
        _host.setErrorCode(shown);
        if (headers == null) {
            return LIVE_LATER;
        }
        return transmit("https://www.liftosaur.com/api/v1" + path, method, params, headers as Dictionary,
            Communications.HTTP_RESPONSE_CONTENT_TYPE_JSON, purpose, null) ? LIVE_SENT : LIVE_LATER;
    }

    // The discard is done or has to wait: the queue goes on.
    public function liveDiscardDone() as Void {
        scheduleAsyncWork();
    }

    // Resume / Save / Discard after the phone ended the workout; false while it cannot open.
    public function showPhoneEnded(deleted as Boolean) as Boolean {
        if (_fake) {
            if (!_fakeScreenTaken) {
                _fakeEnded.add(deleted);
            }
            return !_fakeScreenTaken;
        }
        return Navigator.phoneEnded(deleted);
    }

    public function fakeScreen(taken as Boolean) as Void {
        _fakeScreenTaken = taken;
    }

    // Whether a change of the phone may be shown now: the Overview or the set screen, without a
    // rest the Overview only (else a set is being done).
    public function lookScreen(resting as Boolean) as Boolean {
        if (_fake) {
            return !_fakeScreenTaken && (resting || _fakeOverview);
        }
        var top = WatchUi.getCurrentView()[0];
        return top instanceof OverviewView || (resting && top instanceof ExerciseView);
    }

    // Whether the top screen is one a change may be applied under.
    public function applyScreen() as Boolean {
        if (_fake) {
            return !_fakeScreenTaken;
        }
        var top = WatchUi.getCurrentView()[0];
        return top instanceof OverviewView || top instanceof ExerciseView;
    }

    // The bottom row of the workout screens for a few seconds; ids: only over these exercises.
    public function notePhone(text as String, ids as Array?) as Void {
        if (_fake) {
            _fakeNotes.add(text);
            return;
        }
        getApp().phoneNote(text, ids);
    }

    public function fakeNotes() as Array {
        return _fakeNotes;
    }

    public function fakeOverview(shown as Boolean) as Void {
        _fakeOverview = shown;
    }

    public function fakeEnded() as Array {
        return _fakeEnded;
    }

    // Sets of a live workout that Liftosaur's record lacks (LiveLogic.missingSets).
    public function noteMissing(sessionId as String, missing as Array) as Void {
        if (missing.size() == 0) {
            return;
        }
        _missingId = sessionId;
        _missingNote = LiftosaurLogic.missingNotice(missing);
        _uploadNote = _missingNote;
        LiftosaurLogic.saveUploadProblem(LiftosaurLogic.missingDetail(missing));
        WatchUi.requestUpdate();
    }

    public function missingNote(sessionId as Object?) as String? {
        return Model.sameString(sessionId, _missingId) ? _missingNote : null;
    }

    private function isLiveRequest(purpose as String?) as Boolean {
        return purpose != null && purpose.find("live_") == 0;
    }

    public function clearNotice() as Void {
        _notice = null;
        _uploadNote = null;
    }

    public function setNotice(text as String) as Void {
        clearNotice();
        _notice = text;
    }

    // Tests drive replies through onApiReply / continueAsyncWork without network or timers.
    public function useFakeTransport() as Void {
        _fake = true;
    }

    public function requestNumber() as Number {
        return _requestSeq;
    }

    public function requestPurpose() as String? {
        return _requestInFlight ? _responsePurpose : null;
    }

    public function requestUploadId() as String? {
        return _requestInFlight ? _responseUploadId : null;
    }

    // Tests only: {"url", "headers", "body"} of the last webhook request.
    public function fakeRequest() as Dictionary? {
        return _fakeRequest;
    }

    public function retryAttempts() as Number {
        return _retryAttempt;
    }

    public function retryWaiting() as Boolean {
        return _retryDue != null;
    }

    private function arm() as Void {
        if (_fake) {
            return;
        }
        if (_timer != null) {
            (_timer as Timer.Timer).stop();
        }
        var delay = LiftosaurLogic.nextDelayMs([_requestDue, _asyncDue, _retryDue, _liveDue],
            System.getTimer());
        if (delay == null) {
            return;
        }
        if (_timer == null) {
            _timer = new Timer.Timer();
        }
        (_timer as Timer.Timer).start(method(:onTimer), delay as Number, false);
    }

    // Timer target (public for method()).
    public function onTimer() as Void {
        runDue(System.getTimer());
    }

    // Runs what is due at now: the request deadline, then the async step, then the retry.
    public function runDue(now as Number) as Void {
        if (LiftosaurLogic.isDue(_requestDue, now)) {
            requestTimedOut();
        }
        if (LiftosaurLogic.isDue(_asyncDue, now)) {
            continueAsyncWork();
        }
        if (LiftosaurLogic.isDue(_retryDue, now)) {
            retryNow();
        }
        if (LiftosaurLogic.isDue(_liveDue, now)) {
            _liveDue = null;
            (_live as LiveLink).run(now);
        }
        arm();
    }

    // The key entered on the watch is the only source. Never logged or drawn unmasked.
    private function liftosaurKey() as String? {
        if (!_storedKeyLoaded) {
            _storedKey = _store.loadApiKey();
            _storedKeyLoaded = true;
        }
        return _storedKey;
    }

    public function keyLabel() as String {
        var key = liftosaurKey();
        return key == null ? "Not set" : LiftosaurLogic.maskKey(key as String);
    }

    public function hasKey() as Boolean {
        return liftosaurKey() != null;
    }

    // Returns an error message, or null when the key was saved.
    public function saveKey(text as String?) as String? {
        var key = LiftosaurLogic.cleanKey(text);
        if (key == null) {
            return "Key is empty or invalid";
        }
        var saved = _store.saveApiKey(key as String);
        _storedKeyLoaded = false;
        // Reloaded at once, so a later change from the phone is seen as a change.
        liftosaurKey();
        return saved ? null : "Key not saved";
    }

    public function clearKey() as Boolean {
        var cleared = _store.deleteApiKey();
        _storedKeyLoaded = false;
        liftosaurKey();
        return cleared;
    }

    // The phone settings changed. Cheap: only the key is read again; a new one starts a sync
    // from the timer. A key that was never read this launch cannot count as changed.
    public function settingsChanged() as Void {
        if (Prefs.saveGarminActivity() || !WebhookLogic.validUrl(Prefs.webhookUrl())) {
            clearHookNotice();
        }
        var known = _storedKeyLoaded;
        var before = _storedKey;
        _storedKeyLoaded = false;
        var key = liftosaurKey();
        if (known && key != null && !Model.sameString(before, key) && !_host.workoutBusy() &&
            !_requestInFlight) {
            _syncRequested = true;
            scheduleAsyncWork();
        }
    }

    // A request is out, or its reply still waits to be mapped: nothing else may start.
    private function busy() as Boolean {
        return _requestInFlight || _mapPurpose != null;
    }

    // Read-only GET /programs/current; the result is shown from handleApiResponse.
    // Returns an error message, or null when the request started.
    public function testKey() as String? {
        live().abandon();
        if (busy()) {
            return "Busy, try again";
        }
        var saved = _host.errorCode();
        var started = makeApiRequest("/programs/current", Communications.HTTP_REQUEST_METHOD_GET,
            null, false, Liftosaur.REQ_KEY_TEST, null);
        var failure = _host.errorCode();
        var message = started ? null : (failure == Err.LIFTOSAUR_KEY_REQUIRED ?
            "Set Liftosaur key in Settings" : (failure == Err.PHONE_NOT_CONNECTED ?
                "Phone not connected" : "No connection"));
        _host.setErrorCode(saved);
        return message;
    }

    private function keyTestDone(responseCode as Number, data as Object?) as Void {
        var message = "No connection";
        if (responseCode >= 200 && responseCode < 300) {
            var body = responseBody(data);
            var program = body == null ? null : (body["program"] instanceof Dictionary ?
                body["program"] as Dictionary : body);
            var name = program == null ? null : program["name"];
            message = "Key OK" + (name instanceof String ? " · " + (name as String) : "");
        } else if (responseCode == 401 || responseCode == 403) {
            message = "Key rejected";
        } else {
            message = LiftosaurLogic.keyTestFailure(responseCode);
        }
        Navigator.replaceFeedback(message);
    }

    private function deviceId() as String? {
        var existing = _store.loadDeviceId();
        if (existing != null) {
            return existing;
        }
        if (_store.hasUnsupportedRecord() || _store.hasCorruptRecord()) {
            _host.setErrorCode(Err.SAVED_SETTINGS_ARE_DAMAGED);
            return null;
        }
        Math.srand((Time.now().value() % 1000000) * 1000 +
            (System.getTimer() % 1000));
        var alphabet = "abcdefghijklmnopqrstuvwxyz0123456789";
        var id = "nextset-";
        for (var i = 0; i < 24; i++) {
            var index = Math.rand() % alphabet.length();
            id += alphabet.substring(index, index + 1);
        }
        if (!_store.saveDeviceId(id)) {
            _host.setErrorCode(Err.SETTINGS_SAVE_FAILED);
            return null;
        }
        return id;
    }

    private function clientHeader() as String {
        if (_clientHeader == null) {
            _clientHeader = "nextset-watch/" +
                (WatchUi.loadResource($.Rez.Strings.AppVersion) as String);
        }
        return _clientHeader as String;
    }

    private function apiHeaders(write as Boolean) as Dictionary? {
        var key = liftosaurKey();
        if (key == null) {
            _host.setErrorCode(Err.LIFTOSAUR_KEY_REQUIRED);
            return null;
        }
        var id = null;
        if (write) {
            id = deviceId();
            if (id == null) {
                return null;
            }
        }
        return LiftosaurLogic.requestHeaders(key as String, clientHeader(), id);
    }

    private function online() as Boolean {
        var settings = System.getDeviceSettings();
        return LiftosaurLogic.isOnline(settings.phoneConnected,
            settings has :connectionAvailable ? settings.connectionAvailable : null);
    }

    // One-shot retry with backoff while the app is open; never during a workout or its save.
    private function scheduleRetry() as Void {
        if (_host.workoutBusy()) {
            return;
        }
        // A quiet sync is not retried (the next launch asks again); a due webhook always is.
        if (_store.loadHook() == null && ((_quiet && _routineSyncRunning) ||
            ((_uploadHeld || pendingUploadCount() == 0) &&
                (_syncHeld || (_journal == null && _store.loadRoutineSync() == null))))) {
            return;
        }
        _retryDue = System.getTimer() + LiftosaurLogic.retryDelayMinutes(_retryAttempt) * 60000;
        _retryAttempt++;
        arm();
    }

    // Timer target. A workout in progress is left alone; finalization calls resumeUploads() later.
    public function retryNow() as Void {
        _retryDue = null;
        // Before the return: work that is already running then sends the webhook when it ends.
        _hookTried = false;
        if (_host.workoutBusy() || _requestInFlight) {
            return;
        }
        resumeWork();
    }

    private function makeApiRequest(path as String,
                                    httpMethod as Communications.HttpRequestMethod,
                                    params as Dictionary?, write as Boolean,
                                    purpose as String, uploadId as String?) as Boolean {
        if (_requestInFlight) {
            return false;
        }
        var headers = apiHeaders(write);
        if (headers == null) {
            return false;
        }
        if (!_fake && !enoughMemory(purpose)) {
            return false;
        }
        if (!_fake && !online()) {
            // Nothing is sent; the queue and journal stay as they are.
            _host.setErrorCode(Err.PHONE_NOT_CONNECTED);
            if (!Model.sameString(purpose, Liftosaur.REQ_KEY_TEST)) {
                scheduleRetry();
            }
            WatchUi.requestUpdate();
            return false;
        }
        if (transmit("https://www.liftosaur.com/api/v1" + path, httpMethod, params,
            headers as Dictionary, Communications.HTTP_RESPONSE_CONTENT_TYPE_JSON,
            purpose, uploadId)) {
            return true;
        }
        var upload = Model.sameString(purpose, Liftosaur.REQ_UPLOAD_HISTORY) ||
            Model.sameString(purpose, Liftosaur.REQ_UPLOAD_CURRENT) ||
            Model.sameString(purpose, Liftosaur.REQ_UPLOAD_START) ||
            Model.sameString(purpose, Liftosaur.REQ_UPLOAD_SETS) ||
            Model.sameString(purpose, Liftosaur.REQ_UPLOAD_FINISH);
        _failLabel = null;
        if (!upload && !Model.sameString(purpose, Liftosaur.REQ_KEY_TEST)) {
            LiftosaurLogic.saveSyncProblem("Request not sent");
        }
        _host.setErrorCode(upload ? Err.WORKOUT_UPLOAD_FAILED : Err.ROUTINE_SYNC_REQUEST_FAILED);
        WatchUi.requestUpdate();
        return false;
    }

    // Opens the one request and sends it; false when makeWebRequest threw (nothing is in flight
    // then). The url is never logged.
    private function transmit(url as String, httpMethod as Communications.HttpRequestMethod,
                              params as Dictionary?, headers as Dictionary,
                              responseType as Communications.HttpResponseContentType,
                              purpose as String, uploadId as String?) as Boolean {
        var ticket = new RequestTicket(openRequest(purpose, uploadId), self);
        if (_fake) {
            _fakeTicket = ticket;
            if (isWebhookRequest(purpose) || isLiveRequest(purpose)) {
                _fakeRequest = {"url" => url, "headers" => headers, "body" => params,
                    "responseType" => responseType};
            }
            startRequestTimer(purpose);
            return true;
        }
        try {
            Communications.makeWebRequest(url, params, {
                    :method => httpMethod,
                    :headers => headers,
                    :responseType => responseType,
                    :context => null,
                    :maxBandwidth => 0
                }, ticket.method(:onReply));
            startRequestTimer(purpose);
            return true;
        } catch (error) {
            endRequest();
        }
        return false;
    }

    private function isWebhookRequest(purpose as String?) as Boolean {
        return Model.sameString(purpose, Liftosaur.REQ_WEBHOOK) ||
            Model.sameString(purpose, Liftosaur.REQ_WEBHOOK_TEST);
    }

    // Its own url and headers: never apiHeaders(). The body is an empty object. The reply is asked
    // as text: asked as JSON, anything else (even a plain 200) arrives as 404.
    private function sendWebhook(url as String, purpose as String) as Boolean {
        return transmit(url, Communications.HTTP_REQUEST_METHOD_POST, {},
            WebhookLogic.headers(), Communications.HTTP_RESPONSE_CONTENT_TYPE_TEXT_PLAIN,
            purpose, null);
    }

    // Sends the call that is due, once per run; true when a request is now in flight.
    private function sendDueWebhook() as Boolean {
        if (busy() || _hookTried || _host.workoutBusy()) {
            return false;
        }
        var due = _store.loadHook();
        if (due == null) {
            return false;
        }
        var url = Prefs.webhookUrl();
        if (!WebhookLogic.validUrl(url)) {
            // The address was removed: the webhook is off.
            _store.clearHook();
            return false;
        }
        var now = Time.now().value();
        var since = (due as Array)[0] as Number;
        if (since > now || now - since > WebhookLogic.MAX_AGE_SEC) {
            _store.clearHook();
            webhookFailed("gave up after 7 days");
            return false;
        }
        if (!_fake && !online()) {
            // Nothing is sent and no attempt is counted.
            scheduleRetry();
            return false;
        }
        _hookTried = true;
        return sendWebhook(url, Liftosaur.REQ_WEBHOOK);
    }

    private function webhookReplied(responseCode as Number) as Void {
        var outcome = WebhookLogic.outcome(responseCode);
        if (outcome == WebhookLogic.RETRY) {
            var due = _store.loadHook();
            if (due != null && responseCode != -104) {
                _store.saveHook((due as Array)[0] as Number, ((due as Array)[1] as Number) + 1);
            }
            scheduleRetry();
            return;
        }
        _store.clearHook();
        if (outcome == WebhookLogic.DONE) {
            LiftosaurLogic.saveHookProblem(null);
            clearHookNotice();
        } else {
            webhookFailed(LiftosaurLogic.codeLabel(responseCode));
        }
        WatchUi.requestUpdate();
    }

    // Diagnostics always; Home only when the receiver is the one that creates the Garmin activity.
    private function webhookFailed(label as String) as Void {
        LiftosaurLogic.saveHookProblem(label);
        if (!Prefs.saveGarminActivity()) {
            _hookFailLabel = label;
            showFailedWebhook();
            WatchUi.requestUpdate();
        }
    }

    // At launch: a failure that arrived after Home was last seen is shown again. Nothing is read
    // while a Garmin activity is saved.
    public function restoreWebhookNotice() as Void {
        if (Prefs.saveGarminActivity() || !WebhookLogic.validUrl(Prefs.webhookUrl()) ||
            _store.loadHook() != null) {
            return;
        }
        _hookFailLabel = LiftosaurLogic.loadHookProblem();
        showFailedWebhook();
    }

    // Anything else on Home (a failed upload or sync) wins.
    private function showFailedWebhook() as Void {
        if (_hookFailLabel != null && _host.errorCode() == Err.NONE) {
            _host.setErrorCode(Err.WEBHOOK_FAILED);
        }
    }

    private function clearHookNotice() as Void {
        _hookFailLabel = null;
        if (_host.errorCode() == Err.WEBHOOK_FAILED) {
            _host.setErrorCode(Err.NONE);
        }
    }

    // Only a response code is added: the text for giving up does not fit the Home line
    // (Diagnostics has it).
    public function webhookFailedNotice() as String {
        var label = _hookFailLabel;
        var code = label != null && (label.find("HTTP ") == 0 || label.find("CIQ ") == 0);
        return "Garmin sync failed" + (code ? " · " + (label as String) : "");
    }

    // Settings → Test webhook: the same request, shown from handleApiResponse; hook.due is left
    // alone. Returns an error message, or null when the request started.
    public function testWebhook() as String? {
        live().abandon();
        if (busy()) {
            return "Busy, try again";
        }
        var url = Prefs.webhookUrl();
        if (!WebhookLogic.validUrl(url)) {
            return "No valid webhook URL";
        }
        if (!_fake && !online()) {
            return "Phone not connected";
        }
        return sendWebhook(url, Liftosaur.REQ_WEBHOOK_TEST) ? null : "No connection";
    }

    // Marks a request in flight and returns its number (0: one is already open).
    public function openRequest(purpose as String, uploadId as String?) as Number {
        if (_requestInFlight) {
            return 0;
        }
        _requestSeq++;
        _responsePurpose = purpose;
        _responseUploadId = uploadId;
        _requestInFlight = true;
        return _requestSeq;
    }

    private function startRequestTimer(purpose as String) as Void {
        _requestDue = System.getTimer() + (Model.sameString(purpose, Liftosaur.REQ_KEY_TEST) ||
            Model.sameString(purpose, Liftosaur.REQ_WEBHOOK_TEST) ? LiftosaurLogic.KEY_TEST_TIMEOUT_MS :
            (isLiveRequest(purpose) ? LIVE_TIMEOUT_MS : LiftosaurLogic.REQUEST_TIMEOUT_MS));
        arm();
    }

    private function endRequest() as Void {
        _requestInFlight = false;
        _responsePurpose = null;
        _responseUploadId = null;
        _requestDue = null;
        arm();
    }

    // Gives up on the open request. The order matters: cancelAllRequests() runs the pending
    // callback (-1003) inside the call, so the request is ended and the number raised first.
    private function closeRequest() as Void {
        endRequest();
        _requestSeq++;
        if (_fake) {
            // Does what Garmin does inside cancelAllRequests().
            if (_fakeTicket != null) {
                (_fakeTicket as RequestTicket).onReply(-1003, null);
            }
            return;
        }
        try {
            // Frees Garmin's request queue.
            Communications.cancelAllRequests();
        } catch (error) {
            // The request number is already raised, a late reply is ignored.
        }
    }

    // Timer target (public for method()): no callback came. Every write is idempotent, so this is
    // handled like a -300 reply; the persisted job and journal are the source of truth.
    public function requestTimedOut() as Void {
        if (!_requestInFlight) {
            return;
        }
        var purpose = _responsePurpose;
        var uploadId = _responseUploadId;
        closeRequest();
        if (Model.sameString(purpose, Liftosaur.REQ_KEY_TEST) ||
            Model.sameString(purpose, Liftosaur.REQ_WEBHOOK_TEST)) {
            // Only while "Testing" is still shown; never push a screen over whatever came next.
            if (WatchUi.getCurrentView()[0] instanceof FeedbackView) {
                Navigator.replaceFeedback(LiftosaurLogic.KEY_TEST_TIMEOUT_TEXT);
            }
            pumpAsyncWork();
            return;
        }
        handleApiResponse(purpose, uploadId, -300, null);
    }

    // A sync reply is held whole while it is converted; with too little free memory the request
    // would end in a crash, so stop first with a recoverable error and a reason in Diagnostics.
    private function enoughMemory(purpose as String) as Boolean {
        var need = LiftosaurLogic.syncMemoryNeed(purpose);
        if (need == 0) {
            return true;
        }
        var free = System.getSystemStats().freeMemory;
        if (LiftosaurLogic.enoughFree(purpose, free)) {
            return true;
        }
        _host.setErrorCode(Err.SYNC_LOW_MEMORY);
        LiftosaurLogic.saveSyncProblem("Low memory: " + (free / 1024).toString() + " KB free, " +
            (need / 1024).toString() + " KB needed");
        WatchUi.requestUpdate();
        return false;
    }

    // The journal of the running sync: the in-memory copy, else one read from the store.
    private function syncJournal() as Dictionary? {
        if (_journal == null) {
            _journal = _store.loadRoutineSync();
        }
        return _journal;
    }

    private function dropStaged() as Void {
        // A waiting upload map keeps its turn on the timer.
        if (_mapPurpose == null) {
            _asyncDue = null;
            arm();
        }
        _stage = STAGE_NONE;
        _pendingRoutine = null;
        _pendingJournal = null;
        _pendingReply = null;
    }

    // Steps staged by a reply handler; the host (tests) may run them without the timer.
    public function pendingSteps() as Number {
        return (_mapPurpose == null ? 0 : 1) + (_stage == STAGE_PROJECT ? 3 :
            (_stage == STAGE_ROUTINE ? 2 : (_stage == STAGE_JOURNAL ? 1 : 0)));
    }

    // Runs the next staged step: the mapping of an upload reply (which may send the next
    // request), else the next commit of the sync (no request is sent). A failed commit ends the
    // sync with ROUTINE_SYNC_SAVE_FAILED; the journal in the store is then still the last
    // committed one.
    public function runPendingStep() as Void {
        if (_mapPurpose != null) {
            Breadcrumb.enterForPurpose(_mapPurpose);
            mapUploadReply();
            Breadcrumb.leave();
            return;
        }
        Breadcrumb.enter(_stage == STAGE_PROJECT ? Breadcrumb.STEP_SYNC_DAY :
            (_stage == STAGE_ROUTINE ? Breadcrumb.STEP_ROUTINE_COMMIT : Breadcrumb.STEP_JOURNAL_COMMIT),
            Breadcrumb.week, Breadcrumb.day);
        runPendingStepBody();
        Breadcrumb.leave();
    }

    private function runPendingStepBody() as Void {
        if (_host.workoutBusy()) {
            pauseForWorkout();
            return;
        }
        if (_stage == STAGE_PROJECT) {
            stepProjectRoutine();
        } else if (_stage == STAGE_ROUTINE) {
            stepValidateAndCommitRoutine();
        } else if (_stage == STAGE_JOURNAL) {
            var journal = _pendingJournal as Dictionary;
            dropStaged();
            if (!_store.commitPair("rsync", journal)) {
                stageFailed();
                return;
            }
            _journal = journal;
        }
    }

    // Step one b (day replies with exercises): the projection of the checked reply into the
    // compact routine; the raw reply is dropped here.
    private function stepProjectRoutine() as Void {
        var reply = _pendingReply;
        _pendingReply = null;
        var journal = _pendingJournal as Dictionary;
        var routine = Catalog.projectChecked(reply, journal["sequence"] as Number,
            journal["index"] as Number);
        reply = null;
        if (routine == null && Catalog.dayEmpty) {
            // Every exercise had no working sets: like an empty day, not counted as skipped.
            if (Catalog.leftOut != null && !(journal["skipNote"] instanceof String)) {
                journal["skipNote"] = Catalog.leftOut;
            }
            _stage = STAGE_JOURNAL;
            return;
        }
        if (routine == null) {
            // Exercises NextSet cannot run: the day is skipped, the reason goes to Diagnostics.
            journal["skipCount"] = (journal["skipCount"] instanceof Number ?
                journal["skipCount"] as Number : 0) + 1;
            journal["skipNote"] = Catalog.lastProblem == null ? _pendingTag + ": not supported" :
                Catalog.lastProblem as String;
            _stage = STAGE_JOURNAL;
            return;
        }
        var ids = (journal["routineIds"] as Array).slice(0, null);
        ids.add((routine as Dictionary)["id"]);
        journal["routineIds"] = ids;
        if (Catalog.leftOut != null && !(journal["skipNote"] instanceof String)) {
            // A note only (the day still syncs, so it is not counted as skipped).
            journal["skipNote"] = Catalog.leftOut;
        }
        _pendingRoutine = routine;
        _stage = STAGE_ROUTINE;
    }

    // Step two: the single validation of the projected routine, then its commit. A routine
    // NextSet cannot run is skipped like an unsupported day (the journal step records it).
    private function stepValidateAndCommitRoutine() as Void {
        var routine = _pendingRoutine as Dictionary;
        _pendingRoutine = null;
        if (!Catalog.validRoutine(routine) ||
            !Model.validNonblankText(routine["name"], Model.MAX_DAY_NAME_BYTES)) {
            var journal = _pendingJournal as Dictionary;
            // The id was appended by the reply step: drop it again.
            var all = journal["routineIds"] as Array;
            journal["routineIds"] = all.slice(0, all.size() - 1);
            journal["skipCount"] = (journal["skipCount"] instanceof Number ?
                journal["skipCount"] as Number : 0) + 1;
            journal["skipNote"] = "W" + routine["week"].toString() + " D" +
                routine["dayInWeek"].toString() + ": routine rejected";
            _stage = STAGE_JOURNAL;
            return;
        }
        if (!_store.commitPairChecked("routine." + (routine["id"] as String), routine)) {
            stageFailed();
            return;
        }
        _stage = STAGE_JOURNAL;
    }

    private function stageFailed() as Void {
        dropStaged();
        _journal = null;
        _routineSyncRunning = false;
        _host.setErrorCode(Err.ROUTINE_SYNC_SAVE_FAILED);
        quietFailure();
        WatchUi.requestUpdate();
    }

    // An automatic sync that failed leaves Home as it was: the journal is dropped (committed
    // routines in use stay) and only Diagnostics has the reason. A rejected key is still shown.
    private function quietFailure() as Void {
        if (!_quiet) {
            return;
        }
        _quiet = false;
        var code = _host.errorCode();
        if (code == Err.PHONE_NOT_CONNECTED || code == Err.ROUTINE_SYNC_SAVE_FAILED) {
            LiftosaurLogic.saveSyncProblem(Err.message(code));
        }
        var journal = _store.loadRoutineSync();
        if (journal != null) {
            abandonJournal(journal as Dictionary);
        }
        if (code != Err.LIFTOSAUR_UNAUTHORIZED && code != Err.SAVED_SETTINGS_ARE_DAMAGED) {
            _host.setErrorCode(_codeBeforeQuiet);
        }
    }

    // A workout is being started, is active or is being saved: no sync request, step or pivot runs
    // until it is over. The journal stays; uploads go on.
    public function pauseForWorkout() as Void {
        _pausedByWorkout = true;
        _syncRequested = false;
        // No retry waits during a workout; saving it starts everything over.
        if (_retryDue != null) {
            _retryDue = null;
            _retryDropped = true;
        }
        dropStaged();
        _journal = null;
        _routineSyncRunning = false;
        if (_requestInFlight && isSyncRequest(_responsePurpose)) {
            closeRequest();
        }
    }

    // The workout did not start: the paused work goes on (from the timer, not from this call).
    public function resumeAfterFailedStart() as Void {
        if (!_pausedByWorkout || _host.workoutBusy()) {
            return;
        }
        _pausedByWorkout = false;
        var journal = _store.loadRoutineSync();
        if (journal != null && !_syncHeld) {
            runJournal(journal as Dictionary);
        }
        if (_routineSyncRunning || _refreshAfterUploads || _store.loadHook() != null) {
            _uploadRequested = true;
            scheduleAsyncWork();
        }
        if (_retryDropped) {
            _retryDropped = false;
            scheduleRetry();
        }
    }

    private function isSyncRequest(purpose as String?) as Boolean {
        return Model.sameString(purpose, Liftosaur.REQ_SYNC_NEXT) ||
            Model.sameString(purpose, Liftosaur.REQ_SYNC_DAY);
    }

    private function runJournal(journal as Dictionary) as Void {
        if (!_routineSyncRunning) {
            _quiet = journal["auto"] == true;
            _codeBeforeQuiet = _host.errorCode();
        }
        _routineSyncRunning = true;
    }

    // Drops the journal and the routines it committed that the stored config does not use.
    private function abandonJournal(journal as Dictionary) as Void {
        var keep = _host.routineIds();
        var abandoned = journal["routineIds"] as Array;
        for (var i = 0; i < abandoned.size(); i++) {
            if (!UploadLogic.containsString(keep, abandoned[i])) {
                _store.deletePair("routine." + (abandoned[i] as String));
            }
        }
        _store.deletePair("rsync");
    }

    // A new journal in PHASE_FIRST (the first /workout/next is asked); false with the error set.
    private function freshJournal(automatic as Boolean) as Boolean {
        var config = _host.syncConfig();
        if (config == null) {
            return false;
        }
        var sequence = ((config as Dictionary)["routineSyncSeq"] as Number) + 1;
        var journal = {
            "sequence" => sequence,
            "phase" => Liftosaur.PHASE_FIRST,
            "index" => 0,
            "routineIds" => []
        };
        // syncConfig() may come without the routines, so ask for their ids.
        _quiet = automatic && _host.routineIds().size() > 0;
        if (_quiet) {
            // Persisted, so a sync interrupted by leaving the app resumes quietly too.
            journal["auto"] = true;
        }
        if (!_store.commitPair("rsync", journal)) {
            _host.setErrorCode(Err.ROUTINE_SYNC_SAVE_FAILED);
            return false;
        }
        _journal = null;
        return true;
    }

    // The user's "Sync routines": never quiet, and every queued upload is tried again.
    public function syncRoutines() as Boolean {
        if (liftosaurKey() == null) {
            _host.setErrorCode(Err.LIFTOSAUR_KEY_REQUIRED);
            WatchUi.requestUpdate();
            return false;
        }
        _syncHeld = false;
        _failedUploads = [];
        _uploadNote = null;
        _hookTried = false;
        _syncRequested = false;
        if (_routineSyncRunning && _requestInFlight && isSyncRequest(_responsePurpose)) {
            if (!_quiet) {
                return true;
            }
            closeRequest();
        }
        return startRoutineSync(false);
    }

    private function startRoutineSync(automatic as Boolean) as Boolean {
        dropStaged();
        _journal = null;
        _launchRefresh = false;
        _pausedByWorkout = false;
        _quiet = false;
        _codeBeforeQuiet = _host.errorCode();
        var journal = _store.loadRoutineSync();
        if (_store.hasUnsupportedRecord() || _store.hasCorruptRecord()) {
            _host.setErrorCode(Err.ROUTINE_SYNC_SAVE_FAILED);
            return false;
        }
        // A new sync always restarts: a journal that keeps failing must not be resumed forever.
        // Launch-time resume goes through resumeUploads().
        if (journal != null) {
            abandonJournal(journal as Dictionary);
        }
        if (!freshJournal(automatic)) {
            quietFailure();
            return false;
        }
        if (!_quiet) {
            _host.setErrorCode(Err.NONE);
            _notice = null;
        }
        _retryAttempt = 0;
        _refreshAfterUploads = false;
        _routineSyncRunning = true;
        _uploadRequested = true;
        WatchUi.requestUpdate();
        pumpAsyncWork();
        return true;
    }

    // Once at launch, before resumeUploads: nothing held here starts by itself.
    public function holdAfterCrash(hold as Number) as Void {
        if (hold == Breadcrumb.HOLD_SYNC) {
            _syncHeld = true;
            showStopped(Err.ROUTINE_SYNC_STOPPED_APP);
        } else if (hold == Breadcrumb.HOLD_UPLOAD) {
            _uploadHeld = true;
            _uploadCrashed = true;
            var ids = _store.loadUploadQueue();
            if (ids != null && ids.size() == 0) {
                releaseUploadHold();
            } else {
                showStopped(Err.WORKOUT_UPLOAD_STOPPED_APP);
            }
        }
    }

    private function showStopped(code as Number) as Void {
        if (_host.errorCode() == Err.NONE || _host.errorCode() == Err.WEBHOOK_FAILED) {
            _host.setErrorCode(code);
        }
    }

    // An upload went through, or the user dropped it.
    private function releaseUploadHold() as Void {
        _uploadHeld = false;
        if (_uploadCrashed) {
            _uploadCrashed = false;
            Breadcrumb.clearLast();
        }
    }

    // The user's retry: also starts a held upload.
    public function retryUploads() as Void {
        _uploadHeld = false;
        restartUploads();
    }

    // At launch and after a saved workout. The first request goes out from the timer: these
    // callbacks have no room left to load a queued job.
    public function resumeUploads() as Void {
        live().resume();
        _deferPump = true;
        restartUploads();
        _deferPump = false;
    }

    private function restartUploads() as Void {
        _retryAttempt = 0;
        _retryDropped = false;
        _failedUploads = [];
        _hookTried = false;
        resumeWork();
    }

    // At launch: routines older than the refresh age are synced once the queued uploads are done.
    public function launchRefresh(now as Number) as Void {
        if (_syncHeld || liftosaurKey() == null || _host.workoutBusy() || _store.loadRoutineSync() != null ||
            !(_fake || online()) || !LiftosaurLogic.refreshDue(LiftosaurLogic.loadSyncTime(), now)) {
            return;
        }
        _refreshAfterUploads = true;
        _launchRefresh = true;
        _uploadRequested = true;
        // Not from onStart itself: the launch callback stays as light as before.
        scheduleAsyncWork();
    }

    private function resumeWork() as Void {
        _uploadRequested = true;
        var journal = _store.loadRoutineSync();
        if (_store.hasUnsupportedRecord() || _store.hasCorruptRecord()) {
            _host.setErrorCode(Err.ROUTINE_SYNC_SAVE_FAILED);
        } else if (_host.workoutBusy()) {
            _pausedByWorkout = true;
        } else if (journal != null && !_syncHeld) {
            if (_pausedByWorkout && pendingUploadCount() > 0) {
                // The finished workout goes first; the refresh after it replaces this journal, so
                // there is one sync, not two.
                _refreshAfterUploads = true;
                _launchRefresh = journal["auto"] == true;
            } else {
                _pausedByWorkout = false;
                runJournal(journal as Dictionary);
            }
        }
        if (_deferPump) {
            scheduleAsyncWork();
        } else {
            pumpAsyncWork();
        }
    }

    public function pendingUploadCount() as Number {
        var ids = _store.loadUploadQueue();
        return ids == null ? 0 : ids.size();
    }

    // Asked when the app closes (Reminder): true when the next launch would send a queued upload
    // by itself. A workout is checked first, so closing during one reads no storage. A job stuck
    // with an error does not count; one whose last request will just be retried does.
    public function uploadWaiting() as Boolean {
        if (_host.workoutBusy() || _uploadHeld || liftosaurKey() == null) {
            return false;
        }
        var ids = _store.loadUploadQueue();
        if (ids == null || _store.hasUnsupportedRecord() || _store.hasCorruptRecord()) {
            return false;
        }
        for (var i = 0; i < ids.size(); i++) {
            var job = _store.peekUpload(ids[i] as String);
            if (_store.hasUnsupportedRecord() || _store.hasCorruptRecord()) {
                return false;
            }
            if (job == null || Model.sameString(job["state"], Liftosaur.STATE_BLOCKED) ||
                Model.sameString(job["state"], Liftosaur.STATE_DONE)) {
                continue;
            }
            var error = job["lastError"];
            if (error == null || LiftosaurLogic.retryableError(error)) {
                return true;
            }
        }
        return false;
    }

    // The first queued upload that stopped on an error (blocked, mapping, program error...).
    private function stuckUpload() as Dictionary? {
        var ids = _store.loadUploadQueue();
        if (_uploadHeld && ids != null && ids.size() > 0) {
            return _store.peekUpload(ids[0] as String);
        }
        for (var i = 0; ids != null && i < ids.size(); i++) {
            // State and error only: the job is validated when the queue loads it.
            var job = _store.peekUpload(ids[i] as String);
            if (job != null && (Model.sameString(job["state"], Liftosaur.STATE_BLOCKED) ||
                job["lastError"] != null)) {
                return job;
            }
        }
        return null;
    }

    public function hasStuckUpload() as Boolean {
        return stuckUpload() != null;
    }

    // Workout name of the upload "Skip this upload" acts on; null when none is stuck.
    public function stuckUploadName() as String? {
        var job = stuckUpload();
        return job == null ? null : (job as Dictionary)["name"] as String;
    }

    // Session id -> "done" | "skipped" | "pending" for the History screen (two small reads).
    public function uploadStatuses() as Dictionary {
        var result = _store.loadUploadStatus();
        var ids = _store.loadUploadQueue();
        for (var i = 0; ids != null && i < ids.size(); i++) {
            result[ids[i]] = Liftosaur.STATUS_PENDING;
        }
        return result;
    }

    public function uploadQueueDamaged() as Boolean {
        return _store.loadUploadQueue() == null;
    }

    // Session id of the stuck upload while it waits for answerSameDay.
    public function sameDayUpload() as String? {
        var job = stuckUpload();
        return job != null && Model.sameString((job as Dictionary)["lastError"], Liftosaur.ERR_SAME_DAY) ?
            (job as Dictionary)["sessionId"] as String : null;
    }

    // Whether this queued upload waits for answerSameDay.
    public function asksSameDay(id as String) as Boolean {
        var ids = _store.loadUploadQueue();
        if (ids == null || !UploadLogic.containsString(ids, id)) {
            return false;
        }
        var job = _store.peekUpload(id);
        return job != null && Model.sameString((job as Dictionary)["lastError"], Liftosaur.ERR_SAME_DAY);
    }

    // The user's answer to "Already in Liftosaur": upload the workout all the same (it is not
    // checked again), or skip it. False: nothing changed.
    public function answerSameDay(id as String, add as Boolean) as Boolean {
        live().abandon();
        if (busy() || !asksSameDay(id)) {
            return false;
        }
        if (!add) {
            return dropUpload(id);
        }
        var job = _store.loadUpload(id);
        if (job == null) {
            return false;
        }
        var again = SessionLogic.copyDictionary(job as Dictionary);
        again["addAgain"] = true;
        again.remove("lastError");
        if (!_store.saveUploadChecked(again)) {
            return false;
        }
        if (_host.errorCode() == Err.WORKOUT_UPLOAD_SAME_DAY) {
            _host.setErrorCode(Err.NONE);
        }
        _uploadHeld = false;
        // From the timer: loading the job again is for the next callback.
        resumeUploads();
        WatchUi.requestUpdate();
        return true;
    }

    // Retires the stuck upload; the local history of that workout is kept.
    public function skipUpload() as Boolean {
        var job = stuckUpload();
        return job != null && dropUpload((job as Dictionary)["sessionId"] as String);
    }

    private function dropUpload(id as String) as Boolean {
        live().abandon();
        if (busy()) {
            return false;
        }
        _store.markUploadStatus(id, Liftosaur.STATUS_SKIPPED);
        if (!_store.removeUploadFromQueue(id)) {
            return false;
        }
        live().uploadGone(id);
        releaseUploadHold();
        _failedUploads = [];
        _uploadRequested = false;
        _host.setErrorCode(Err.NONE);
        setNotice("Upload skipped");
        WatchUi.requestUpdate();
        return true;
    }

    public function clearUploadQueue() as Boolean {
        live().abandon();
        if (busy()) {
            return false;
        }
        _store.clearUploadQueue(true);
        live().uploadGone(null);
        releaseUploadHold();
        _failedUploads = [];
        _uploadRequested = false;
        _host.setErrorCode(Err.NONE);
        setNotice("Upload queue cleared");
        WatchUi.requestUpdate();
        return true;
    }

    // Home status while a request is in flight.
    public function activityLabel() as String? {
        if (_routineSyncRunning) {
            return "Syncing…";
        }
        // The webhook is silent: Home and the summary stay usable while it is out.
        return _uploadRequested && busy() && !isWebhookRequest(_responsePurpose) &&
            !isLiveRequest(_responsePurpose) ?
            "Uploading…" : null;
    }

    public function infoNotice() as String? {
        return _uploadNote != null ? _uploadNote : _notice;
    }

    // One-shot timer target: continue sync/upload work outside the response callback.
    public function continueAsyncWork() as Void {
        _asyncDue = null;
        if (pendingSteps() > 0) {
            runPendingStep();
            if (pendingSteps() > 0) {
                scheduleAsyncWork();
                return;
            }
        }
        if (_syncRequested) {
            _syncRequested = false;
            if (!_host.workoutBusy() && !_requestInFlight) {
                syncRoutines();
                return;
            }
        }
        pumpAsyncWork();
    }

    private function scheduleAsyncWork() as Void {
        _asyncDue = System.getTimer() + 150;
        arm();
    }

    private function pumpAsyncWork() as Void {
        if (busy() || _stage != STAGE_NONE) {
            return;
        }
        // A pending discard goes before everything else.
        if (live().discardFirst()) {
            return;
        }
        if (_routineSyncRunning) {
            advanceRoutineSync();
        } else if (_uploadRequested) {
            advanceUploadQueue();
        }
        if (!busy()) {
            live().idle();
        }
    }

    private function advanceRoutineSync() as Void {
        if (!_routineSyncRunning || _requestInFlight) {
            return;
        }
        if (_host.workoutBusy()) {
            pauseForWorkout();
            pumpAsyncWork();
            return;
        }
        var journal = syncJournal();
        if (journal == null) {
            _routineSyncRunning = false;
            _host.setErrorCode(Err.ROUTINE_SYNC_SAVE_FAILED);
            quietFailure();
            WatchUi.requestUpdate();
            pumpAsyncWork();
            return;
        }
        var settled = _host.settleRoutineSync(journal as Dictionary);
        if (settled < 0) {
            _routineSyncRunning = false;
            _journal = null;
            quietFailure();
            WatchUi.requestUpdate();
            pumpAsyncWork();
            return;
        }
        if (settled == 1) {
            _store.deletePair("rsync");
            _journal = null;
            _routineSyncRunning = false;
            _quiet = false;
            _uploadRequested = true;
            WatchUi.requestUpdate();
            pumpAsyncWork();
            return;
        }
        var phase = journal["phase"] as String;
        var path = null;
        var query = null;
        var purpose = Liftosaur.REQ_SYNC_DAY;
        if (Model.sameString(phase, Liftosaur.PHASE_FIRST)) {
            path = "/workout/next";
            purpose = Liftosaur.REQ_SYNC_NEXT;
        } else if (Model.sameString(phase, Liftosaur.PHASE_PROBE)) {
            // Day number index + 1 of the week /workout/next reported; the day after the last
            // one answers 404 day_not_found (handled with the reply).
            var week = journal["nextWeek"] as Number;
            var dayInWeek = (journal["index"] as Number) + 1;
            Breadcrumb.at(week, dayInWeek);
            path = "/workout/next";
            query = {"programId" => journal["programId"], "week" => week, "dayInWeek" => dayInWeek};
        } else if (!Model.sameString(phase, Liftosaur.PHASE_PROBED)) {
            // A journal of 0.6.x or older (program text phases): restart from the first request.
            restartRoutineSync(journal as Dictionary);
            return;
        }
        if (path != null) {
            if (!makeApiRequest(path as String, Communications.HTTP_REQUEST_METHOD_GET,
                query as Dictionary?, false, purpose, null)) {
                _routineSyncRunning = false;
                _journal = null;
                quietFailure();
                pumpAsyncWork();
            }
            return;
        }
        Breadcrumb.enter(Breadcrumb.STEP_SYNC_PIVOT, 0, 0);
        var applied = _host.applyRoutineSync(journal as Dictionary);
        Breadcrumb.leave();
        if (!applied) {
            if (_host.errorCode() == Err.ROUTINE_SYNC_INVALID_RESPONSE) {
                LiftosaurLogic.saveSyncProblem(journal["skipNote"] instanceof String ?
                    journal["skipNote"] as String : "No day with exercises this week");
            }
            _routineSyncRunning = false;
            _journal = null;
            quietFailure();
            WatchUi.requestUpdate();
            pumpAsyncWork();
            return;
        }
        _store.deletePair("rsync");
        // A day skipped as unsupported keeps its reason in Diagnostics; a clean sync clears it.
        LiftosaurLogic.saveSyncProblem(journal["skipNote"] instanceof String ?
            journal["skipNote"] as String : null);
        _routineSyncRunning = false;
        _journal = null;
        _host.setErrorCode(Err.NONE);
        LiftosaurLogic.saveSyncTime(Time.now().value());
        // While uploads are held the record still has to hold them at the next launch.
        if (!_uploadHeld) {
            _uploadCrashed = false;
            Breadcrumb.clearLast();
        }
        _retryAttempt = 0;
        var skipped = journal["skipCount"] instanceof Number ? journal["skipCount"] as Number : 0;
        if (!_quiet) {
            _notice = "Synced " + (journal["routineIds"] as Array).size().toString() +
                ((journal["routineIds"] as Array).size() == 1 ? " day" : " days") +
                (skipped > 0 ? ", " + skipped.toString() + " skipped" : "");
        }
        _quiet = false;
        _uploadRequested = true;
        WatchUi.requestUpdate();
        pumpAsyncWork();
    }

    // The routines of a journal in a retired phase are rewritten under the same ids by the new
    // sync (they were committed before the journal pointed past them), so only the unused ones are
    // dropped and the sync starts again from PHASE_FIRST.
    private function restartRoutineSync(journal as Dictionary) as Void {
        var automatic = _quiet;
        abandonJournal(journal);
        _journal = null;
        if (!freshJournal(automatic)) {
            _routineSyncRunning = false;
            WatchUi.requestUpdate();
            pumpAsyncWork();
            return;
        }
        advanceRoutineSync();
    }

    private function responseBody(data as Object?) as Dictionary? {
        if (!(data instanceof Dictionary)) {
            return null;
        }
        var body = data as Dictionary;
        if (body["data"] instanceof Dictionary) {
            body = body["data"] as Dictionary;
        }
        return body;
    }

    private function errorCodeFrom(data as Object?) as String? {
        var body = data instanceof Dictionary ? data as Dictionary : null;
        if (body != null && body["error"] instanceof Dictionary) {
            body = body["error"] as Dictionary;
        }
        return body != null && body["code"] instanceof String ? body["code"] as String : null;
    }

    private function syncRequestFailed(responseCode as Number, data as Object?) as Void {
        _journal = null;
        var transport = LiftosaurLogic.transportError(responseCode);
        _failLabel = LiftosaurLogic.codeLabel(responseCode);
        LiftosaurLogic.saveSyncProblem("Request failed: " + (_failLabel as String));
        _host.setErrorCode((responseCode == -402 || responseCode == -403) ?
            Err.ROUTINE_SYNC_RESPONSE_TOO_LARGE :
            ((responseCode == 401 || responseCode == 403) ? Err.LIFTOSAUR_UNAUTHORIZED :
                (transport != Err.NONE ? transport : Err.ROUTINE_SYNC_REQUEST_FAILED)));
        // Before the sync is marked stopped: a quiet one schedules no retry.
        if (transport != Err.NONE) {
            scheduleRetry();
        }
        _routineSyncRunning = false;
        quietFailure();
        WatchUi.requestUpdate();
        pumpAsyncWork();
    }

    // Short reason of the rejection being reported; saved by handleApiResponse.
    private var _problem as String? = null;

    // Response code of the last failed sync request ("HTTP 404" / "CIQ -400"); null when the
    // request was never sent. Read only while the error code is ROUTINE_SYNC_REQUEST_FAILED.
    private var _failLabel as String? = null;

    public function syncFailedNotice() as String {
        return LiftosaurLogic.syncFailedNotice(_failLabel);
    }

    private function reject(text as String) as Boolean {
        _problem = Model.fit(text, 60);
        return false;
    }

    // Step one of a reply: the next journal is only built here and committed later.
    private function stageJournal(journal as Dictionary, routine as Dictionary?) as Boolean {
        _pendingRoutine = routine;
        _pendingJournal = journal;
        _stage = routine == null ? STAGE_JOURNAL : STAGE_ROUTINE;
        return true;
    }

    // The first /workout/next: which program and week are current. Only its envelope is read
    // (the day itself is asked again as day 1, 2, ...), so the heavy walk is not done here.
    private function routineNextReceived(data as Object?) as Boolean {
        var coordinates = Catalog.dayCoordinates(data);
        var journal = syncJournal();
        if (coordinates == null) {
            var why = Model.liftosaurWorkoutProblem(data);
            return reject(why == null ? "/workout/next reply invalid" : why);
        }
        if (journal == null) {
            return reject("Sync journal unreadable");
        }
        if (!Model.sameString(journal["phase"], Liftosaur.PHASE_FIRST)) {
            return reject("Reply does not match the sync step");
        }
        if (!Model.validNonblankText((coordinates as Dictionary)["programName"], 64)) {
            return reject("Program name invalid");
        }
        var next = SessionLogic.copyDictionary(journal);
        next["phase"] = Liftosaur.PHASE_PROBE;
        next["programId"] = (coordinates as Dictionary)["programId"];
        next["programName"] = (coordinates as Dictionary)["programName"];
        next["nextWeek"] = (coordinates as Dictionary)["week"];
        next["nextDay"] = (coordinates as Dictionary)["dayInWeek"];
        next["index"] = 0;
        next["routineIds"] = [];
        next.remove("skipCount");
        next.remove("skipNote");
        return stageJournal(next, null);
    }

    // A day reply in PHASE_PROBE: day number index + 1 of the week /workout/next reported. The
    // day name comes from the reply itself; program, week and day must be the ones asked for.
    private function routineDayReceived(data as Object?) as Boolean {
        var journal = syncJournal();
        if (journal == null) {
            return reject("Sync journal unreadable");
        }
        var index = journal["index"] as Number;
        // A stray reply (journal not at the probe step) must not be taken for a day.
        if (!Model.sameString(journal["phase"], Liftosaur.PHASE_PROBE) || index > Model.MAX_TEMPLATES) {
            return reject("Day reply does not match the sync step");
        }
        var week = journal["nextWeek"] as Number;
        var tag = "W" + week.toString() + " D" + (index + 1).toString();
        var coordinates = Catalog.dayCoordinates(data);
        if (coordinates == null) {
            var why = Model.liftosaurWorkoutProblem(data);
            return reject(why == null ? tag + ": day reply invalid" : why);
        }
        if (!Model.sameString((coordinates as Dictionary)["programId"], journal["programId"])) {
            return reject(tag + ": program differs from API");
        }
        if ((coordinates as Dictionary)["week"] != week ||
            (coordinates as Dictionary)["dayInWeek"] != index + 1) {
            return reject(tag + ": API sent another week or day");
        }
        var next = SessionLogic.copyDictionary(journal);
        if (index >= Model.MAX_TEMPLATES) {
            // The ninth day exists: the first eight are synced, the rest is only noted.
            next["phase"] = Liftosaur.PHASE_PROBED;
            next["skipNote"] = "Week " + week.toString() + ": days " +
                (Model.MAX_TEMPLATES + 1).toString() + "+ not synced (max " +
                Model.MAX_TEMPLATES.toString() + ")";
            return stageJournal(next, null);
        }
        var hasExercises = (coordinates as Dictionary)["exercises"] != 0;
        next["index"] = index + 1;
        if (hasExercises && Catalog.checkReply(data)) {
            // The projection runs in the next step; the reply is kept until then.
            _pendingReply = data;
            _pendingTag = tag;
            _pendingJournal = next;
            _pendingRoutine = null;
            _stage = STAGE_PROJECT;
            return true;
        }
        if (hasExercises) {
            // A day with exercises NextSet cannot run is skipped: the other days still sync.
            // The reason of an unsupported day goes to Diagnostics.
            next["skipCount"] = (journal["skipCount"] instanceof Number ?
                journal["skipCount"] as Number : 0) + 1;
            next["skipNote"] = Catalog.lastProblem == null ? tag + ": not supported" :
                Catalog.lastProblem as String;
        }
        return stageJournal(next, null);
    }

    // 404 for the day after the last one of the week: the server answers day_not_found for a
    // week/day that is not in the program (lambda/utils/apiv1Workout.ts). A 404 whose body could
    // not be read counts the same; any other code (not_found: no program) is an error. Day 1 is
    // never the end: a week without a first day is an error.
    private function probeEnded(responseCode as Number, data as Object?) as Boolean {
        if (responseCode != 404) {
            return false;
        }
        var journal = syncJournal();
        if (journal == null || !Model.sameString(journal["phase"], Liftosaur.PHASE_PROBE) ||
            (journal["index"] as Number) < 1) {
            return false;
        }
        var code = errorCodeFrom(data);
        return code == null || Model.sameString(code, Liftosaur.ERR_DAY_NOT_FOUND);
    }

    private function findQueuedUpload(id as String) as Dictionary? {
        return _store.loadUpload(id);
    }

    private function advanceUploadQueue() as Void {
        if (!_uploadRequested || _requestInFlight || _routineSyncRunning) {
            return;
        }
        var ids = _store.loadUploadQueue();
        if (ids == null || _store.hasUnsupportedRecord() || _store.hasCorruptRecord()) {
            stopQueue();
            _host.setErrorCode(Err.UPLOAD_QUEUE_DAMAGED);
            WatchUi.requestUpdate();
            return;
        }
        var next = null;
        for (var i = 0; !_uploadHeld && i < ids.size() && next == null; i++) {
            if (!UploadLogic.containsString(_failedUploads, ids[i])) {
                next = ids[i];
            }
        }
        if (next == null) {
            // Nothing left to send: the webhook goes before the refresh (the app is often closed
            // right after a workout). Its reply comes back here.
            if (sendDueWebhook()) {
                return;
            }
            _uploadRequested = false;
            if (_refreshAfterUploads && !_syncHeld && !_host.workoutBusy() && liftosaurKey() != null) {
                _refreshAfterUploads = false;
                startRoutineSync(_launchRefresh);
                return;
            }
            if (ids.size() > 0) {
                showFailedUpload(ids[0] as String);
            } else if (_host.errorCode() == Err.WORKOUT_UPLOAD_FAILED ||
                _host.errorCode() == Err.WORKOUT_UPLOAD_BLOCKED) {
                _host.setErrorCode(Err.NONE);
            }
            showFailedWebhook();
            WatchUi.requestUpdate();
            return;
        }
        var id = next as String;
        var job = findQueuedUpload(id);
        if (job == null || _store.hasUnsupportedRecord() || _store.hasCorruptRecord()) {
            _uploadRequested = false;
            _host.setErrorCode(Err.UPLOAD_QUEUE_DAMAGED);
            WatchUi.requestUpdate();
            return;
        }
        if (Model.sameString(job["state"], Liftosaur.STATE_DONE)) {
            if (_store.removeUploadFromQueue(id)) {
                pumpAsyncWork();
            } else {
                _uploadRequested = false;
                _host.setErrorCode(Err.UPLOAD_QUEUE_DAMAGED);
                WatchUi.requestUpdate();
            }
            return;
        }
        if (Model.sameString(job["state"], Liftosaur.STATE_BLOCKED)) {
            var unblocked = SessionLogic.copyDictionary(job as Dictionary);
            unblocked["state"] = unblocked["setsBody"] instanceof Dictionary ?
            Liftosaur.STATE_SETS : Liftosaur.STATE_START;
            unblocked.remove("lastError");
            if (!_store.saveUploadChecked(unblocked)) {
                _uploadRequested = false;
                _host.setErrorCode(Err.UPLOAD_QUEUE_DAMAGED);
                return;
            }
            job = unblocked;
        }
        var key = liftosaurKey();
        if (key == null) {
            _host.setErrorCode(Err.LIFTOSAUR_KEY_REQUIRED);
            stopQueue();
            WatchUi.requestUpdate();
            return;
        }
        if (isUploadError(_host.errorCode())) {
            _host.setErrorCode(Err.NONE);
        }
        _notice = null;
        var state = job["state"] as String;
        _previewLiveOnly = false;
        if (Model.sameString(state, Liftosaur.STATE_START) && job["phoneDone"] == true) {
            // Finished on the phone: the record is there, the program's day does not matter.
            _previewProgram = null;
            checkHistory(id, job as Dictionary);
        } else if (Model.sameString(state, Liftosaur.STATE_START)) {
            // Non-mutating check first: never open a Liftosaur workout that cannot be filled.
            var routine = (job as Dictionary)["routine"] as Dictionary;
            var query = {"programId" => routine["programId"], "week" => routine["week"],
                "dayInWeek" => routine["dayInWeek"]};
            if (!makeApiRequest("/workout/next", Communications.HTTP_REQUEST_METHOD_GET,
                query, false, Liftosaur.REQ_UPLOAD_PREVIEW, id)) {
                _uploadRequested = false;
            }
        } else if (Model.sameString(state, Liftosaur.STATE_SETS)) {
            var body = job["setsBody"];
            if (!(body instanceof Dictionary)) {
                _uploadRequested = false;
                _host.setErrorCode(Err.UPLOAD_QUEUE_DAMAGED);
                return;
            }
            // Reacquire the server's current workout ids before resending the durable sets body.
            if (!makeApiRequest("/workout/start", Communications.HTTP_REQUEST_METHOD_POST,
                UploadLogic.startBody(job as Dictionary), true, Liftosaur.REQ_UPLOAD_RESUME_SETS, id)) {
                _uploadRequested = false;
            }
        } else if (Model.sameString(state, Liftosaur.STATE_FINISH)) {
            var body = UploadLogic.finishBody(job as Dictionary);
            if (!makeApiRequest("/workout/finish", Communications.HTTP_REQUEST_METHOD_POST,
                body, true, Liftosaur.REQ_UPLOAD_FINISH, id)) {
                _uploadRequested = false;
            }
        } else {
            _uploadRequested = false;
            _host.setErrorCode(Err.UPLOAD_QUEUE_DAMAGED);
        }
    }

    private function isUploadError(code as Number) as Boolean {
        return code == Err.WORKOUT_UPLOAD_FAILED || code == Err.WORKOUT_UPLOAD_BLOCKED ||
            code == Err.WORKOUT_UPLOAD_PROGRAM_ERROR || code == Err.WORKOUT_UPLOAD_MAPPING ||
            code == Err.WORKOUT_UPLOAD_RESPONSE_TOO_LARGE || code == Err.WORKOUT_UPLOAD_STOPPED_APP ||
            code == Err.WORKOUT_UPLOAD_SAME_DAY;
    }

    // Only failed jobs are left: the first one's error goes (back) on Home, unless something else
    // (a failed refresh, say) is being reported.
    private function showFailedUpload(id as String) as Void {
        if (_host.errorCode() != Err.NONE && _host.errorCode() != Err.WEBHOOK_FAILED &&
            !isUploadError(_host.errorCode())) {
            return;
        }
        var job = _store.peekUpload(id);
        if (job != null) {
            _host.setErrorCode(_uploadHeld ? Err.WORKOUT_UPLOAD_STOPPED_APP :
                LiftosaurLogic.uploadErrorCode(job as Dictionary));
        }
    }

    // True when this failure cannot have left a workout open in Liftosaur: the preview only reads,
    // and a start the server refused created nothing. Anything else (sets, finish, the resume
    // start, an unreadable start reply) may, and the next job would then be answered 409.
    private function noWorkoutOpen(purpose as String?, responseCode as Number) as Boolean {
        return Model.sameString(purpose, Liftosaur.REQ_UPLOAD_PREVIEW) ||
            (Model.sameString(purpose, Liftosaur.REQ_UPLOAD_START) &&
                responseCode >= 400 && responseCode <= 499);
    }

    // The queue stops for good (not for a retry): the webhook of a workout uploaded before is
    // not held back by it.
    private function stopQueue() as Void {
        _uploadRequested = false;
        sendDueWebhook();
    }

    // A final answer about this one job: it stays queued with its error, the others go on.
    private function continueAfterFailed(id as String) as Void {
        _failedUploads.add(id);
        WatchUi.requestUpdate();
        pumpAsyncWork();
    }

    private function markUploadBlocked(id as String, job as Dictionary,
                                       detail as String?) as Void {
        var blocked = SessionLogic.copyDictionary(job);
        blocked["state"] = Liftosaur.STATE_BLOCKED;
        blocked["lastError"] = detail == null ? Liftosaur.ERR_ALREADY_ACTIVE : detail;
        if (!_store.saveUploadChecked(blocked)) {
            _uploadRequested = false;
            _host.setErrorCode(Err.UPLOAD_QUEUE_DAMAGED);
            WatchUi.requestUpdate();
            return;
        }
        _host.setErrorCode(Err.WORKOUT_UPLOAD_BLOCKED);
        stopQueue();
        WatchUi.requestUpdate();
    }

    // Needs the user (program changed, day already in Liftosaur): stays queued but is not
    // "blocked" by an open workout.
    private function markUploadStuck(id as String, job as Dictionary, error as String,
                                     goOn as Boolean) as Void {
        var failed = SessionLogic.copyDictionary(job);
        failed["lastError"] = error;
        if (!_store.saveUploadChecked(failed)) {
            _uploadRequested = false;
            _host.setErrorCode(Err.UPLOAD_QUEUE_DAMAGED);
            WatchUi.requestUpdate();
            return;
        }
        _host.setErrorCode(LiftosaurLogic.uploadErrorCode(failed));
        if (goOn) {
            continueAfterFailed(id);
            return;
        }
        stopQueue();
        WatchUi.requestUpdate();
    }

    private function markUploadDone(id as String, job as Dictionary) as Void {
        var done = SessionLogic.copyDictionary(job);
        done["state"] = Liftosaur.STATE_DONE;
        done.remove("setsBody");
        done.remove("lastError");
        _store.markUploadStatus(id, Liftosaur.STATE_DONE);
        releaseUploadHold();
        _retryAttempt = 0;
        _hookTried = false;
        clearHookNotice();
        if (WebhookLogic.validUrl(Prefs.webhookUrl())) {
            _store.saveHook(Time.now().value(), 0);
        }
        if (!_store.saveUploadChecked(done) || !_store.removeUploadFromQueue(id)) {
            _uploadRequested = false;
            _host.setErrorCode(Err.UPLOAD_QUEUE_DAMAGED);
            WatchUi.requestUpdate();
            return;
        }
        live().uploadGone(id);
        _host.setErrorCode(Err.NONE);
        _notice = "Workout uploaded";
        noteMissed(job);
        if (job["linked"] == true) {
            _store.saveLiveCheck(id, UploadLogic.startOf(job));
        }
        WatchUi.requestUpdate();
        // Runs once no job is left to try.
        if (!_routineSyncRunning) {
            _refreshAfterUploads = true;
        }
        pumpAsyncWork();
    }

    // Exercises Liftosaur's plan no longer has were left out of this upload: say so.
    private function noteMissed(job as Dictionary) as Void {
        var missed = job["missed"];
        var some = missed instanceof Array && (missed as Array).size() > 0;
        _uploadNote = some ? LiftosaurLogic.missedNotice((missed as Array).size()) : null;
        LiftosaurLogic.saveUploadProblem(some ? LiftosaurLogic.missedDetail(missed as Array) : null);
    }

    // The preview fits. Starting a day that is already finished would add it a second time and
    // run its progression twice, so the history is asked first, unless the user said to add it.
    private function checkHistory(id as String, job as Dictionary) as Void {
        if (job["addAgain"] == true) {
            startOrCheckLive(id, job);
        } else if (!makeApiRequest("/history", Communications.HTTP_REQUEST_METHOD_GET,
            UploadLogic.historyQuery(job), false, Liftosaur.REQ_UPLOAD_HISTORY, id)) {
            _uploadRequested = false;
            WatchUi.requestUpdate();
        }
    }

    // Only a failure that is worth a retry holds the upload back: without a readable history it
    // goes on.
    private function historyReplied(id as String, job as Dictionary, responseCode as Number,
                                    data as Object?) as Void {
        if (LiftosaurLogic.transportError(responseCode) != Err.NONE) {
            uploadFailed(responseCode, data, id, job, true);
            return;
        }
        var ok = responseCode >= 200 && responseCode < 300;
        // A live workout with a record already: the phone finished it. Nothing is added, but it is
        // compared first, in steps of its own.
        var text = ok && job["linked"] == true ?
            LiveLogic.recordText(responseBody(data), UploadLogic.startOf(job)) : null;
        if (text != null) {
            _previewLiveOnly = false;
            _mapPurpose = Liftosaur.REQ_UPLOAD_HISTORY;
            _mapUploadId = id;
            _mapReply = text;
            scheduleAsyncWork();
        } else if (ok && UploadLogic.sameDayRecorded(job, _previewProgram, responseBody(data))) {
            _previewLiveOnly = false;
            markUploadStuck(id, job, Liftosaur.ERR_SAME_DAY, true);
        } else {
            startOrCheckLive(id, job);
        }
    }

    // When the program preview did not map (only phone-added exercises), confirm our live workout
    // is still open via /workout/current before /workout/start so a gone workout is never opened.
    private function startOrCheckLive(id as String, job as Dictionary) as Void {
        if (_previewLiveOnly) {
            if (!makeApiRequest("/workout/current", Communications.HTTP_REQUEST_METHOD_GET,
                null, false, Liftosaur.REQ_UPLOAD_CURRENT, id)) {
                _uploadRequested = false;
                WatchUi.requestUpdate();
            }
            return;
        }
        startWorkout(id, job);
    }

    // The watch's stored history is read in one callback, compared in the next.
    private function comparePhoneRecord() as Void {
        var id = _mapUploadId as String;
        if (!_mapLiveRead) {
            _mapLiveRead = true;
            _mapJob = _store.loadHistory(id);
            return;
        }
        var session = _mapJob;
        var text = _mapReply as String;
        _mapLiveRead = false;
        _mapJob = null;
        _mapPurpose = null;
        _mapUploadId = null;
        _mapReply = null;
        var missing = session == null ? [] : LiveLogic.missingSets(session as Dictionary, text);
        var job = _store.loadUpload(id);
        if (job == null) {
            _uploadRequested = false;
            _host.setErrorCode(Err.UPLOAD_QUEUE_DAMAGED);
            WatchUi.requestUpdate();
            return;
        }
        markUploadDone(id, job as Dictionary);
        // Looked at already.
        _store.clearLiveCheck(id);
        noteMissing(id, missing);
    }

    // Started on the phone while the watch had no connection: the same day is joined, anything
    // else blocks the upload. With _previewLiveOnly, confirms our live workout is still open.
    private function joinAtUpload() as Void {
        var id = _mapUploadId as String;
        var reply = _mapReply;
        var liveCheck = _previewLiveOnly;
        _previewLiveOnly = false;
        _mapPurpose = null;
        _mapUploadId = null;
        _mapReply = null;
        var job = _store.loadUpload(id);
        if (job == null || _store.hasUnsupportedRecord() || _store.hasCorruptRecord()) {
            _uploadRequested = false;
            _host.setErrorCode(Err.UPLOAD_QUEUE_DAMAGED);
            WatchUi.requestUpdate();
            return;
        }
        if (liveCheck) {
            var workout = reply == null ? null : UploadLogic.responseWorkout(reply);
            var openStart = workout == null ? null : Model.epochMillis((workout as Dictionary)["startTime"]);
            if (openStart != null && openStart == UploadLogic.startOf(job as Dictionary)) {
                startWorkout(id, job as Dictionary);
            } else if (openStart != null) {
                markUploadBlocked(id, job as Dictionary, Liftosaur.ERR_ALREADY_ACTIVE);
            } else {
                markUploadStuck(id, job as Dictionary, Liftosaur.ERR_PROGRAM_CHANGED, true);
            }
            return;
        }
        var start = reply == null ? null : UploadLogic.joinableStart(job as Dictionary, reply);
        if (start == null) {
            markUploadBlocked(id, job as Dictionary, Liftosaur.ERR_ALREADY_ACTIVE);
            return;
        }
        var joined = SessionLogic.copyDictionary(job as Dictionary);
        joined["joinedStart"] = start;
        // No finish notes: they would replace those typed on the phone.
        joined["live"] = true;
        joined.remove("lastError");
        if (!_store.saveUploadChecked(joined)) {
            _uploadRequested = false;
            _host.setErrorCode(Err.UPLOAD_QUEUE_DAMAGED);
            return;
        }
        startWorkout(id, joined);
    }

    private function startWorkout(id as String, job as Dictionary) as Void {
        if (!makeApiRequest("/workout/start", Communications.HTTP_REQUEST_METHOD_POST,
            UploadLogic.startBody(job), true, Liftosaur.REQ_UPLOAD_START, id)) {
            _uploadRequested = false;
            WatchUi.requestUpdate();
        }
    }

    private function postUploadSets(id as String, job as Dictionary) as Void {
        var body = job["setsBody"];
        // Everything was sent live: Liftosaur refuses an empty list.
        if (body instanceof Dictionary && (body["sets"] as Array).size() == 0) {
            var done = UploadLogic.setsDone(job);
            done.remove("lastError");
            if (!_store.saveUploadChecked(done)) {
                _uploadRequested = false;
                _host.setErrorCode(Err.UPLOAD_QUEUE_DAMAGED);
            }
            scheduleAsyncWork();
            return;
        }
        if (!(body instanceof Dictionary) ||
            !makeApiRequest("/workout/sets", Communications.HTTP_REQUEST_METHOD_POST,
                body as Dictionary, true, Liftosaur.REQ_UPLOAD_SETS, id)) {
            _uploadRequested = false;
            _host.setErrorCode(body instanceof Dictionary ? Err.WORKOUT_UPLOAD_FAILED :
                Err.UPLOAD_QUEUE_DAMAGED);
            WatchUi.requestUpdate();
        }
    }

    private function uploadFailed(responseCode as Number, data as Object?,
                                  uploadId as String?, job as Dictionary?,
                                  goOn as Boolean) as Void {
        var code = errorCodeFrom(data);
        if (code != null && Model.sameString(code, Liftosaur.ERR_ALREADY_ACTIVE) &&
            uploadId != null && job != null) {
            markUploadBlocked(uploadId as String, job as Dictionary, code as String);
            return;
        }
        var transport = LiftosaurLogic.transportError(responseCode);
        if (uploadId != null && job != null) {
            var failed = SessionLogic.copyDictionary(job as Dictionary);
            // A failure that will be retried keeps the response code, not the server's word for
            // it: uploadWaiting tells it from a stuck job by that.
            failed["lastError"] = transport == Err.NONE && code != null &&
                (code as String).length() <= 48 ? code as String : "http-" + responseCode.toString();
            if (!_store.saveUploadChecked(failed)) {
                _uploadRequested = false;
                _host.setErrorCode(Err.UPLOAD_QUEUE_DAMAGED);
                WatchUi.requestUpdate();
                return;
            }
        }
        _host.setErrorCode((responseCode == 401 || responseCode == 403) ? Err.LIFTOSAUR_UNAUTHORIZED :
            ((responseCode == -402 || responseCode == -403) ? Err.WORKOUT_UPLOAD_RESPONSE_TOO_LARGE :
                (responseCode == 422 && code != null && Model.sameString(code, Liftosaur.ERR_PROGRAM_ERROR) ?
                    Err.WORKOUT_UPLOAD_PROGRAM_ERROR :
                    (transport != Err.NONE ? transport : Err.WORKOUT_UPLOAD_FAILED))));
        if (transport != Err.NONE) {
            scheduleRetry();
        } else if (goOn && responseCode != 401 && responseCode != 403 && uploadId != null &&
            job != null) {
            continueAfterFailed(uploadId as String);
            return;
        }
        // The key, the link or the server (the others would fail the same way), or a workout that
        // may still be open in Liftosaur.
        if (transport != Err.NONE) {
            // The webhook waits for the retry.
            _uploadRequested = false;
        } else {
            stopQueue();
        }
        WatchUi.requestUpdate();
    }

    // Reply of the request with this number (from its RequestTicket).
    public function onApiReply(responseCode as Number,
                               data as Dictionary or String or PersistedContent.Iterator or Null,
                               number as Number) as Void {
        if (!_requestInFlight || number != _requestSeq) {
            return;
        }
        var purpose = _responsePurpose;
        var uploadId = _responseUploadId;
        endRequest();
        handleApiResponse(purpose, uploadId, responseCode, data);
    }

    // Shared response handler keeps callback behavior directly testable without making requests.
    public function handleApiResponse(purpose as String?, uploadId as String?,
                                      responseCode as Number,
                                      data as Dictionary or String or PersistedContent.Iterator or Null) as Void {
        // No storage write in this callback: it may fall into a quiet time.
        if (isLiveRequest(purpose)) {
            _requestInFlight = false;
            live().replied(purpose as String, responseCode, data);
            // Work that waited for the request slot goes on.
            if (_uploadRequested || _routineSyncRunning) {
                scheduleAsyncWork();
            }
            return;
        }
        Breadcrumb.enterForPurpose(purpose);
        handleApiResponseBody(purpose, uploadId, responseCode, data);
        Breadcrumb.leave();
    }

    private function handleApiResponseBody(purpose as String?, uploadId as String?,
                                           responseCode as Number,
                                           data as Dictionary or String or PersistedContent.Iterator or Null) as Void {
        _requestInFlight = false;
        if (purpose == null) {
            pumpAsyncWork();
            return;
        }
        var ok = responseCode >= 200 && responseCode < 300;
        if (Model.sameString(purpose, Liftosaur.REQ_WEBHOOK)) {
            webhookReplied(responseCode);
            pumpAsyncWork();
            return;
        }
        if (Model.sameString(purpose, Liftosaur.REQ_WEBHOOK_TEST)) {
            if (WebhookLogic.outcome(responseCode) == WebhookLogic.DONE) {
                LiftosaurLogic.saveHookProblem(null);
                clearHookNotice();
            }
            Navigator.replaceFeedback(WebhookLogic.testText(responseCode));
            pumpAsyncWork();
            return;
        }
        if (Model.sameString(purpose, Liftosaur.REQ_KEY_TEST)) {
            keyTestDone(responseCode, data);
            pumpAsyncWork();
            return;
        }
        if (isSyncRequest(purpose)) {
            if (_host.workoutBusy()) {
                pauseForWorkout();
                pumpAsyncWork();
                return;
            }
            if (!ok) {
                if (Model.sameString(purpose, Liftosaur.REQ_SYNC_DAY) && _stage == STAGE_NONE &&
                    probeEnded(responseCode, data)) {
                    // End of the week: only the pivot is left (persisted, so a relaunch resumes there).
                    var ended = SessionLogic.copyDictionary(syncJournal() as Dictionary);
                    ended["phase"] = Liftosaur.PHASE_PROBED;
                    stageJournal(ended, null);
                    scheduleAsyncWork();
                    return;
                }
                syncRequestFailed(responseCode, data);
                return;
            }
            if (_stage != STAGE_NONE) {
                // Defensive: finish an earlier reply's commits before taking this one.
                while (_stage != STAGE_NONE) {
                    runPendingStep();
                }
            } else if (!_routineSyncRunning) {
                _journal = null;
            }
            var parseStart = System.getTimer();
            var accepted = Model.sameString(purpose, Liftosaur.REQ_SYNC_NEXT) ?
                routineNextReceived(data) : routineDayReceived(data);
            _host.noteSyncMs(System.getTimer() - parseStart);
            if (!accepted) {
                _routineSyncRunning = false;
                _journal = null;
                if (_host.errorCode() != Err.ROUTINE_SYNC_SAVE_FAILED) {
                    _host.setErrorCode(Err.ROUTINE_SYNC_INVALID_RESPONSE);
                    LiftosaurLogic.saveSyncProblem(_problem == null ? "Reply rejected" : _problem);
                }
                _problem = null;
                quietFailure();
                WatchUi.requestUpdate();
                pumpAsyncWork();
                return;
            }
            // The last day's continuation (pivot) is heavy: run it in its own callback.
            scheduleAsyncWork();
            return;
        }
        // A reply too large or too big for memory (-402 / -403) to a sets or finish write: Liftosaur
        // had applied it (only a processed write answers with a workout), and both writes are
        // idempotent, so the step counts as done. For start (set ids come from its reply) it is an
        // error of its own, see uploadFailed.
        if ((responseCode == -402 || responseCode == -403) &&
            (Model.sameString(purpose, Liftosaur.REQ_UPLOAD_SETS) ||
             Model.sameString(purpose, Liftosaur.REQ_UPLOAD_FINISH))) {
            ok = true;
        }
        // A reply nobody could read (-400, or a cut-off 200 where the body is needed) counts as
        // no reply: the writes are idempotent, so it is retried like a timeout.
        var needsBody = Model.sameString(purpose, Liftosaur.REQ_UPLOAD_PREVIEW) ||
            Model.sameString(purpose, Liftosaur.REQ_UPLOAD_START) ||
            Model.sameString(purpose, Liftosaur.REQ_UPLOAD_CURRENT) ||
            Model.sameString(purpose, Liftosaur.REQ_UPLOAD_RESUME_SETS);
        if ((ok && data == null && needsBody) || (responseCode == -400 && (needsBody ||
            Model.sameString(purpose, Liftosaur.REQ_UPLOAD_SETS) ||
            Model.sameString(purpose, Liftosaur.REQ_UPLOAD_FINISH)))) {
            responseCode = -300;
            ok = false;
        }
        if (ok && uploadId != null && (Model.sameString(purpose, Liftosaur.REQ_UPLOAD_PREVIEW) ||
            Model.sameString(purpose, Liftosaur.REQ_UPLOAD_START) ||
            Model.sameString(purpose, Liftosaur.REQ_UPLOAD_RESUME_SETS) ||
            Model.sameString(purpose, Liftosaur.REQ_UPLOAD_CURRENT) ||
            Model.sameString(purpose, Liftosaur.REQ_UPLOAD_SETS))) {
            // Checking the reply and mapping the job onto it are too much for one callback. The
            // sets reply is not read, but as large (every set with its values): the job is saved
            // once it is gone, both together do not fit the 512 KB of an fr255.
            _mapPurpose = purpose;
            _mapUploadId = uploadId;
            var validReply = Model.sameString(purpose, Liftosaur.REQ_UPLOAD_PREVIEW) ?
                Model.validLiftosaurWorkout(data) : Model.validLiveWorkout(data);
            _mapReply = !Model.sameString(purpose, Liftosaur.REQ_UPLOAD_SETS) &&
                validReply ? data : null;
            if (_mapReply != null) {
                Catalog.stripWorkout(_mapReply);
            }
            scheduleAsyncWork();
            return;
        }
        var job = uploadId == null ? null : _store.loadUpload(uploadId as String);
        if (job == null || _store.hasUnsupportedRecord() || _store.hasCorruptRecord()) {
            _uploadRequested = false;
            _host.setErrorCode(Err.UPLOAD_QUEUE_DAMAGED);
            WatchUi.requestUpdate();
            return;
        }
        if (Model.sameString(purpose, Liftosaur.REQ_UPLOAD_HISTORY)) {
            historyReplied(uploadId as String, job as Dictionary, responseCode, data);
            return;
        }
        // No answer about the open workout: as without the question.
        if (Model.sameString(purpose, Liftosaur.REQ_UPLOAD_CURRENT) && !ok &&
            responseCode != 401 && responseCode != 403 &&
            LiftosaurLogic.transportError(responseCode) == Err.NONE) {
            if (_previewLiveOnly) {
                _previewLiveOnly = false;
                markUploadStuck(uploadId as String, job as Dictionary, Liftosaur.ERR_PROGRAM_CHANGED, true);
            } else {
                markUploadBlocked(uploadId as String, job as Dictionary, Liftosaur.ERR_ALREADY_ACTIVE);
            }
            return;
        }
        if ((Model.sameString(purpose, Liftosaur.REQ_UPLOAD_START) ||
             Model.sameString(purpose, Liftosaur.REQ_UPLOAD_RESUME_SETS)) && responseCode == 409) {
            var code = errorCodeFrom(data);
            if (code != null && Model.sameString(code, Liftosaur.ERR_START_TIME_TAKEN)) {
                markUploadDone(uploadId as String, job as Dictionary);
                return;
            }
            if (code != null && Model.sameString(code, Liftosaur.ERR_ALREADY_ACTIVE)) {
                // /workout/start with our program, week, day and startTime is answered with the
                // live workout (200) when it is ours (lambda/utils/apiv1Workout.ts), so a 409 here
                // is a different workout in progress: the upload waits (blocked). A live one may be
                // the same day started on the phone: that is asked first.
                if (Model.sameString(purpose, Liftosaur.REQ_UPLOAD_START) && job["linked"] == true &&
                    job["joinedStart"] == null) {
                    if (!makeApiRequest("/workout/current", Communications.HTTP_REQUEST_METHOD_GET,
                        null, false, Liftosaur.REQ_UPLOAD_CURRENT, uploadId)) {
                        _uploadRequested = false;
                        WatchUi.requestUpdate();
                    }
                    return;
                }
                markUploadBlocked(uploadId as String, job as Dictionary, code as String);
                return;
            }
        }
        if (!ok) {
            uploadFailed(responseCode, data, uploadId,
                job instanceof Dictionary ? job as Dictionary : null,
                noWorkoutOpen(purpose, responseCode));
            return;
        }
        if (Model.sameString(purpose, Liftosaur.REQ_UPLOAD_FINISH)) {
            markUploadDone(uploadId as String, job as Dictionary);
            return;
        }
        _host.setErrorCode(Err.NONE);
        WatchUi.requestUpdate();
        pumpAsyncWork();
    }

    // The staged half of a preview, start or sets reply. A preview or start reply was checked in
    // the web callback (null: rejected), and the job is validated by its load.
    private function mapUploadReply() as Void {
        var purpose = _mapPurpose;
        if (Model.sameString(purpose, Liftosaur.REQ_UPLOAD_HISTORY)) {
            comparePhoneRecord();
            return;
        }
        if (Model.sameString(purpose, Liftosaur.REQ_UPLOAD_CURRENT)) {
            joinAtUpload();
            return;
        }
        var id = _mapUploadId as String;
        var reply = _mapReply;
        var preview = Model.sameString(purpose, Liftosaur.REQ_UPLOAD_PREVIEW);
        // With a live record each part of this is a callback of its own: together they are too
        // much for one (scripts/watchdog.sh).
        if (!preview && !_mapLiveRead && !Model.sameString(purpose, Liftosaur.REQ_UPLOAD_SETS)) {
            _mapLiveRead = true;
            _mapLive = _store.loadLive(id);
            if (_mapLive != null) {
                return;
            }
        }
        var record = _mapLive;
        var job = _mapJob != null ? _mapJob : _store.loadUpload(id);
        var damaged = job == null || _store.hasUnsupportedRecord() || _store.hasCorruptRecord();
        var result = _mapResult;
        if (record != null && !damaged && result == null) {
            if (_mapJob == null) {
                _mapJob = job;
                return;
            }
            result = reply == null ? null : UploadLogic.mapLive(job as Dictionary, reply, record);
            if (result != null) {
                _mapResult = result;
                _mapReply = null;
                return;
            }
        }
        _mapLive = null;
        _mapLiveRead = false;
        _mapJob = null;
        _mapResult = null;
        _mapPurpose = null;
        _mapUploadId = null;
        _mapReply = null;
        if (damaged) {
            _uploadRequested = false;
            _host.setErrorCode(Err.UPLOAD_QUEUE_DAMAGED);
            WatchUi.requestUpdate();
            return;
        }
        if (Model.sameString(purpose, Liftosaur.REQ_UPLOAD_SETS)) {
            var done = UploadLogic.setsDone(job as Dictionary);
            done.remove("lastError");
            if (!_store.saveUploadChecked(done)) {
                _uploadRequested = false;
                _host.setErrorCode(Err.UPLOAD_QUEUE_DAMAGED);
                return;
            }
            _host.setErrorCode(Err.NONE);
            WatchUi.requestUpdate();
            pumpAsyncWork();
            return;
        }
        var mapped = record != null ? result : (reply == null ? null :
            UploadLogic.mapChecked(job as Dictionary, reply, !preview));
        var workout = reply == null ? null : UploadLogic.responseWorkout(reply);
        var routine = (job as Dictionary)["routine"] as Dictionary;
        // A live workout can end with only phone-added exercises absent from the program preview;
        // the real mapping runs against the open workout's ids after /workout/start.
        var livePreview = preview && mapped == null && (job as Dictionary)["live"] == true &&
            workout != null && UploadLogic.sameProgramDay(workout as Dictionary,
                routine["programId"], routine["name"], routine["week"], routine["dayInWeek"]);
        record = null;
        _previewProgram = preview && (mapped != null || livePreview) && workout != null ?
            (workout as Dictionary)["programName"] : null;
        if (preview) {
            _previewLiveOnly = livePreview;
        }
        reply = null;
        if (mapped == null && !livePreview) {
            // After a start that succeeded Liftosaur has this workout open: the queue stops.
            markUploadStuck(id, job as Dictionary, Liftosaur.ERR_PROGRAM_CHANGED, preview);
            return;
        }
        if (preview) {
            checkHistory(id, job as Dictionary);
            return;
        }
        var started = mapped as Dictionary;
        if (Model.sameString(purpose, Liftosaur.REQ_UPLOAD_RESUME_SETS)) {
            started = SessionLogic.copyDictionary(started);
            started["state"] = Liftosaur.STATE_SETS;
            started["setsBody"] = (job as Dictionary)["setsBody"];
        }
        started.remove("lastError");
        if (!_store.saveUploadChecked(started)) {
            _uploadRequested = false;
            _host.setErrorCode(Err.UPLOAD_QUEUE_DAMAGED);
            return;
        }
        if (Model.sameString(started["state"], Liftosaur.STATE_SETS)) {
            postUploadSets(id, started);
            return;
        }
        _host.setErrorCode(Err.NONE);
        pumpAsyncWork();
    }

    // Queues the job UploadLogic.makeJob made of a finished workout (making it is a callback of
    // its own). Idempotent: the same session id reuses a saved job.
    public function enqueueFinalJob(made as Dictionary?) as Boolean {
        if (made == null) {
            return true; // Not a Liftosaur routine day, or no completed mapped sets.
        }
        var id = (made as Dictionary)["sessionId"] as String;
        var existing = _store.loadUpload(id);
        if (_store.hasUnsupportedRecord() || _store.hasCorruptRecord()) {
            _host.setErrorCode(Err.UPLOAD_QUEUE_DAMAGED);
            return false;
        }
        var job = existing == null ? made as Dictionary : existing as Dictionary;
        var ids = _store.loadUploadQueue();
        if (ids == null) {
            if (_store.hasUnsupportedRecord()) {
                // Written by a newer app: leave it alone; the workout stays in local history only.
                _host.setErrorCode(Err.UPLOAD_QUEUE_DAMAGED);
                return true;
            }
            // Corrupt manifest: reset it so finishing never depends on it.
            _store.clearUploadQueue(false);
            ids = [];
        } else if (_store.hasUnsupportedRecord() || _store.hasCorruptRecord()) {
            _host.setErrorCode(Err.UPLOAD_QUEUE_DAMAGED);
            return false;
        }
        if (UploadLogic.containsString(ids as Array, id)) {
            return true;
        }
        if (ids.size() >= QueueLimits.MAX_PENDING_UPLOADS) {
            _host.setErrorCode(Err.UPLOAD_QUEUE_FULL);
            return false;
        }
        var nextIds = UploadLogic.enqueue(ids, job as Dictionary);
        if (nextIds == null) {
            _host.setErrorCode(Err.UPLOAD_QUEUE_FULL);
            return false;
        }
        // The job is durable before the queue manifest can reference it. If the manifest write
        // fails, finalization remains active and the same session id reuses the saved job.
        if (existing == null && !_store.saveUploadChecked(job as Dictionary)) {
            _host.setErrorCode(Err.UPLOAD_QUEUE_DAMAGED);
            return false;
        }
        if (!_store.saveUploadQueue(nextIds as Array)) {
            _host.setErrorCode(Err.UPLOAD_QUEUE_DAMAGED);
            return false;
        }
        return true;
    }
}
