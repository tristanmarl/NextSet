import Toybox.Lang;
import Toybox.System;
import Toybox.Time;

// Takes what a reply says about the workout into the session, one step per callback
// (docs/LIVE_WORKOUT_PLAN.md, How step 2 is built). Made by LiveLink with setting "Send and
// receive" only. The raw reply is held until it is reduced and never together with a commit.
class LiveReceive {
    private var _sync as LiftosaurSync;
    private var _store as Store;
    private var _host as SessionController;
    // Set id => the server text a reply showed as logged. In memory only.
    private var _seen as Dictionary = {};
    private var _stage as Number = 0;
    private var _reply as Object? = null;
    // The record when the reply came in and the keys that write had sent.
    private var _before as Dictionary? = null;
    private var _sentKeys as Array = [] as Array;
    private var _looks as Array? = null;
    private var _next as Number = 0;
    // The session the merge began with, and what it made of it so far.
    private var _base as Dictionary? = null;
    private var _session as Dictionary? = null;
    private var _merged as Dictionary? = null;
    private var _laps as Array = [] as Array;
    private var _changed as Array = [] as Array;
    private var _notShown as Boolean = false;
    // The record to keep from now on, until LiveLink takes it.
    private var _record as Dictionary? = null;

    const AGAIN_MS = 150;

    const IDLE = 0;
    const REDUCE = 1;
    const PART = 2;
    const MERGE = 3;
    const COMMIT = 4;
    const RECORD = 5;
    const LAPS = 6;

    public function initialize(sync as LiftosaurSync, store as Store, host as SessionController) {
        _sync = sync;
        _store = store;
        _host = host;
    }

    public function busy() as Boolean {
        return _stage != IDLE;
    }

    // A reply with the workout. sentKeys: the sets of the write it answers, none for a look.
    public function take(reply as Object?, record as Dictionary, sentKeys as Array) as Void {
        clear();
        _reply = reply;
        _before = record;
        _sentKeys = sentKeys;
        _stage = REDUCE;
    }

    // The record to keep after a step, once; null: unchanged.
    public function takeRecord() as Dictionary? {
        var record = _record;
        _record = null;
        return record;
    }

    // One step. ready: nothing on screen or under the thumb speaks against a change; wait: ms of
    // the quiet time that is left. Returns the ms until the next step, -1 when the reply is done
    // with, -2 when it was dropped and has to be asked for again.
    public function step(record as Dictionary, ready as Boolean, wait as Number) as Number {
        if (_stage < RECORD && (!ready || (_stage < MERGE && wait > 0))) {
            forget();
            clear();
            return -2;
        }
        if (wait > 0) {
            return wait;
        }
        if (_stage == LAPS) {
            _host.recordLap((_laps[0] as Array)[1] as Dictionary);
            _laps = _laps.slice(1, null);
            return done(_laps.size() == 0);
        }
        Breadcrumb.enter(Breadcrumb.STEP_LIVE_MERGE, 0, 0);
        var result = AGAIN_MS;
        if (_stage == REDUCE) {
            result = reduce(record);
        } else if (_stage == PART) {
            reducePart();
        } else if (_stage == MERGE) {
            merge(record);
        } else if (_stage == COMMIT) {
            result = commit();
        } else {
            result = saveRecord(record);
        }
        Breadcrumb.leave();
        return result;
    }

    private function reduce(record as Dictionary) as Number {
        var workout = UploadLogic.responseWorkout(_reply);
        // Another workout than the watch's has nothing to say about it.
        if (workout != null &&
            Model.epochMillis((workout as Dictionary)["startTime"]) == record["startTime"]) {
            _looks = LiveMerge.reduce(_reply, record);
        }
        if (_looks == null || (_looks as Array).size() == 0) {
            return done(true);
        }
        _next = 0;
        _stage = PART;
        return AGAIN_MS;
    }

    private function reducePart() as Void {
        var looks = _looks as Array;
        LiveMerge.reducePart(_reply as Dictionary, looks, _next, LiveMerge.REDUCE_PART);
        _next += LiveMerge.REDUCE_PART;
        if (_next >= looks.size()) {
            _reply = null;
            _base = null;
            _stage = MERGE;
        }
    }

    private function merge(record as Dictionary) as Void {
        var looks = _looks as Array;
        var session = _host.session() as Dictionary;
        // Changed since the merge began, drafts included: again from the looks.
        if (session != _base) {
            _base = session;
            _session = session;
            _merged = record;
            _laps = [];
            _changed = [];
            _notShown = false;
            _next = 0;
        }
        var result = LiveMerge.merge(_session as Dictionary, _merged as Dictionary,
            looks.slice(_next, _next + LiveMerge.PART), _seen, Time.now().value(), _host.liveConfig());
        if (result != null) {
            _session = result["session"] as Dictionary;
            _merged = result["record"] as Dictionary;
            _laps.addAll(result["laps"] as Array);
            _changed.addAll(result["changed"] as Array);
            _notShown = _notShown || result["notShown"] == true;
        }
        _next += LiveMerge.PART;
        if (_next >= looks.size()) {
            _stage = COMMIT;
        }
    }

    private function commit() as Number {
        if (_host.session() != _base) {
            _base = null;
            _stage = MERGE;
            return AGAIN_MS;
        }
        if (_session != _base && !_host.commitMerged(_session as Dictionary)) {
            forget();
            clear();
            return -2;
        }
        if (_changed.size() > 0) {
            _sync.notePhone("Changed on phone", _changed);
        }
        _stage = RECORD;
        return AGAIN_MS;
    }

    private function saveRecord(record as Dictionary) as Number {
        var next = _merged as Dictionary;
        // The watch has seen what Liftosaur logged for sets sent without values.
        if (next.hasKey("omitted")) {
            next = SessionLogic.copyDictionary(next);
            next.remove("omitted");
        }
        if (next != record) {
            _store.saveLive(next);
            _record = next;
        }
        forget();
        _stage = LAPS;
        return done(_laps.size() == 0);
    }

    // Whether the last reply changed the workout or has something it could not show.
    public function changed() as Boolean {
        return _changed.size() > 0;
    }

    public function notShown() as Boolean {
        return _notShown;
    }

    // Save: what is committed already gets its record and laps now, the rest is dropped.
    public function finish(record as Dictionary) as Dictionary {
        var result = record;
        if (_stage >= RECORD) {
            if (_stage == RECORD) {
                result = _merged as Dictionary;
            }
            for (var i = 0; i < _laps.size(); i++) {
                _host.recordLap((_laps[i] as Array)[1] as Dictionary);
            }
        }
        forget();
        clear();
        return result;
    }

    // The reply to the write of a set does not count as having shown it.
    private function forget() as Void {
        if (_before != null) {
            LiveMerge.forgetSent(_seen, _before as Dictionary, _sentKeys);
        }
        _sentKeys = [];
    }

    private function done(all as Boolean) as Number {
        if (!all) {
            return AGAIN_MS;
        }
        forget();
        _stage = IDLE;
        _reply = null;
        _looks = null;
        _base = null;
        _session = null;
        _merged = null;
        _before = null;
        return -1;
    }

    private function clear() as Void {
        done(true);
        _laps = [];
        _changed = [];
        _notShown = false;
    }
}
