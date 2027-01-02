import Toybox.Application;
import Toybox.Communications;
import Toybox.Lang;
import Toybox.System;
import Toybox.Time;

// Runs the live workout (docs/ARCHITECTURE.md, Live workout): it opens the workout in Liftosaur,
// sends the sets that differ and discards. Owned by LiftosaurSync, which lends it the request slot
// and the timer. Every step, storage writes included, runs from that timer when LiveLogic allows;
// a reply callback and a key press only note what happened. Nothing it does shows to the lifter.
class LiveLink {
    private var _sync as LiftosaurSync;
    private var _store as Store;
    private var _host as SessionController;
    // The running workout's record (null: no link) and whether it is in the store yet.
    private var _record as Dictionary? = null;
    private var _stored as Boolean = false;
    // A discarded workout Liftosaur does not know about yet.
    private var _discard as Dictionary? = null;
    // 0: the preview check is next, 1: the look at the history, 2: /workout/start.
    private var _phase as Number = 0;
    private var _programName as Object? = null;
    // The reply waiting for the timer.
    private var _purpose as String? = null;
    private var _code as Number = 0;
    private var _error as String? = null;
    private var _data as Object? = null;
    private var _checked as Boolean = false;
    // Sets found to send (the next step builds the body), those sent and their texts, those that
    // go one by one after a refused batch, those refused, and those with an open question.
    private var _keys as Array? = null;
    private var _sent as Dictionary? = null;
    private var _single as Array = [] as Array;
    private var _refused as Array = [] as Array;
    private var _held as Array = [] as Array;
    // System.getTimer values: a commit ends the retry wait, not the wait for another workout.
    private var _retryAt as Number? = null;
    private var _waitUntil as Number? = null;
    private var _failures as Number = 0;
    private var _committedAt as Number? = null;
    private var _alertAt as Number? = null;
    // Diagnostics: reply times of this run and the lowest free memory before a request.
    private var _sentAt as Number = 0;
    private var _replies as Number = 0;
    private var _totalMs as Number = 0;
    private var _maxMs as Number = 0;
    private var _minFree as Number? = null;
    // Setting "Send and receive" only: the reply being taken over, the looks at the open workout
    // and the sets a write left values out of.
    private var _receive as LiveReceive? = null;
    private var _omitted as Array? = null;
    private var _lookSoon as Boolean = false;
    private var _lookedAt as Number? = null;
    private var _looks as Number = 0;
    private var _restSeen as Object? = null;
    // A reply did not fit: no more looks (kept in the record by the timer).
    private var _noRoom as Boolean = false;
    // The phone's end is shown but not stored yet: no write near the vibration.
    private var _unsaved as Boolean = false;
    // The last launch's live workout to look at again ([id, start time]), and that look's steps.
    private var _launched as Boolean = false;
    private var _check as Array? = null;
    private var _checkText as String? = null;
    private var _checkSession as Dictionary? = null;

    const AGAIN_MS = 150;
    // While a rest is on screen, at most so many looks in a row without a change; one more when
    // the Overview opens or the app comes back, if the last reply is older.
    const LOOK_MS = 20000;
    const LOOK_SOON_MS = 10000;
    const MAX_LOOKS = 6;
    const OTHER_WORKOUT_MS = 300000;
    const MAX_REFUSED = 3;
    // Sets per request: building the body of more does not fit one callback (scripts/watchdog.sh).
    const MAX_BATCH = 30;
    const DIAG_KEY = "diag.live";

    public function initialize(sync as LiftosaurSync, store as Store, host as SessionController) {
        _sync = sync;
        _store = store;
        _host = host;
    }

    // ---- Hooks ----

    // The setting and the key are read here only; nothing is stored yet.
    public function started(session as Dictionary) as Void {
        reset();
        var mode = Prefs.liveSync();
        if (mode == 0 || !_sync.hasKey() || !Model.validProgramId(session["programId"])) {
            return;
        }
        _record = {"id" => session["id"], "state" => Liftosaur.LIVE_WAITING,
            "startTime" => (session["startedAt"] as Number).toLong() * 1000, "reason" => null,
            "entries" => {}, "sets" => {}};
        if (mode == 2) {
            (_record as Dictionary)["receive"] = true;
        }
        committed();
    }

    // At launch: a pending discard and the running workout's record go on.
    public function resume() as Void {
        if (!_launched) {
            _launched = true;
            _check = Prefs.liveSync() != 0 ? _store.loadLiveCheck() : null;
        }
        var stored = _store.loadAnyLive();
        if (stored != null && Model.sameString(stored["state"], Liftosaur.LIVE_DISCARD)) {
            _discard = stored;
        } else if (stored != null && _record == null && _host.isWorkoutRunning() &&
            Model.sameString((_host.session() as Dictionary)["id"], stored["id"])) {
            _record = stored;
            _stored = true;
            _committedAt = System.getTimer();
            // An opening workout may exist in Liftosaur: the same start is sent again.
            _phase = Model.sameString(stored["state"], Liftosaur.LIVE_OPENING) ? 2 : 0;
            // Session and record are two writes: the rows follow the sets' ids.
            if (stored["receive"] == true) {
                rekey(_host.session() as Dictionary);
                _lookSoon = true;
            }
        }
        idle();
    }

    // The app stopped in a live step: this workout goes on without the link.
    public function hold() as Void {
        if (!_host.isWorkoutRunning()) {
            return;
        }
        var stored = _store.loadLive((_host.session() as Dictionary)["id"] as String);
        if (stored != null) {
            _record = stored;
            _stored = true;
            off("stopped the app");
        }
    }

    // A set was saved. Only times change here.
    public function committed() as Void {
        if (!active()) {
            return;
        }
        _committedAt = System.getTimer();
        _retryAt = null;
        _sync.liveAt((_committedAt as Number) + LiveLogic.AFTER_COMMIT_MS);
    }

    // A vibration of the tick, in memory only.
    public function alerted() as Void {
        _alertAt = System.getTimer();
    }

    public function holdSet(key as String) as Void {
        _held = [key];
    }

    public function releaseSets() as Void {
        _held = [];
        if (active()) {
            _sync.liveAt(System.getTimer() + LiveLogic.AFTER_COMMIT_MS);
        }
    }

    // The Overview opened or the app came back.
    public function lookSoon() as Void {
        if (looking()) {
            _lookSoon = true;
            _sync.liveAt(System.getTimer() + AGAIN_MS);
        }
    }

    // The request is given up for something that cannot wait (Save, Discard, a user action). Sets
    // it carried may have arrived.
    public function abandon() as Void {
        if (_sync.liveRequestOpen()) {
            _sync.closeLive();
            if (_sent != null) {
                settle(unknownTexts());
            }
        }
    }

    // Save or Discard was pressed: a reply not handled yet counts now.
    public function finishing() as Void {
        abandon();
        if (Model.sameString(_purpose, Liftosaur.REQ_LIVE_SETS)) {
            settle(accepted(_code) ? _sent as Dictionary :
                (mayHaveArrived(_code) ? unknownTexts() : {}));
        }
        clearReply();
        _keys = null;
        stopping();
    }

    // The app closes: what a reply has committed gets its record and laps, the rest is dropped.
    public function stopping() as Void {
        if (_receive != null && _record != null) {
            var record = (_receive as LiveReceive).finish(_record as Dictionary);
            if (record != _record) {
                _record = record;
                _store.saveLive(record);
            }
        }
    }

    // Before the upload job is made: marks the deleted sets. Returns the record, null when the
    // setting was off. One not stored yet (an older workout's is still there) has no set ids.
    public function saving(session as Dictionary) as Dictionary? {
        var id = session["id"] as String;
        var fresh = _record != null && !_stored && Model.sameString((_record as Dictionary)["id"], id);
        var record = fresh ? _record : recordOf(id);
        if (record == null) {
            return null;
        }
        if (!fresh) {
            saveDiag(record);
            if (Model.sameString(record["state"], Liftosaur.LIVE_ENDED)) {
                // The phone closed that workout: its set ids are of no use to the upload.
                _store.clearLive();
                record = SessionLogic.copyDictionary(record);
                record["entries"] = {};
                record["sets"] = {};
            } else {
                record = LiveLogic.markDeleted(session,
                    LiveLogic.closeOmitted(LiveLogic.rekey(session, record)));
                _store.saveLive(record);
            }
        }
        reset();
        return record;
    }

    // The workout was discarded on the watch.
    public function discarded(sessionId as String) as Void {
        var record = recordOf(sessionId);
        if (record == null) {
            return;
        }
        saveDiag(record);
        var state = record["state"];
        if (Model.sameString(state, Liftosaur.LIVE_OPENING) || Model.sameString(state, Liftosaur.LIVE_OPEN) ||
            Model.sameString(state, Liftosaur.LIVE_JOINED) || Model.sameString(state, Liftosaur.LIVE_DISCARD)) {
            var next = SessionLogic.copyDictionary(record);
            next["state"] = Liftosaur.LIVE_DISCARD;
            _store.saveLive(next);
            _discard = next;
        } else {
            _store.clearLive();
        }
        reset();
    }

    // The upload of this workout is over (done or skipped; null: the queue was cleared).
    public function uploadGone(sessionId as String?) as Void {
        var stored = _store.loadAnyLive();
        if (stored == null || Model.sameString(stored["state"], Liftosaur.LIVE_DISCARD) ||
            (sessionId != null && !Model.sameString(stored["id"], sessionId)) ||
            (sessionId == null && _record != null && Model.sameString(stored["id"], _record["id"]))) {
            return;
        }
        _store.clearLive();
    }

    // Nothing else is going on: the timer looks whether there is something to do.
    public function idle() as Void {
        if ((_discard != null || active() || (_check != null && !_host.isWorkoutRunning())) &&
            !_sync.liveScheduled()) {
            var now = System.getTimer();
            _sync.liveAt(later(later(now + AGAIN_MS, _retryAt), _waitUntil));
        }
    }

    // From the queue's turn: true while a discard goes first, on its way or waiting a moment for
    // its time. After a failure the queue goes on.
    public function discardFirst() as Boolean {
        if (_discard == null || (!sendDiscard(System.getTimer()) &&
                (_discard == null || (_retryAt != null && (_retryAt as Number) - System.getTimer() > 0)))) {
            return false;
        }
        idle();
        return true;
    }

    private function sendDiscard(now as Number) as Boolean {
        if (_discard == null || _purpose != null || quiet(now) > 0 ||
            (_retryAt != null && (_retryAt as Number) - now > 0)) {
            return false;
        }
        return send(Liftosaur.REQ_LIVE_DISCARD, Communications.HTTP_REQUEST_METHOD_DELETE,
            "/workout/current", {"startTime" => (_discard as Dictionary)["startTime"]}, true, now);
    }

    // The web callback: kept for the timer. The reply to sent sets is read for its error only.
    public function replied(purpose as String, responseCode as Number, data as Object?) as Void {
        // Before anything is allocated: a reply with the whole workout has to leave room.
        var free = System.getSystemStats().freeMemory;
        var whole = purpose.equals(Liftosaur.REQ_LIVE_SETS) || purpose.equals(Liftosaur.REQ_LIVE_LOOK) ||
            purpose.equals(Liftosaur.REQ_LIVE_CURRENT) || purpose.equals(Liftosaur.REQ_LIVE_START) ||
            purpose.equals(Liftosaur.REQ_LIVE_PREVIEW);
        if (whole && !LiveLogic.replyUsable(free, responseCode)) {
            data = null;
            var receives = _record != null && (_record as Dictionary)["receive"] == true;
            _noRoom = _noRoom || receives;
            // A write is confirmed by its code alone, anything else was not received.
            if (!purpose.equals(Liftosaur.REQ_LIVE_SETS) && responseCode >= 200 && responseCode < 300) {
                responseCode = -403;
            }
        }
        var took = System.getTimer() - _sentAt;
        _replies++;
        _totalMs += took;
        _maxMs = took > _maxMs ? took : _maxMs;
        var reads = !purpose.equals(Liftosaur.REQ_LIVE_SETS) && !purpose.equals(Liftosaur.REQ_LIVE_DISCARD);
        var ok = responseCode >= 200 && responseCode < 300;
        var body = data instanceof Dictionary ? data as Dictionary : null;
        if (body != null && body["error"] instanceof Dictionary) {
            body = body["error"] as Dictionary;
        }
        _purpose = purpose;
        _code = reads && ok && data == null ? -400 : responseCode;
        _error = !ok && body != null && body["code"] instanceof String ? body["code"] as String : null;
        // The reply to sent sets is read with setting "Send and receive" only.
        _data = ok && (reads || (responseCode == 200 && looking())) &&
            !purpose.equals(Liftosaur.REQ_LIVE_DISCARD) ? data : null;
        if (ok && whole) {
            _lookedAt = System.getTimer();
        }
        _checked = false;
        _sync.liveAt(System.getTimer());
    }

    // ---- The timer's step ----

    public function run(now as Number) as Void {
        var checks = Model.sameString(_purpose, Liftosaur.REQ_LIVE_VERIFY) ||
            (_discard == null && !active() && _check != null && !_host.isWorkoutRunning());
        if (!checks && _discard == null && !active()) {
            return;
        }
        if (_purpose == null && _receive != null && (_receive as LiveReceive).busy() && active()) {
            receiveStep(now);
            return;
        }
        var wait = quiet(now);
        wait = _purpose == null && _retryAt != null && (_retryAt as Number) - now > wait ?
            (_retryAt as Number) - now : wait;
        wait = _purpose == null && _waitUntil != null && (_waitUntil as Number) - now > wait ?
            (_waitUntil as Number) - now : wait;
        if (wait > 0) {
            _sync.liveAt(now + wait);
            return;
        }
        if (checks) {
            checkStep(now);
            return;
        }
        if (_purpose != null) {
            handleReply(now);
            return;
        }
        if (_discard != null) {
            if (_sync.liveTurn(null)) {
                sendDiscard(now);
            }
            return;
        }
        var record = _record as Dictionary;
        if (Model.sameString(record["state"], Liftosaur.LIVE_ENDED)) {
            endedStep(now);
            return;
        }
        if (!_sync.liveTurn(record["id"] as String)) {
            return;
        }
        if (!_stored) {
            var other = _store.loadAnyLive();
            if (other != null && !Model.sameString(other["id"], record["id"]) &&
                _sync.uploadQueued(other["id"] as String)) {
                return;
            }
            _store.saveLive(record);
            _stored = true;
        }
        var state = record["state"] as String;
        if (state.equals(Liftosaur.LIVE_WAITING) || state.equals(Liftosaur.LIVE_OPENING)) {
            open(now);
        } else {
            sendSets(now);
        }
    }

    // The phone finished or deleted the workout: one look at the history tells which, then the
    // finish choice opens once.
    private function endedStep(now as Number) as Void {
        var record = _record as Dictionary;
        if (record["reason"] == null) {
            if (!_sync.liveTurn(record["id"] as String)) {
                return;
            }
            if (!send(Liftosaur.REQ_LIVE_ENDED, Communications.HTTP_REQUEST_METHOD_GET, "/history",
                    startQuery(record["startTime"] as Long), false, now) &&
                Model.sameString((_record as Dictionary)["state"], Liftosaur.LIVE_ENDED)) {
                // Without proof it was not deleted.
                _retryAt = null;
                ended(now, Liftosaur.LIVE_PHONE_FINISHED);
            }
        } else if (record["asked"] == true) {
            _unsaved = false;
            _store.saveLive(record);
        } else if (_sync.showPhoneEnded(Model.sameString(record["reason"], Liftosaur.LIVE_PHONE_DELETED))) {
            var next = SessionLogic.copyDictionary(record);
            next["asked"] = true;
            _record = next;
            _unsaved = true;
            _alertAt = System.getTimer();
            _sync.liveAt(now + AGAIN_MS);
        } else {
            // Another screen is open.
            _sync.liveAt(now + 1000);
        }
    }

    private function ended(now as Number, reason as String?) as Void {
        setState(Liftosaur.LIVE_ENDED, reason);
        _retryAt = null;
        _waitUntil = null;
        // With the reason known a vibration follows: no request or write just before it.
        _sync.liveAt(now + (reason == null ? AGAIN_MS : LiveLogic.AFTER_COMMIT_MS));
    }

    // The one record that can have this start time: records start before the cursor.
    private function startQuery(startTime as Long) as Dictionary {
        return {"limit" => 1, "cursor" => (startTime + 1).toString()};
    }

    // Check after the finish: the request, the reply, the watch's history, the comparison.
    private function checkStep(now as Number) as Void {
        var check = _check as Array;
        var id = check[0] as String;
        if (Model.sameString(_purpose, Liftosaur.REQ_LIVE_VERIFY)) {
            var code = _code;
            var data = _data;
            clearReply();
            if (LiftosaurLogic.transportError(code) != Err.NONE || code == 401 || code == 403) {
                // The next launch asks again.
                _check = null;
                return;
            }
            _store.clearLiveCheck(id);
            _checkText = LiveLogic.recordText(data, check[1] as Long);
            if (_checkText == null) {
                _check = null;
            } else {
                _sync.liveAt(now + AGAIN_MS);
            }
        } else if (_checkText == null) {
            if (_sync.liveTurn(id) && _sync.liveSend(Liftosaur.REQ_LIVE_VERIFY,
                    Communications.HTTP_REQUEST_METHOD_GET, "/history", startQuery(check[1] as Long),
                    false) != _sync.LIVE_SENT) {
                _check = null;
            }
        } else if (_checkSession == null) {
            _checkSession = _store.loadHistory(id);
            if (_checkSession == null) {
                _check = null;
                _checkText = null;
            } else {
                _sync.liveAt(now + AGAIN_MS);
            }
        } else {
            _sync.noteMissing(id, LiveLogic.missingSets(_checkSession as Dictionary, _checkText as String));
            _check = null;
            _checkText = null;
            _checkSession = null;
        }
    }

    // Whether the running workout still has something to tell Liftosaur or the lifter.
    private function active() as Boolean {
        if (_record == null || !_host.isWorkoutRunning()) {
            return false;
        }
        var state = (_record as Dictionary)["state"] as String;
        if (state.equals(Liftosaur.LIVE_ENDED)) {
            return _unsaved || (_record as Dictionary)["asked"] != true;
        }
        return !state.equals(Liftosaur.LIVE_OFF);
    }

    private function quiet(now as Number) as Number {
        return LiveLogic.quietWaitMs(_host.session(), Time.now().value(),
            _committedAt == null ? null : now - (_committedAt as Number),
            _alertAt == null ? null : now - (_alertAt as Number));
    }

    private function later(time as Number, other as Number?) as Number {
        return other != null && (other as Number) - time > 0 ? other as Number : time;
    }

    private function reset() as Void {
        _record = null;
        _stored = false;
        _phase = 0;
        _programName = null;
        clearReply();
        _keys = null;
        _sent = null;
        _single = [];
        _refused = [];
        _held = [];
        _retryAt = null;
        _waitUntil = null;
        _failures = 0;
        _unsaved = false;
        _receive = null;
        _omitted = null;
        _lookSoon = false;
        _lookedAt = null;
        _looks = 0;
        _restSeen = null;
        _noRoom = false;
    }

    private function clearReply() as Void {
        _purpose = null;
        _error = null;
        _data = null;
        _checked = false;
    }

    private function send(purpose as String, method as Communications.HttpRequestMethod, path as String,
                          params as Dictionary?, write as Boolean, now as Number) as Boolean {
        var free = System.getSystemStats().freeMemory;
        _minFree = _minFree == null || free < (_minFree as Number) ? free : _minFree;
        var result = _sync.liveSend(purpose, method, path, params, write);
        if (result == _sync.LIVE_SENT) {
            _sentAt = System.getTimer();
            return true;
        }
        if (result == _sync.LIVE_NO_KEY) {
            if (_discard != null) {
                dropDiscard();
            } else {
                off("no key");
            }
        } else if (result == _sync.LIVE_LATER) {
            backOff(now);
            _sync.liveAt(_retryAt as Number);
        }
        return false;
    }

    private function backOff(now as Number) as Void {
        _retryAt = now + (_failures == 0 ? 30000 : (_failures == 1 ? 60000 : 120000));
        _failures++;
    }

    private function sessionStart() as Long {
        return ((_host.session() as Dictionary)["startedAt"] as Number).toLong() * 1000;
    }

    private function open(now as Number) as Void {
        var session = _host.session() as Dictionary;
        var day = {"programId" => session["programId"], "week" => session["week"],
            "dayInWeek" => session["dayInWeek"]};
        if (_phase == 0) {
            send(Liftosaur.REQ_LIVE_PREVIEW, Communications.HTTP_REQUEST_METHOD_GET, "/workout/next",
                day, false, now);
        } else if (_phase == 1) {
            send(Liftosaur.REQ_LIVE_HISTORY, Communications.HTTP_REQUEST_METHOD_GET, "/history",
                UploadLogic.historyQuery({"endTime" => Time.now().value().toLong() * 1000}), false, now);
        } else {
            if (!Model.sameString((_record as Dictionary)["state"], Liftosaur.LIVE_OPENING)) {
                setState(Liftosaur.LIVE_OPENING, null);
            }
            day["startTime"] = sessionStart();
            send(Liftosaur.REQ_LIVE_START, Communications.HTTP_REQUEST_METHOD_POST, "/workout/start",
                day, true, now);
        }
    }

    // Finding the sets and building the body are a callback each.
    private function sendSets(now as Number) as Void {
        var session = _host.session() as Dictionary;
        var record = _record as Dictionary;
        if (_keys == null) {
            Breadcrumb.enter(Breadcrumb.STEP_LIVE_SEND, 0, 0);
            if (record["receive"] == true) {
                rekey(session);
                record = _record as Dictionary;
            }
            var held = [] as Array;
            held.addAll(_held);
            held.addAll(_refused);
            var keys = [] as Array;
            while (_single.size() > 0 && keys.size() == 0) {
                var key = _single[0];
                _single = _single.slice(1, null);
                if (!UploadLogic.containsString(held, key)) {
                    keys.add(key);
                }
            }
            if (keys.size() == 0) {
                keys = LiveLogic.pending(session, record, held);
            }
            Breadcrumb.leave();
            if (keys.size() > 0) {
                _keys = keys;
                _sync.liveAt(now + AGAIN_MS);
            } else {
                look(now);
            }
            return;
        }
        var keys = _keys as Array;
        _keys = null;
        if (keys.size() > MAX_BATCH) {
            keys = keys.slice(0, MAX_BATCH);
        }
        // A question may have opened since.
        for (var i = 0; i < _held.size(); i++) {
            keys.remove(_held[i]);
        }
        Breadcrumb.enter(Breadcrumb.STEP_LIVE_SEND, 0, 0);
        var sent = {};
        var body = LiveLogic.body(session, record, keys, sent);
        if (sent.size() > 0) {
            _sent = sent;
            _omitted = record["receive"] == true ? LiveLogic.omittedIds(body) : null;
            if (!send(Liftosaur.REQ_LIVE_SETS, Communications.HTTP_REQUEST_METHOD_POST, "/workout/sets",
                    body, true, now)) {
                _sent = null;
            }
        }
        Breadcrumb.leave();
    }

    private function accepted(code as Number) as Boolean {
        // Too large for the watch: Liftosaur had applied the write.
        return code == 200 || code == -402 || code == -403;
    }

    // No readable answer: the request may have been applied.
    private function mayHaveArrived(code as Number) as Boolean {
        return code != -104 && code != -101 && (code < 400 || code >= 500 || code == 408);
    }

    private function unknownTexts() as Dictionary {
        var result = {};
        var keys = (_sent as Dictionary).keys();
        for (var i = 0; i < keys.size(); i++) {
            result[keys[i]] = Liftosaur.LIVE_UNKNOWN;
        }
        return result;
    }

    // One small write per reply to sent sets.
    private function settle(texts as Dictionary) as Void {
        _sent = null;
        if (_record != null && texts.size() > 0) {
            _record = LiveLogic.confirm(_record as Dictionary, texts);
            if (_omitted != null && (_omitted as Array).size() > 0) {
                _record = LiveLogic.addOmitted(_record as Dictionary, _omitted as Array);
            }
            _store.saveLive(_record as Dictionary);
        }
        _omitted = null;
    }

    private function handleReply(now as Number) as Void {
        var purpose = _purpose as String;
        if (purpose.equals(Liftosaur.REQ_LIVE_DISCARD)) {
            var transport = LiftosaurLogic.transportError(_code) != Err.NONE;
            clearReply();
            if (transport) {
                backOff(now);
                _sync.liveAt(_retryAt as Number);
                _sync.liveDiscardDone();
            } else {
                // Gone, or an answer that will not change.
                dropDiscard();
            }
            return;
        }
        if (!active()) {
            clearReply();
            return;
        }
        var code = _code;
        var error = _error;
        if (_noRoom) {
            stopLooking();
        }
        if (purpose.equals(Liftosaur.REQ_LIVE_SETS)) {
            Breadcrumb.enter(Breadcrumb.STEP_LIVE_REPLY, 0, 0);
            var data = _data;
            var keys = _sent == null ? [] : (_sent as Dictionary).keys();
            clearReply();
            setsReplied(now, code, error);
            if (data != null && accepted(code) && looking()) {
                receiver().take(data, _record as Dictionary, keys);
            }
            Breadcrumb.leave();
            return;
        }
        if (purpose.equals(Liftosaur.REQ_LIVE_LOOK)) {
            var data = _data;
            clearReply();
            if (data != null && looking()) {
                receiver().take(data, _record as Dictionary, []);
            } else if (Model.sameString(LiveLogic.nextState((_record as Dictionary)["state"] as String,
                    code, error), Liftosaur.LIVE_ENDED)) {
                ended(now, null);
                return;
            }
            _sync.liveAt(now + AGAIN_MS);
            return;
        }
        var ok = code >= 200 && code < 300;
        if (purpose.equals(Liftosaur.REQ_LIVE_ENDED)) {
            var list = ok ? LiveLogic.records(_data) : null;
            var deleted = list != null && LiveLogic.findRecord(list,
                (_record as Dictionary)["startTime"] as Long) == null;
            clearReply();
            ended(now, deleted ? Liftosaur.LIVE_PHONE_DELETED : Liftosaur.LIVE_PHONE_FINISHED);
            return;
        }
        if (purpose.equals(Liftosaur.REQ_LIVE_HISTORY)) {
            var body = _data instanceof Dictionary ? _data as Dictionary : null;
            if (body != null && body["data"] instanceof Dictionary) {
                body = body["data"] as Dictionary;
            }
            clearReply();
            if (LiftosaurLogic.transportError(code) != Err.NONE || code == 401 || code == 403) {
                failed(now, code, error);
                return;
            }
            var session = _host.session() as Dictionary;
            if (ok && UploadLogic.sameDayRecorded({"routine" => {"week" => session["week"],
                    "dayInWeek" => session["dayInWeek"]}, "startTime" => sessionStart(),
                    "endTime" => Time.now().value().toLong() * 1000}, _programName, body)) {
                off(Liftosaur.ERR_SAME_DAY);
                return;
            }
            // Without a readable history it goes on, as the upload does.
            _phase = 2;
            _sync.liveAt(now + AGAIN_MS);
            return;
        }
        // Checking a whole day and mapping it are a callback each.
        if (ok && !_checked) {
            Breadcrumb.enter(Breadcrumb.STEP_LIVE_OPEN, 0, 0);
            var valid = purpose.equals(Liftosaur.REQ_LIVE_PREVIEW) ?
                Model.validLiftosaurWorkout(_data) : Model.validLiveWorkout(_data);
            Breadcrumb.leave();
            if (valid) {
                _checked = true;
                _sync.liveAt(now + AGAIN_MS);
            } else {
                clearReply();
                off("reply not usable");
            }
            return;
        }
        var data = _data;
        clearReply();
        Breadcrumb.enter(Breadcrumb.STEP_LIVE_OPEN, 0, 0);
        if (purpose.equals(Liftosaur.REQ_LIVE_PREVIEW)) {
            previewReplied(now, code, error, data);
        } else if (purpose.equals(Liftosaur.REQ_LIVE_START)) {
            startReplied(now, code, error, data);
        } else {
            currentReplied(now, code, error, data);
        }
        Breadcrumb.leave();
    }

    private function previewReplied(now as Number, code as Number, error as String?,
                                    data as Object?) as Void {
        if (code < 200 || code >= 300) {
            failed(now, code, error);
            return;
        }
        var session = _host.session() as Dictionary;
        var workout = UploadLogic.responseWorkout(data) as Dictionary;
        if (!UploadLogic.sameProgramDay(workout, session["programId"], session["templateName"],
                session["week"], session["dayInWeek"])) {
            off(Liftosaur.ERR_PROGRAM_CHANGED);
            return;
        }
        _programName = workout["programName"];
        _phase = 1;
        _sync.liveAt(now + AGAIN_MS);
    }

    private function startReplied(now as Number, code as Number, error as String?,
                                  data as Object?) as Void {
        if (code >= 200 && code < 300) {
            var record = LiveLogic.open(_host.session() as Dictionary, data, Liftosaur.LIVE_OPEN);
            if (record == null || (record["startTime"] as Long) != sessionStart()) {
                off("start reply does not fit");
                return;
            }
            opened(now, record, data);
        } else if (Model.sameString(error, Liftosaur.ERR_ALREADY_ACTIVE)) {
            setState(Liftosaur.LIVE_WAITING, null);
            send(Liftosaur.REQ_LIVE_CURRENT, Communications.HTTP_REQUEST_METHOD_GET, "/workout/current",
                null, false, now);
        } else {
            failed(now, code, error);
        }
    }

    // Another workout is open: the same day started on the phone is joined.
    private function currentReplied(now as Number, code as Number, error as String?,
                                    data as Object?) as Void {
        if (code >= 200 && code < 300) {
            var record = LiveLogic.open(_host.session() as Dictionary, data, Liftosaur.LIVE_JOINED);
            var start = sessionStart();
            var until = Time.now().value().toLong() * 1000;
            if (record != null && (record["startTime"] as Long) >= start - UploadLogic.SAME_DAY_BEFORE_MS &&
                (record["startTime"] as Long) <= until) {
                opened(now, record, data);
                return;
            }
            waitFor(now);
        } else if (Model.sameString(error, Liftosaur.ERR_NO_ACTIVE_WORKOUT)) {
            // Closed meanwhile.
            backOff(now);
            _sync.liveAt(_retryAt as Number);
        } else {
            failed(now, code, error);
        }
    }

    // The reply that opened or joined also tells the set ids and what the phone ticked already.
    private function opened(now as Number, record as Dictionary, data as Object?) as Void {
        var old = _record as Dictionary;
        if (old["receive"] == true) {
            record["receive"] = true;
            if (old["noLooks"] == true) {
                record["noLooks"] = true;
                record["told"] = true;
            }
        }
        _record = record;
        _store.saveLive(record);
        _failures = 0;
        _waitUntil = null;
        if (looking()) {
            receiver().take(data, record, []);
        }
        _sync.liveAt(now + AGAIN_MS);
    }

    private function waitFor(now as Number) as Void {
        setState(Liftosaur.LIVE_WAITING, null);
        _waitUntil = now + OTHER_WORKOUT_MS;
        _sync.liveAt(_waitUntil as Number);
    }

    private function setsReplied(now as Number, code as Number, error as String?) as Void {
        var sent = _sent as Dictionary;
        if (accepted(code)) {
            _failures = 0;
            settle(sent);
            _sync.liveAt(now + AGAIN_MS);
            return;
        }
        if (Model.sameString(error, Liftosaur.ERR_SET_NOT_FOUND) ||
            Model.sameString(error, Liftosaur.ERR_ENTRY_NOT_FOUND) ||
            Model.sameString(error, Liftosaur.ERR_AMBIGUOUS_ENTRY) ||
            Model.sameString(error, Liftosaur.ERR_MISSING_SET_INPUT)) {
            _sent = null;
            if (sent.size() > 1) {
                _single = sent.keys();
            } else {
                _refused.add(sent.keys()[0]);
                if (_refused.size() >= MAX_REFUSED) {
                    off(LiftosaurLogic.codeLabel(code) + " " + (error as String));
                    return;
                }
            }
            _sync.liveAt(now + AGAIN_MS);
            return;
        }
        settle(mayHaveArrived(code) ? unknownTexts() : {});
        failed(now, code, error);
    }

    private function failed(now as Number, code as Number, error as String?) as Void {
        var state = (_record as Dictionary)["state"] as String;
        var next = LiveLogic.nextState(state, code, error);
        if (next.equals(Liftosaur.LIVE_OFF)) {
            off(LiftosaurLogic.codeLabel(code) + (error == null ? "" : " " + (error as String)));
        } else if (next.equals(Liftosaur.LIVE_ENDED)) {
            ended(now, null);
        } else if (code == -402 || code == -403) {
            waitFor(now);
        } else {
            backOff(now);
            _sync.liveAt(_retryAt as Number);
        }
    }

    // ---- What the phone changes (setting "Send and receive") ----

    private function looking() as Boolean {
        if (_record == null || !_host.isWorkoutRunning()) {
            return false;
        }
        var record = _record as Dictionary;
        return record["receive"] == true && record["noLooks"] != true &&
            (Model.sameString(record["state"], Liftosaur.LIVE_OPEN) ||
             Model.sameString(record["state"], Liftosaur.LIVE_JOINED));
    }

    private function receiver() as LiveReceive {
        if (_receive == null) {
            _receive = new LiveReceive(_sync, _store, _host);
        }
        return _receive as LiveReceive;
    }

    // Nothing is to be sent: the next look, if one is due.
    private function look(now as Number) as Void {
        if (!looking()) {
            return;
        }
        var session = _host.session() as Dictionary;
        var resting = _host.hasRestShown();
        if (resting && (session["rest"] as Dictionary)["id"] != _restSeen) {
            _restSeen = (session["rest"] as Dictionary)["id"];
            _looks = 0;
        }
        if (!_lookSoon && (!resting || _looks >= MAX_LOOKS)) {
            return;
        }
        var due = _lookedAt == null ? now : (_lookedAt as Number) + (_lookSoon ? LOOK_SOON_MS : LOOK_MS);
        var key = getApp().keyAt;
        if (key != null && now - (key as Number) < LiveLogic.AFTER_KEY_MS) {
            due = later(due, (key as Number) + LiveLogic.AFTER_KEY_MS);
        }
        if (due - now > 0) {
            _sync.liveAt(due);
        } else if (!_sync.lookScreen(resting)) {
            // Without a rest the lifter went on to the set.
            if (resting) {
                _sync.liveAt(now + 2000);
            } else {
                _lookSoon = false;
            }
        } else if (_host.hasRunningTimed()) {
            _sync.liveAt(now + 2000);
        } else {
            _lookedAt = now;
            if (send(Liftosaur.REQ_LIVE_LOOK, Communications.HTTP_REQUEST_METHOD_GET, "/workout/current",
                    null, false, now)) {
                _looks += _lookSoon ? 0 : 1;
                _lookSoon = false;
            }
        }
    }

    private function receiveStep(now as Number) as Void {
        var receive = _receive as LiveReceive;
        var key = getApp().keyAt;
        var ready = _sync.applyScreen() && !_host.hasRunningTimed() &&
            (key == null || now - (key as Number) >= LiveLogic.AFTER_KEY_MS);
        var delay = receive.step(_record as Dictionary, ready, quiet(now));
        var record = receive.takeRecord();
        if (record != null) {
            var old = _record as Dictionary;
            _held = LiveLogic.moveKeys(_held, old, record);
            _refused = LiveLogic.moveKeys(_refused, old, record);
            _single = LiveLogic.moveKeys(_single, old, record);
            _record = record;
        }
        if (delay == -1) {
            if (receive.changed()) {
                _looks = 0;
            }
            if (receive.notShown()) {
                tellNotShown();
            }
        } else if (delay == -2) {
            _lookSoon = true;
        }
        _sync.liveAt(now + (delay < 0 ? AGAIN_MS : delay));
    }

    private function tellNotShown() as Void {
        var record = _record as Dictionary;
        if (record["told"] == true) {
            return;
        }
        var next = SessionLogic.copyDictionary(record);
        next["told"] = true;
        _record = next;
        _store.saveLive(next);
        _sync.notePhone("Phone change not shown", null);
    }

    // A reply did not fit the watch's memory: no more looks in this workout.
    private function stopLooking() as Void {
        _noRoom = false;
        if (_record == null) {
            return;
        }
        var next = SessionLogic.copyDictionary(_record as Dictionary);
        next["noLooks"] = true;
        _record = next;
        _stored = true;
        _store.saveLive(next);
        tellNotShown();
    }

    // Rows follow their set ids after sets moved; the link's own keys with them.
    private function rekey(session as Dictionary) as Void {
        var old = _record as Dictionary;
        var next = LiveLogic.rekey(session, old);
        if (next == old) {
            return;
        }
        _held = LiveLogic.moveKeys(_held, old, next);
        _refused = LiveLogic.moveKeys(_refused, old, next);
        _single = LiveLogic.moveKeys(_single, old, next);
        _record = next;
        _stored = true;
        _store.saveLive(next);
    }

    private function off(reason as String) as Void {
        setState(Liftosaur.LIVE_OFF, Model.fit(reason, 48));
    }

    private function setState(state as String, reason as String?) as Void {
        var next = SessionLogic.copyDictionary(_record as Dictionary);
        next["state"] = state;
        next["reason"] = reason;
        _record = next;
        _stored = true;
        _store.saveLive(next);
    }

    private function dropDiscard() as Void {
        _discard = null;
        _failures = 0;
        _retryAt = null;
        _store.clearLive();
        _sync.liveDiscardDone();
    }

    // A record not stored yet is none: the store may still hold an older workout's.
    private function recordOf(sessionId as String) as Dictionary? {
        return _record != null && _stored && Model.sameString((_record as Dictionary)["id"], sessionId) ?
            _record : _store.loadLive(sessionId);
    }

    // ---- Diagnostics ----

    private function seconds(ms as Number) as String {
        return (ms / 1000).toString() + "." + ((ms % 1000) / 100).toString() + " s";
    }

    private function diagText(record as Dictionary) as String {
        var rows = (record["sets"] as Dictionary).values();
        var count = 0;
        for (var i = 0; i < rows.size(); i++) {
            var text = (rows[i] as Array)[1];
            if (text != null && (text as String).length() > 0 &&
                !Model.sameString(text, Liftosaur.LIVE_UNKNOWN) &&
                !Model.sameString(text, Liftosaur.LIVE_NEW) &&
                !Model.sameString(text, Liftosaur.LIVE_GONE)) {
                count++;
            }
        }
        var result = "Live: " + (record["state"] as String) + ", " +
            (record["reason"] == null ? count.toString() + " sets sent" : record["reason"] as String);
        if (_replies > 0) {
            result += " · " + _replies.toString() + " replies, avg " + seconds(_totalMs / _replies) +
                ", max " + seconds(_maxMs);
        }
        return _minFree == null ? result : result + " · min free " +
            ((_minFree as Number) / 1024).toString() + " KB";
    }

    private function saveDiag(record as Dictionary) as Void {
        LiftosaurLogic.saveDiag(DIAG_KEY, diagText(record));
        _replies = 0;
        _totalMs = 0;
        _maxMs = 0;
        _minFree = null;
    }

    // The running workout's line, else the one of the last workout.
    public function diagnostics() as String? {
        if (_record != null) {
            return diagText(_record as Dictionary);
        }
        try {
            var value = Application.Storage.getValue(DIAG_KEY);
            return value instanceof String ? Model.fit(value as String, 160) : null;
        } catch (error) {
            // Unreadable: as if nothing was stored.
        }
        return null;
    }
}
