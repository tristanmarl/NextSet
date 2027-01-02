import Toybox.Lang;
import Toybox.Communications;
import Toybox.Math;
import Toybox.PersistedContent;
import Toybox.System;
import Toybox.Time;
import Toybox.Timer;
import Toybox.WatchUi;

class SessionController {
    private var _store as Store;
    private var _recorder as StrengthRecorder;
    private var _session as Dictionary? = null;
    private var _errorCode as Number = Err.NONE;
    private var _recoveryBlocked as Boolean = false;
    private var _activeUnsupported as Boolean = false;
    private var _activeCorrupt as Boolean = false;
    private var _fitSavedInMemory as Boolean = false;
    // START in steps: the loaded routine and the last-weights cache (prepare), the session
    // (reserve), its first save (commit).
    private var _pendingStartRoutine as Dictionary? = null;
    private var _pendingStartSequence as Number = 0;
    private var _pendingStartNow as Number = 0;
    private var _pendingStartSession as Dictionary? = null;
    // The last-weights cache being read for START or finalization, and the next history record
    // to merge into it when it has to be rebuilt (-1: nothing to rebuild).
    private var _lastCache as Dictionary? = null;
    private var _lastCacheWritable as Boolean = true;
    private var _lastCacheRead as Boolean = false;
    private var _rebuildAt as Number = -1;
    // The upload job of the workout being finalized (null: nothing to upload), once made.
    private var _job as Dictionary? = null;
    private var _jobMade as Boolean = false;
    // What the live link knows of the workout being finalized, once its deletions are marked.
    private var _liveRecord as Dictionary? = null;
    private var _liveSaved as Boolean = false;
    private var _startSequenceReserved as Boolean = false;
    private var _historySaved as Boolean = false;
    private var _cacheSaved as Boolean = false;
    private var _historyAlreadyWritten as Boolean = false;
    private var _pendingRecorderState as Dictionary? = null;
    private var _pendingHistory as Dictionary? = null;
    private var _preAlertRestId as Number = -1;
    private var _sync as LiftosaurSync;
    private var _draftDirty as Boolean = false;
    private var _draftTimer as Timer.Timer;
    private var _maxCommitMs as Number = 0;
    private var _syncMs as Number = -1;

    public function initialize(store as Store) {
        _store = store;
        _sync = new LiftosaurSync(store, self);
        _draftTimer = new Timer.Timer();
        _recorder = new StrengthRecorder();
        _session = _store.loadPair("active");
        if (_session != null && _session["setRun"] != null) {
            // 0.3.1 kept a per-set clock; sets now log in one press, so a saved one is dropped.
            var cleaned = SessionLogic.copyDictionary(_session as Dictionary);
            cleaned.remove("setRun");
            _session = cleaned;
        }
        _activeUnsupported = _store.hasUnsupportedRecord();
        _activeCorrupt = _session == null && _store.hasCorruptRecord();
        if (_session != null &&
            (Model.sameString(_session["status"], "completed") ||
             Model.sameString(_session["status"], "aborted"))) {
            _session = null;
        }
        if (_store.hasUnsupportedRecord()) {
            _errorCode = Err.UPDATE_APP_TO_RESUME;
        } else if (_store.hasCorruptRecord() && _session == null) {
            _errorCode = Err.SAVED_WORKOUT_IS_DAMAGED;
        } else if (_store.recoveredEarlierGeneration()) {
            _errorCode = Err.RECOVERED_EARLIER_CHECKPOINT;
        }
        restoreUploadNotice();
        if (hasActiveSession()) {
            recoverRunningSession(Time.now().value());
        }
    }

    private function restoreUploadNotice() as Void {
        if (_errorCode != Err.NONE) {
            return;
        }
        var ids = _store.loadUploadQueue();
        if (ids == null || ids.size() == 0) {
            if (_store.hasUnsupportedRecord() || _store.hasCorruptRecord()) {
                _errorCode = Err.UPLOAD_QUEUE_DAMAGED;
            }
            return;
        }
        for (var i = 0; i < ids.size() && _errorCode == Err.NONE; i++) {
            // Only state and error are shown; the upload loads (and validates) the job itself.
            var job = _store.peekUpload(ids[i] as String);
            if (_store.hasUnsupportedRecord() || _store.hasCorruptRecord() || job == null) {
                _errorCode = Err.UPLOAD_QUEUE_DAMAGED;
                return;
            }
            _errorCode = LiftosaurLogic.uploadErrorCode(job as Dictionary);
        }
    }

    public function session() as Dictionary? {
        return _session;
    }

    public function errorMessage() as String? {
        return Err.message(_errorCode);
    }

    public function errorCode() as Number {
        return _errorCode;
    }

    public function configurationEditable() as Boolean {
        return !hasActiveSession() && !hasPendingFinalization() &&
            !_activeUnsupported && !_activeCorrupt;
    }

    // The stored config: settings, counters and the ordered routine ids. Routines are not part of
    // it: each is large and is loaded alone when it is used (routine()).
    private var _config as Dictionary? = null;
    // What the lists show of the routines (Store.peekRoutine) and the next one's id; null until
    // read.
    private var _days as Array? = null;
    private var _nextDayId as String? = null;

    private function defaultConfig() as Dictionary {
        var settings = {
            "defaultRestSec" => 90,
            "vibrationEnabled" => true
        };
        return {
            "schemaVersion" => 4,
            "nextSessionSeq" => 1,
            "settings" => settings,
            "incrementOverrides" => {},
            "routineIds" => [],
            "routineSyncSeq" => 0,
            "programId" => null,
            "programName" => null,
            "nextRoutineId" => null
        };
    }

    // Cached, validated config. Returns a shallow copy: callers may replace top-level
    // keys but must copy nested values (settings, overrides, ids) before mutating.
    private function readConfig() as Dictionary? {
        if (_config == null) {
            _config = loadConfig();
            if (_config == null) {
                _days = null;
            }
        }
        return _config == null ? null : SessionLogic.copyDictionary(_config as Dictionary);
    }

    // The synced days for Home and the routine menus. A missing or damaged routine is left out
    // and reported as damaged settings, so one bad record cannot block the others.
    public function routineDays() as Array {
        if (_days == null) {
            var config = readConfig();
            if (config != null) {
                var ids = config["routineIds"] as Array;
                var days = [];
                for (var i = 0; i < ids.size(); i++) {
                    var day = _store.peekRoutine(ids[i] as String);
                    if (day == null) {
                        _errorCode = Err.SAVED_SETTINGS_ARE_DAMAGED;
                    } else {
                        days.add(day);
                    }
                }
                _days = days;
                _nextDayId = config["nextRoutineId"] as String?;
            }
        }
        return _days == null ? [] : _days as Array;
    }

    // One synced routine, loaded and validated; null when it is not one of the days.
    public function routine(id as String) as Dictionary? {
        var days = routineDays();
        for (var i = 0; i < days.size(); i++) {
            if (Model.sameString((days[i] as Dictionary)["id"], id)) {
                return loadRoutine(id);
            }
        }
        return null;
    }

    // A routine that does not load any more leaves the day list.
    private function loadRoutine(id as String) as Dictionary? {
        var routine = _store.loadPair("routine." + id);
        if (routine != null && Model.sameString(routine["id"], id)) {
            return routine;
        }
        _errorCode = Err.SAVED_SETTINGS_ARE_DAMAGED;
        if (_days != null) {
            var kept = [];
            for (var i = 0; i < (_days as Array).size(); i++) {
                var day = (_days as Array)[i] as Dictionary;
                if (!Model.sameString(day["id"], id)) {
                    kept.add(day);
                }
            }
            _days = kept;
        }
        return null;
    }

    private function loadConfig() as Dictionary? {
        var stored = _store.loadPair("config");
        if (_store.hasUnsupportedRecord() || (_store.hasCorruptRecord() && stored == null)) {
            _errorCode = Err.SAVED_SETTINGS_ARE_DAMAGED;
            return null;
        }
        if (stored == null) {
            // Nothing stored yet.
            return defaultConfig();
        }
        var config = SessionLogic.copyDictionary(stored as Dictionary);
        if (!(config["nextSessionSeq"] instanceof Number) || config["nextSessionSeq"] < 1) {
            _errorCode = Err.SAVED_SETTINGS_ARE_DAMAGED;
            return null;
        }
        if (config["schemaVersion"] != 4) {
            // Beta: older schemas are not migrated. Start from the defaults, keeping only the
            // session counter so new session ids stay unique.
            var fresh = defaultConfig();
            fresh["nextSessionSeq"] = config["nextSessionSeq"];
            return fresh;
        }
        if (!(config["routineIds"] instanceof Array)) {
            _errorCode = Err.SAVED_SETTINGS_ARE_DAMAGED;
            return null;
        }
        if (!(config["settings"] instanceof Dictionary)) {
            config["settings"] = {"defaultRestSec" => 90, "vibrationEnabled" => true};
        } else {
            var settings = SessionLogic.copyDictionary(config["settings"] as Dictionary);
            if (!Model.inRange(settings["defaultRestSec"], 0, Model.MAX_REST_SEC, false)) {
                settings["defaultRestSec"] = 90;
            }
            if (!(settings["vibrationEnabled"] instanceof Boolean)) {
                settings["vibrationEnabled"] = true;
            }
            config["settings"] = settings;
        }
        if (!(config["incrementOverrides"] instanceof Dictionary)) {
            config["incrementOverrides"] = {};
        }
        if (!(config["routineSyncSeq"] instanceof Number) || config["routineSyncSeq"] < 0) {
            _errorCode = Err.SAVED_SETTINGS_ARE_DAMAGED;
            return null;
        }
        return config;
    }

    private function containsId(ids as Array, id as String) as Boolean {
        for (var i = 0; i < ids.size(); i++) {
            if (Model.sameString(ids[i], id)) {
                return true;
            }
        }
        return false;
    }

    // Routine changes use the journaled atomic sync path below; this writes the rest of the
    // config (settings, session sequence) with the ids unchanged.
    private function writeConfig(next as Dictionary) as Boolean {
        var stored = SessionLogic.copyDictionary(next);
        stored["schemaVersion"] = 4;
        if (!_store.commitPair("config", stored)) {
            _config = null;
            _days = null;
            return false;
        }
        _config = SessionLogic.copyDictionary(next);
        return true;
    }

    public function defaultRestSec() as Number {
        return Prefs.defaultRestSec();
    }

    public function vibrationEnabled() as Boolean {
        return Prefs.vibration();
    }

    public function setVibrationEnabled(enabled as Boolean) as Boolean {
        return configurationEditable() && Prefs.setVibration(enabled);
    }

    // The config as Catalog.createSession reads it: with the settings of today. Never stored.
    private function withPrefs(config as Dictionary) as Dictionary {
        var result = SessionLogic.copyDictionary(config);
        result["settings"] = {"defaultRestSec" => Prefs.defaultRestSec(),
            "stepKg100" => Prefs.stepKg100(), "stepLb100" => Prefs.stepLb100()};
        return result;
    }

    // Once after the update: rest and vibration set on the watch move to the phone settings.
    // config.settings stays stored as it is and is not read afterwards.
    public function migratePrefs() as Void {
        try {
            if (_store.readKey("prefs.migrated") == true) {
                return;
            }
            var config = readConfig();
            if (config == null) {
                return;
            }
            var settings = (config as Dictionary)["settings"] as Dictionary;
            var rest = settings["defaultRestSec"] as Number;
            if (rest != 90 && Prefs.defaultRestSec() == 90 && !Prefs.setDefaultRestSec(rest)) {
                return;
            }
            if (settings["vibrationEnabled"] == false && Prefs.vibration() &&
                !Prefs.setVibration(false)) {
                return;
            }
            _store.writeKey("prefs.migrated", true);
        } catch (error) {
            // Not marked as migrated: the next launch tries again.
        }
    }

    // The phone changed the settings (Prefs is already reloaded).
    public function settingsChanged() as Void {
        _sync.settingsChanged();
    }

    public function nextRoutineId() as String? {
        routineDays();
        return _days == null ? null : _nextDayId;
    }

    public function numericConfigValue(kind as String, parentId as String,
                                       id as String, field as String) as Number? {
        return Model.sameString(kind, "setting") && Model.sameString(field, "defaultRestSec") ?
            defaultRestSec() : null;
    }

    public function updateNumericConfig(kind as String, parentId as String,
                                        id as String, field as String,
                                        value as Number) as Boolean {
        if (!configurationEditable() || !Model.sameString(kind, "setting") ||
            !Model.sameString(field, "defaultRestSec") ||
            !Model.inRange(value, 0, Model.MAX_REST_SEC, false)) {
            return false;
        }
        return Prefs.setDefaultRestSec(value);
    }

    public function toggleVibration() as Boolean {
        return setVibrationEnabled(!vibrationEnabled());
    }

    // Thin forwarding for the UI; the work lives in LiftosaurSync.
    public function keyLabel() as String {
        return _sync.keyLabel();
    }

    // Liftosaur upload line for the summary of the session just saved (null: nothing queued).
    public function uploadSummary() as Dictionary? {
        if (_session == null) {
            return null;
        }
        var id = (_session as Dictionary)["id"];
        var state = id instanceof String ? uploadStatuses()[id] : null;
        var uploading = _sync.activityLabel() != null;
        var missing = _sync.missingNote(id);
        if (missing != null) {
            return {"icon" => "cross", "text" => missing};
        }
        return LiftosaurLogic.summaryUpload(state instanceof String ? state as String : null, uploading,
            _errorCode >= Err.LIFTOSAUR_KEY_REQUIRED && _errorCode != Err.WEBHOOK_FAILED &&
                _errorCode != Err.ROUTINE_SYNC_STOPPED_APP ?
                Err.shortMessage(_errorCode) : null);
    }

    // True when the summary should offer "Sync to Liftosaur" for the current workout.
    public function syncActionable() as Boolean {
        if (_session == null) {
            return false;
        }
        var id = (_session as Dictionary)["id"];
        var state = id instanceof String ? uploadStatuses()[id] : null;
        return LiftosaurLogic.syncActionable(state instanceof String ? state as String : null,
            _sync.activityLabel() != null, _sync.hasKey());
    }

    // For tests: whether a Garmin recording exists.
    public function hasRecording() as Boolean {
        return _recorder.hasSession();
    }

    public function testWebhook() as String? {
        return _sync.testWebhook();
    }

    public function restoreWebhookNotice() as Void {
        _sync.restoreWebhookNotice();
    }

    public function webhookFailedNotice() as String {
        return _sync.webhookFailedNotice();
    }

    public function uploading() as Boolean {
        return _sync.activityLabel() != null;
    }

    public function hasKey() as Boolean {
        return _sync.hasKey();
    }

    public function saveKey(text as String?) as String? {
        return _sync.saveKey(text);
    }

    public function clearKey() as Boolean {
        return _sync.clearKey();
    }

    public function testKey() as String? {
        return _sync.testKey();
    }

    public function syncRoutines() as Boolean {
        return _sync.syncRoutines();
    }

    public function retryUploads() as Void {
        _sync.retryUploads();
    }

    public function resumeUploads() as Void {
        _sync.resumeUploads();
    }

    // At launch, with what Breadcrumb.hold says about the last run.
    public function holdAfterCrash(hold as Number) as Void {
        if (hold == Breadcrumb.HOLD_LIVE) {
            _sync.live().hold();
            return;
        }
        if (hold == Breadcrumb.HOLD_FINALIZE) {
            // The last-weights step is optional and the only one that grows with use: skip it.
            if (hasPendingFinalization()) {
                _cacheSaved = true;
            }
            return;
        }
        _sync.holdAfterCrash(hold);
    }

    public function launchRefresh(now as Number) as Void {
        _sync.launchRefresh(now);
    }

    // For tests: the fake transport and the request number live there.
    public function liftosaurSync() as LiftosaurSync {
        return _sync;
    }

    // A workout is being started, is running or is being saved: routine sync waits.
    public function workoutBusy() as Boolean {
        return _pendingStartRoutine != null || _pendingStartSession != null || hasActiveSession() ||
            hasPendingFinalization();
    }

    // The next launch would send a queued upload by itself.
    public function uploadWaiting() as Boolean {
        return _sync.uploadWaiting();
    }

    public function pendingUploadCount() as Number {
        return _sync.pendingUploadCount();
    }

    public function hasStuckUpload() as Boolean {
        return _sync.hasStuckUpload();
    }

    public function stuckUploadName() as String? {
        return _sync.stuckUploadName();
    }

    // Id of the stuck upload while it waits for the answer to "Already in Liftosaur".
    public function sameDayUpload() as String? {
        return _sync.sameDayUpload();
    }

    // The same for the workout on the summary.
    public function summarySameDay() as String? {
        if (_session == null || _errorCode != Err.WORKOUT_UPLOAD_SAME_DAY) {
            return null;
        }
        var id = (_session as Dictionary)["id"] as String;
        return _sync.asksSameDay(id) ? id : null;
    }

    public function answerSameDay(id as String, add as Boolean) as Boolean {
        return _sync.answerSameDay(id, add);
    }

    public function uploadQueueDamaged() as Boolean {
        return _sync.uploadQueueDamaged();
    }

    public function skipUpload() as Boolean {
        return _sync.skipUpload();
    }

    public function clearUploadQueue() as Boolean {
        return _sync.clearUploadQueue();
    }

    public function uploadStatuses() as Dictionary {
        return _sync.uploadStatuses();
    }

    public function activityLabel() as String? {
        return _sync.activityLabel();
    }

    public function syncFailedNotice() as String {
        return _sync.syncFailedNotice();
    }

    public function infoNotice() as String? {
        return _sync.infoNotice();
    }

    // Shared response handler keeps callbacks directly testable without making requests.
    public function handleApiResponse(purpose as String?, uploadId as String?, responseCode as Number,
                                      data as Dictionary or String or PersistedContent.Iterator or Null) as Void {
        _sync.handleApiResponse(purpose, uploadId, responseCode, data);
    }

    // Staged steps of the last reply still to run and a way to run one without the 150 ms timer
    // (tests).
    public function pendingSyncSteps() as Number {
        return _sync.pendingSteps();
    }

    public function runPendingSyncStep() as Void {
        _sync.runPendingStep();
    }

    // -2: no readable config, -1: error (code set), 0: journal not yet committed, 1: it was
    // already committed and its superseded routine domains are reclaimed.
    public function settleRoutineSync(journal as Dictionary) as Number {
        var config = readConfig();
        if (config == null) {
            return -2;
        }
        if (!SessionLogic.routineSyncAlreadyCommitted(journal["sequence"] as Number,
            (config as Dictionary)["routineSyncSeq"] as Number)) {
            return 0;
        }
        var olderConfig = _store.loadOlderPair("config");
        if (_store.hasUnsupportedRecord() || _store.hasCorruptRecord()) {
            _errorCode = Err.ROUTINE_SYNC_SAVE_FAILED;
            return -1;
        }
        var currentIds = config["routineIds"] as Array;
        var fallbackIds = olderConfig != null && olderConfig["routineIds"] instanceof Array ?
            olderConfig["routineIds"] as Array : [];
        reclaimPriorRoutineDomains(journal["sequence"] as Number, currentIds, fallbackIds);
        return 1;
    }

    // Ids of the stored routines (empty when the config is unreadable).
    public function routineIds() as Array {
        var config = readConfig();
        return config == null ? [] : config["routineIds"] as Array;
    }

    // The sync reads the sequence number.
    public function syncConfig() as Dictionary? {
        return readConfig();
    }

    public function setErrorCode(code as Number) as Void {
        _errorCode = code;
    }

    public function applyRoutineSync(journal as Dictionary) as Boolean {
        var ids = journal["routineIds"] as Array;
        var config = readConfig();
        if (config == null) {
            _errorCode = Err.SAVED_SETTINGS_ARE_DAMAGED;
            return false;
        }
        var oldIds = config["routineIds"] as Array;
        // The config reloads lazily on the next read; a failed pivot reloads it the same way.
        _config = null;
        // Each routine was validated when the sync committed it: only its head is read here.
        var nextRoutines = [];
        for (var i = 0; i < ids.size(); i++) {
            var day = _store.peekRoutine(ids[i] as String);
            if (day == null || _store.hasUnsupportedRecord() || _store.hasCorruptRecord()) {
                _errorCode = Err.ROUTINE_SYNC_SAVE_FAILED;
                return false;
            }
            nextRoutines.add(day);
        }
        var nextId = Catalog.nextRoutineId(nextRoutines,
            journal["nextWeek"] as Number, journal["nextDay"] as Number);
        if (nextId == null) {
            _errorCode = Err.ROUTINE_SYNC_INVALID_RESPONSE;
            return false;
        }
        var priorFallback = _store.loadOlderPair("config");
        if (_store.hasUnsupportedRecord()) {
            _errorCode = Err.ROUTINE_SYNC_SAVE_FAILED;
            return false;
        }
        var fallbackIds = priorFallback != null && priorFallback["routineIds"] instanceof Array ?
            priorFallback["routineIds"] as Array : [];
        var next = SessionLogic.copyDictionary(config as Dictionary);
        next["routineSyncSeq"] = journal["sequence"];
        next["programId"] = journal["programId"];
        next["programName"] = journal["programName"];
        next["nextRoutineId"] = nextId;
        next["routineIds"] = ids;
        next["schemaVersion"] = 4;
        if (!_store.commitPair("config", next)) {
            _errorCode = Err.ROUTINE_SYNC_SAVE_FAILED;
            _config = null;
            _days = null;
            return false;
        }
        _config = null;
        _days = nextRoutines;
        _nextDayId = nextId;
        // Keep domains used by both readable config generations. Older fallback domains are now
        // unreferenced and can be reclaimed after the new pivot is durable.
        for (var i = 0; i < fallbackIds.size(); i++) {
            var old = fallbackIds[i] as String;
            if (!containsId(ids, old) && !containsId(oldIds, old)) {
                _store.deletePair("routine." + old);
            }
        }
        var sequence = journal["sequence"] as Number;
        reclaimPriorRoutineDomains(sequence, ids, oldIds);
        return true;
    }

    private function reclaimPriorRoutineDomains(sequence as Number, currentIds as Array,
                                                fallbackIds as Array) as Void {
        if (sequence <= 2) {
            return;
        }
        for (var ordinal = 1; ordinal <= Model.MAX_TEMPLATES; ordinal++) {
            var stale = Catalog.routineId(sequence - 2, ordinal);
            if (!containsId(currentIds, stale) && !containsId(fallbackIds, stale)) {
                _store.deletePair("routine." + stale);
            }
        }
    }

    // What the History list shows of each stored workout (Store.peekHistory), newest first.
    public function historySessions() as Array {
        var items = [];
        for (var i = 0; i < 4; i++) {
            var item = _store.peekHistory("history" + i.toString());
            if (item != null) {
                items.add(item);
            } else if (_store.hasCorruptRecord() || _store.hasUnsupportedRecord()) {
                items.add({
                    "unavailable" => true,
                    "templateName" => "Workout unavailable",
                    "sessionSeq" => 0 - i,
                    "status" => "unavailable"
                });
            }
        }
        for (var first = 0; first < items.size(); first++) {
            for (var second = first + 1; second < items.size(); second++) {
                var left = items[first]["sessionSeq"] instanceof Number ?
                    items[first]["sessionSeq"] as Number : -1;
                var right = items[second]["sessionSeq"] instanceof Number ?
                    items[second]["sessionSeq"] as Number : -1;
                if (right > left) {
                    var swap = items[first];
                    items[first] = items[second];
                    items[second] = swap;
                }
            }
        }
        return items;
    }

    // The one workout of a list item, loaded and validated; null when it cannot be used.
    public function historyRecord(item as Dictionary) as Dictionary? {
        var domain = item["domain"];
        if (!(domain instanceof String)) {
            return null;
        }
        var record = _store.loadPair(domain as String);
        return record != null && Model.sameString(record["id"], item["id"]) ? record : null;
    }

    public function hasActiveSession() as Boolean {
        return _session != null &&
            Model.sameString(_session["status"], "active");
    }

    public function isWorkoutRunning() as Boolean {
        return !_recoveryBlocked && _session != null && Model.sameString(_session["status"], "active");
    }

    public function hasRecoverySaveFailure() as Boolean {
        return _recoveryBlocked;
    }

    public function retryRecovery(now as Number) as Boolean {
        if (!_recoveryBlocked) {
            return false;
        }
        recoverRunningSession(now);
        return !_recoveryBlocked;
    }

    private function persistRecorderState(candidate as Dictionary) as Boolean {
        if (!_store.commitPair("active", candidate)) {
            _pendingRecorderState = candidate;
            _errorCode = Err.ACTIVITY_STATE_SAVE_FAILED;
            return false;
        }
        _pendingRecorderState = null;
        _session = candidate;
        _errorCode = Err.NONE;
        return true;
    }

    private function persistPendingRecorderState() as Boolean {
        return _pendingRecorderState == null ||
            persistRecorderState(_pendingRecorderState as Dictionary);
    }

    public function ensureRecordingSegment() as Boolean {
        if (!isWorkoutRunning()) {
            return false;
        }
        if (!persistPendingRecorderState()) {
            return false;
        }
        // The workout was started without a Garmin activity; the setting is not asked again.
        if (Model.sameString((_session as Dictionary)["fitState"], "off")) {
            return true;
        }
        if (_recorder.isRecording()) {
            return true;
        }
        var candidate = SessionLogic.copyDictionary(_session as Dictionary);
        if (_recorder.hasSession()) {
            if (Model.sameString(candidate["fitState"], "paused") ||
                Model.sameString(candidate["fitState"], "recording")) {
                if (!_recorder.resume()) {
                    _errorCode = Err.ACTIVITY_RESUME_FAILED;
                    return false;
                }
                candidate["fitState"] = "recording";
                if (!_store.commitPair("active", candidate)) {
                    _recorder.pause();
                    _errorCode = Err.ACTIVITY_STATE_SAVE_FAILED;
                    return false;
                }
                _session = candidate;
                _errorCode = Err.NONE;
                return true;
            }
            if (!Model.sameString(candidate["fitState"], "failed") || !saveRecording()) {
                _errorCode = Err.ACTIVITY_SAVE_FAILED;
                return false;
            }
            var savedCount = candidate["fitSegments"] instanceof Number ?
                candidate["fitSegments"] as Number : 0;
            candidate["fitSegments"] = savedCount + 1;
            candidate["fitState"] = "segment_saved";
            if (!persistRecorderState(candidate)) {
                return false;
            }
        }
        candidate = SessionLogic.copyDictionary(_session as Dictionary);
        if (Model.sameString(candidate["fitState"], "recording") ||
            Model.sameString(candidate["fitState"], "paused")) {
            var unknown = candidate["fitUnknownSegments"] instanceof Number ?
                candidate["fitUnknownSegments"] as Number : 0;
            candidate["fitUnknownSegments"] = unknown + 1;
            candidate["fitState"] = "interrupted";
            if (!_store.commitPair("active", candidate)) {
                _errorCode = Err.ACTIVITY_STATE_SAVE_FAILED;
                return false;
            }
            _session = candidate;
        }
        if (!_recorder.start(candidate["templateName"] as String)) {
            candidate = SessionLogic.copyDictionary(_session as Dictionary);
            candidate["fitState"] = "failed";
            if (!persistRecorderState(candidate)) {
                _errorCode = Err.ACTIVITY_RECORDING_FAILED_TO_START_STATE_SAVE_FAILED;
                return false;
            }
            _errorCode = Err.ACTIVITY_RECORDING_FAILED_TO_START;
            return false;
        }
        candidate = SessionLogic.copyDictionary(_session as Dictionary);
        candidate["fitState"] = "recording";
        if (!_store.commitPair("active", candidate)) {
            if (!_recorder.discard()) {
                _errorCode = Err.ACTIVITY_STATE_SAVE_AND_DISCARD_FAILED;
                return false;
            }
            _errorCode = Err.ACTIVITY_STATE_SAVE_FAILED;
            return false;
        }
        _session = candidate;
        _errorCode = Err.NONE;
        return true;
    }

    public function saveRecordingSegment() as Boolean {
        if (_pendingRecorderState != null) {
            return persistPendingRecorderState() &&
                Model.sameString((_session as Dictionary)["fitState"], "segment_saved");
        }
        if (!hasActiveSession() || !_recorder.hasSession()) {
            return false;
        }
        var candidate = SessionLogic.copyDictionary(_session as Dictionary);
        var saved = saveRecording();
        if (saved) {
            var count = candidate["fitSegments"] instanceof Number ?
                candidate["fitSegments"] as Number : 0;
            candidate["fitSegments"] = count + 1;
            candidate["fitState"] = "segment_saved";
        } else {
            candidate["fitState"] = "failed";
        }
        if (!_store.commitPair("active", candidate)) {
            if (saved) {
                _pendingRecorderState = candidate;
            }
            _errorCode = Err.ACTIVITY_STATE_SAVE_FAILED;
            return false;
        }
        _session = candidate;
        _errorCode = Model.sameString(candidate["fitState"], "failed") ?
            Err.ACTIVITY_SAVE_FAILED : Err.NONE;
        return Model.sameString(candidate["fitState"], "segment_saved");
    }

    // True when checkpoint(now) would write the checkpoint key (used to keep a tick quiet).
    public function checkpointDue(now as Number) as Boolean {
        if (!isWorkoutRunning()) {
            return false;
        }
        var last = _session["lastCheckpointAt"];
        return !(last instanceof Number && now >= last && now - last < 30);
    }

    public function checkpoint(now as Number) as Boolean {
        if (!isWorkoutRunning()) {
            return false;
        }
        var last = _session["lastCheckpointAt"];
        if (last instanceof Number && now >= last && now - last < 30) {
            return true;
        }
        // Only the small checkpoint key is written here; the next commit saves the time with the
        // session, and recovery reads the key back (see recoverRunningSession).
        var candidate = WorkoutClock.checkpoint(_session as Dictionary, now);
        _store.saveCheckpoint(_session["id"] as String, candidate["lastCheckpointAt"] as Number);
        _session = candidate;
        return true;
    }

    public function startTimed(entryId as String, slot as Number, now as Number) as Boolean {
        if (!isWorkoutRunning()) {
            return false;
        }
        var candidate = SessionLogic.startTimed(_session as Dictionary, entryId, slot, now);
        return candidate != null && commit(candidate as Dictionary);
    }

    public function pauseTimed(entryId as String, slot as Number, now as Number) as Boolean {
        if (!isWorkoutRunning()) {
            return false;
        }
        var candidate = SessionLogic.pauseTimed(_session as Dictionary, entryId, slot, now);
        return candidate != null && commit(candidate as Dictionary);
    }

    public function pauseTimedForEntry(entryId as String, now as Number) as Boolean {
        if (!isWorkoutRunning() || !(_session["timedRun"] instanceof Dictionary)) {
            return false;
        }
        var run = _session["timedRun"] as Dictionary;
        return Model.sameString(run["entryId"], entryId) &&
            pauseTimed(entryId, run["slot"] as Number, now);
    }

    public function cancelTimed(entryId as String, slot as Number) as Boolean {
        if (!isWorkoutRunning()) {
            return false;
        }
        var candidate = SessionLogic.cancelTimed(_session as Dictionary, entryId, slot);
        return candidate != null && commit(candidate as Dictionary);
    }

    public function completeTimed(entryId as String, slot as Number, now as Number) as Boolean {
        if (!isWorkoutRunning()) {
            return false;
        }
        var candidate = SessionLogic.completeTimed(_session as Dictionary, entryId, slot, now);
        if (candidate == null || !commit(candidate as Dictionary)) {
            return false;
        }
        recordSetLap(entryId, slot);
        return true;
    }

    // Answers asked after a set (RPE) or after an exercise (prompted variables); key presses only.
    public function setRpe(entryId as String, slot as Number, rpe10 as Number) as Boolean {
        if (!isWorkoutRunning()) {
            return false;
        }
        var candidate = SessionLogic.setRpe(_session as Dictionary, entryId, slot, rpe10);
        return candidate != null && commit(candidate as Dictionary);
    }

    public function setUserVar(entryId as String, name as String, value as Object) as Boolean {
        if (!isWorkoutRunning()) {
            return false;
        }
        var candidate = SessionLogic.setUserVar(_session as Dictionary, entryId, name, value);
        return candidate != null && commit(candidate as Dictionary);
    }

    public function timedElapsed(now as Number) as Number {
        if (_session != null && _session["timedRun"] instanceof Dictionary) {
            return SessionLogic.timedElapsedSec(_session["timedRun"] as Dictionary, now);
        }
        return 0;
    }

    public function hasPendingFinalization() as Boolean {
        return _session != null && Model.sameString(_session["status"], "finalizing");
    }

    public function retryFinalization() as Boolean {
        if (!hasPendingFinalization()) {
            return false;
        }
        _errorCode = Err.NONE;
        return true;
    }

    // A running or overtime (expired, waiting for the next set) rest is on screen.
    public function hasRestShown() as Boolean {
        return isWorkoutRunning() && _session["rest"] instanceof Dictionary &&
            (Model.sameString(_session["rest"]["state"], "running") ||
             Model.sameString(_session["rest"]["state"], "expired"));
    }

    public function hasRunningTimed() as Boolean {
        return isWorkoutRunning() && _session["timedRun"] instanceof Dictionary;
    }

    public function onTick(now as Number, canVibrate as Boolean) as Boolean {
        if (!isWorkoutRunning()) {
            return false;
        }
        _recorder.flush();
        var candidate = null;
        var restAlert = false;
        var timedAlert = false;
        if (_session["rest"] instanceof Dictionary) {
            var rest = RestClock.expire(_session["rest"] as Dictionary, now);
            if (rest != null) {
                candidate = SessionLogic.copyDictionary(_session as Dictionary);
                candidate["rest"] = rest;
                restAlert = true;
            }
        }
        var run = _session["timedRun"];
        if (run instanceof Dictionary && run["targetAlertConsumed"] != true) {
            var index = SessionLogic.exerciseIndex(_session as Dictionary, run["entryId"] as String);
            if (index >= 0) {
                var exercise = (_session["exercises"] as Array)[index] as Dictionary;
                var target = exercise["targetDurationSec"];
                var plans = exercise["planTargets"];
                var runSlot = run["slot"] instanceof Number ?
                    Model.slotAt(exercise, run["slot"] as Number) : null;
                if (runSlot != null && (run["slot"] as Number) >= Model.WARMUP_BASE) {
                    target = ((runSlot as Dictionary)["draft"] as Dictionary)["durationSec"];
                } else if (plans instanceof Array && run["slot"] instanceof Number &&
                    (run["slot"] as Number) < (plans as Array).size()) {
                    target = (plans as Array)[run["slot"] as Number]["durationSec"];
                }
                if (target instanceof Number &&
                    SessionLogic.timedElapsedSec(run as Dictionary, now) >= (target as Number)) {
                    if (candidate == null) {
                        candidate = SessionLogic.copyDictionary(_session as Dictionary);
                    }
                    var nextRun = SessionLogic.copyDictionary(run as Dictionary);
                    nextRun["targetAlertConsumed"] = true;
                    candidate["timedRun"] = nextRun;
                    timedAlert = true;
                }
            }
        }
        if (candidate != null) {
            // The alert state is saved about 2 s later by the draft timer, so the storage write
            // does not run in the same tick as the vibration and redraw. After a crash in between,
            // the rest or timed target simply expires again on resume.
            _session = candidate;
            scheduleDraftFlush();
            _sync.live().alerted();
            return restAlert || (timedAlert && canVibrate);
        }
        checkpoint(now);
        return false;
    }

    // True once per rest (in memory only, no write) when the 10 s warning is due and the caller
    // may vibrate; a due warning is still consumed silently when it may not (app just resumed).
    public function takePreRestAlert(now as Number, canVibrate as Boolean) as Boolean {
        if (!isWorkoutRunning() || !(_session["rest"] instanceof Dictionary)) {
            return false;
        }
        var rest = _session["rest"] as Dictionary;
        if (rest["id"] == _preAlertRestId || !RestClock.preAlertDue(rest, now)) {
            return false;
        }
        _preAlertRestId = rest["id"] as Number;
        return canVibrate;
    }

    // Saves the recording with the FIT session summary of the current session.
    private function saveRecording() as Boolean {
        return _recorder.save(_session == null ? null : SessionLogic.fitSummary(_session as Dictionary));
    }

    // One FIT lap per logged set while recording; never affects the logged set.
    private function recordSetLap(entryId as String, slot as Number) as Void {
        var payload = lapFor(entryId, slot);
        if (payload != null) {
            _recorder.recordSet(payload);
        }
    }

    private function lapFor(entryId as String, slot as Number) as Dictionary? {
        if (_session == null || !_recorder.isRecording()) {
            return null;
        }
        var index = SessionLogic.exerciseIndex(_session as Dictionary, entryId);
        return index < 0 ? null : SessionLogic.lapPayload(
            (_session["exercises"] as Array)[index] as Dictionary, slot);
    }

    private function commit(candidate as Dictionary) as Boolean {
        if (!write(candidate)) {
            return false;
        }
        _sync.live().committed();
        return true;
    }

    // What a reply of the live workout changed: no commit of the lifter's, so the link sees no
    // quiet time in it.
    public function commitMerged(candidate as Dictionary) as Boolean {
        if (!write(candidate)) {
            return false;
        }
        Navigator.afterMerge(candidate);
        WatchUi.requestUpdate();
        return true;
    }

    // A FIT lap for a set the phone logged, corrected or took back.
    public function recordLap(payload as Dictionary) as Void {
        _recorder.recordSet(payload);
    }

    public function stopLive() as Void {
        _sync.live().stopping();
    }

    // The config a swapped exercise is built with.
    public function liveConfig() as Dictionary? {
        var config = readConfig();
        return config == null ? null : withPrefs(config as Dictionary);
    }

    private function write(candidate as Dictionary) as Boolean {
        if (candidate["lastCheckpointAt"] instanceof Number) {
            candidate["lastCheckpointAt"] = Time.now().value();
        }
        var started = System.getTimer();
        var stored = _store.commitPair("active", candidate);
        var took = System.getTimer() - started;
        if (took > _maxCommitMs) {
            _maxCommitMs = took;
        }
        if (!stored) {
            _errorCode = Err.SAVE_FAILED_RETRY_BEFORE_CONTINUING;
            return false;
        }
        // Saved with this commit: the draft timer has nothing left to do (and timers are few).
        _draftDirty = false;
        _draftTimer.stop();
        _session = candidate;
        _errorCode = Err.NONE;
        return true;
    }

    // A question about this set is on screen: the live link waits for the answer.
    public function holdSet(key as String) as Void {
        _sync.live().holdSet(key);
    }

    public function releaseSets() as Void {
        _sync.live().releaseSets();
    }

    private function recoverRunningSession(now as Number) as Void {
        var source = _session as Dictionary;
        var candidate = SessionLogic.copyDictionary(source);
        var saved = _store.loadCheckpoint(source["id"] as String);
        if (saved != null && candidate["lastCheckpointAt"] instanceof Number &&
            (saved as Number) > (candidate["lastCheckpointAt"] as Number) && (saved as Number) <= now) {
            candidate["lastCheckpointAt"] = saved;
        }
        var run = candidate["timedRun"];
        if (run instanceof Dictionary) {
            var savedAt = candidate["lastCheckpointAt"] instanceof Number ?
                candidate["lastCheckpointAt"] as Number :
                (run["startedAt"] instanceof Number ? run["startedAt"] as Number :
                    source["startedAt"] as Number);
            var pausedTimed = SessionLogic.pauseTimed(candidate, run["entryId"] as String,
                run["slot"] as Number, savedAt);
            if (pausedTimed == null) {
                _errorCode = Err.TIMED_SET_RECOVERY_FAILED;
                _recoveryBlocked = true;
                return;
            }
            candidate = pausedTimed as Dictionary;
        }
        var recovered = WorkoutClock.recover(candidate, now);
        // The record was validated by the load just before; only clock and timed-run fields
        // changed, so it is not walked again in this callback.
        if (!_store.commitPairChecked("active", recovered)) {
            _errorCode = Err.RECOVERY_SAVE_FAILED;
            _recoveryBlocked = true;
            return;
        }
        _session = recovered;
        _recoveryBlocked = false;
    }

    private function historySlot(ended as Dictionary) as Number {
        _historyAlreadyWritten = false;
        var empty = -1;
        var oldest = -1;
        var oldestSequence = 2147483647;
        for (var i = 0; i < 4; i++) {
            var record = _store.peekSession("history" + i.toString());
            if (_store.hasUnsupportedRecord()) {
                continue;
            }
            if (record == null) {
                if (empty < 0) {
                    empty = i;
                }
                continue;
            }
            if (Model.sameString(record["id"], ended["id"])) {
                _historyAlreadyWritten = true;
                return i;
            }
            var sequence = record["sessionSeq"];
            if (sequence instanceof Number && sequence < oldestSequence) {
                oldest = i;
                oldestSequence = sequence;
            }
        }
        return empty >= 0 ? empty : oldest;
    }

    // Reads the last-weights cache into _lastCache. A missing one is rebuilt from the histories,
    // one record per rebuildStep (each takes a full validation).
    private function readLastCache() as Void {
        var cache = _store.loadPair("last");
        _lastCacheWritable = !_store.hasUnsupportedRecord();
        _lastCacheRead = true;
        if (cache != null || !_lastCacheWritable) {
            _lastCache = cache;
            _rebuildAt = -1;
        } else {
            _lastCache = {};
            _rebuildAt = 0;
        }
    }

    // Merges the next stored history into a cache being rebuilt.
    private function rebuildStep() as Void {
        while (_rebuildAt >= 0) {
            var ended = _store.loadPair("history" + _rebuildAt.toString());
            _rebuildAt = _rebuildAt < 3 ? _rebuildAt + 1 : -1;
            if (ended != null) {
                if (Model.sameString(ended["status"], "completed")) {
                    _lastCache = LastPerformance.merge(_lastCache, ended);
                }
                return;
            }
        }
    }

    private function dropLastCache() as Void {
        _lastCache = null;
        _lastCacheRead = false;
        _rebuildAt = -1;
    }

    public function advanceFinalization() as Boolean {
        Breadcrumb.enter(Breadcrumb.STEP_FINALIZE, 0, 0);
        var advanced = advanceFinalizationBody();
        Breadcrumb.leave();
        return advanced;
    }

    private function advanceFinalizationBody() as Boolean {
        if (!hasPendingFinalization()) {
            return false;
        }
        _errorCode = Err.NONE;
        var frozen = _session as Dictionary;
        var outcome = frozen["finishOutcome"];
        if (!(Model.sameString(outcome, "completed") || Model.sameString(outcome, "aborted"))) {
            _errorCode = Err.SAVED_WORKOUT_IS_DAMAGED;
            return false;
        }
        if (Model.sameString(outcome, "completed")) {
            var recording = SessionLogic.copyDictionary(frozen);
            var state = recording["fitState"];
            if (Model.sameString(state, "saving") || Model.sameString(state, "segment_saved")) {
                if (Model.sameString(state, "segment_saved") || _fitSavedInMemory) {
                    recording["fitState"] = "saved";
                } else if (_recorder.hasSession()) {
                    Breadcrumb.enter(Breadcrumb.STEP_FIT_SAVE, 0, 0);
                    if (saveRecording()) {
                        var count = recording["fitSegments"] instanceof Number ?
                            recording["fitSegments"] as Number : 0;
                        recording["fitSegments"] = count + 1;
                        recording["fitState"] = "saved";
                        _fitSavedInMemory = true;
                    } else {
                        recording["fitState"] = "failed";
                    }
                } else {
                    // The process restarted during save; the SDK has no way to
                    // query whether this segment reached the FIT file system.
                    recording["fitState"] = "unknown";
                }
                if (!_store.commitPair("active", recording)) {
                    _errorCode = Err.ACTIVITY_STATE_SAVE_FAILED;
                    return false;
                }
                _session = recording;
                _errorCode = Err.NONE;
                return false;
            }
        }
        if (Model.sameString(outcome, "aborted") &&
            Model.sameString(frozen["fitState"], "discarding")) {
            var discarding = SessionLogic.copyDictionary(frozen);
            // No recorder session in memory means the process restarted after the
            // discard commit began; a restart drops the in-memory session, so treat
            // it as discarded (there is nothing left to discard). The result goes straight
            // into the tombstone below; a crash before it resumes here and discards nothing.
            discarding["fitState"] = !_recorder.hasSession() || _recorder.discard() ?
                "discarded" : "discard_failed";
            frozen = discarding;
        }
        if (Model.sameString(outcome, "aborted")) {
            _sync.live().discarded(frozen["id"] as String);
        }
        var ended = SessionLogic.copyDictionary(frozen);
        ended["status"] = outcome;
        // A cancelled workout is discarded, not archived: no history, no last-performance update.
        if (Model.sameString(outcome, "completed") && !_historySaved) {
            var target = historySlot(ended);
            if (target < 0) {
                _errorCode = Err.HISTORY_NEEDS_NEWER_APP;
                return false;
            }
            if (!_historyAlreadyWritten &&
                !_store.commitPair("history" + target.toString(), SessionLogic.archivedSession(ended))) {
                _errorCode = Err.HISTORY_SAVE_FAILED;
                return false;
            }
            _historySaved = true;
            _errorCode = Err.NONE;
            return false;
        }

        if (Model.sameString(outcome, "completed") && !_cacheSaved) {
            // Reading the cache and writing the merged one are a callback each.
            if (!_lastCacheRead) {
                readLastCache();
                return false;
            } else if (_rebuildAt >= 0) {
                rebuildStep();
                return false;
            }
            var cache = _lastCache;
            var writable = _lastCacheWritable;
            dropLastCache();
            if (writable) {
                var nextCache = LastPerformance.merge(cache, SessionLogic.archivedSession(ended));
                // Valid by construction: the sanitized cache plus the checked sets of a
                // validated session.
                if (!_store.commitPairChecked("last", nextCache)) {
                    _errorCode = Err.PREVIOUS_PERFORMANCE_SAVE_FAILED;
                    return false;
                }
            }
            _cacheSaved = true;
            _errorCode = Err.NONE;
            return false;
        }

        if (Model.sameString(outcome, "completed")) {
            // Marking the live workout's deletions, making the upload job and saving it are a
            // callback each.
            if (!_liveSaved) {
                _liveSaved = true;
                _liveRecord = _sync.live().saving(ended);
                if (_liveRecord != null) {
                    return false;
                }
            }
            if (!_jobMade) {
                _job = UploadLogic.makeJob(ended);
                var record = _liveRecord;
                // A record: the setting was on. Opened in Liftosaur by the link: no finish notes,
                // and a joined one by its start.
                if (_job != null && record != null) {
                    _job["linked"] = true;
                    if (Model.sameString(record["reason"], Liftosaur.LIVE_PHONE_FINISHED)) {
                        _job["phoneDone"] = true;
                    }
                    if ((record["entries"] as Dictionary).size() > 0) {
                        _job["live"] = true;
                    }
                    if ((record["startTime"] as Long) != (_job["startTime"] as Long) &&
                        !Model.sameString(record["reason"], Liftosaur.LIVE_PHONE_DELETED)) {
                        _job["joinedStart"] = record["startTime"];
                    }
                }
                _jobMade = true;
                return false;
            }
            if (!_sync.enqueueFinalJob(_job)) {
                return false;
            }
            _job = null;
            _jobMade = false;
            _liveRecord = null;
        }

        var tombstone = {
            "id" => frozen["id"],
            "sessionSeq" => frozen["sessionSeq"],
            "status" => outcome,
            "endedAt" => frozen["endedAt"]
        };
        if (!_store.commitPair("active", tombstone)) {
            _errorCode = Err.WORKOUT_ARCHIVE_SAVED_RETRY_FINISH;
            return false;
        }
        _session = ended;
        if (Model.sameString(ended["fitState"], "failed")) {
            _errorCode = Err.ACTIVITY_SAVE_FAILED;
        } else if (Model.sameString(ended["fitState"], "unknown")) {
            _errorCode = Err.ACTIVITY_RESULT_UNKNOWN;
        } else if (Model.sameString(ended["fitState"], "discard_failed")) {
            _errorCode = Err.ACTIVITY_DISCARD_FAILED;
        } else {
            _errorCode = Err.NONE;
        }
        return true;
    }

    public function prepareWorkoutStart(templateId as String, now as Number) as Boolean {
        // From here until the workout is over no sync runs (a pivot would swap the routines).
        _sync.pauseForWorkout();
        var prepared = prepareStart(templateId, now);
        if (!prepared) {
            _sync.resumeAfterFailedStart();
        }
        return prepared;
    }

    // The routine that replaced a synced one which a pivot removed after the list was shown.
    private function successorRoutine(oldId as String) as Dictionary? {
        var old = _store.peekRoutine(oldId);
        if (old == null) {
            return null;
        }
        var same = [];
        var days = routineDays();
        for (var i = 0; i < days.size(); i++) {
            if (Model.sameString((days[i] as Dictionary)["programId"], old["programId"])) {
                same.add(days[i]);
            }
        }
        var id = Catalog.findRoutineId(same, old["week"] as Number, old["dayInWeek"] as Number);
        return id == null ? null : loadRoutine(id as String);
    }

    private function prepareStart(templateId as String, now as Number) as Boolean {
        if (_pendingStartRoutine != null || _pendingStartSession != null) {
            _errorCode = Err.WORKOUT_IS_ALREADY_STARTING;
            return false;
        }
        if (hasActiveSession() || hasPendingFinalization() || _activeUnsupported || _activeCorrupt) {
            _errorCode = _activeUnsupported ? Err.UPDATE_APP_TO_RESUME :
                (_activeCorrupt ? Err.SAVED_WORKOUT_IS_DAMAGED : Err.WORKOUT_CANNOT_START);
            return false;
        }
        // A damaged queue must not brick workouts; it is reset when the workout is finalized.
        var queued = _store.loadUploadQueue();
        if (queued != null && queued.size() >= QueueLimits.MAX_PENDING_UPLOADS) {
            _errorCode = Err.UPLOAD_QUEUE_FULL;
            return false;
        }
        _errorCode = queued == null ? Err.UPLOAD_QUEUE_DAMAGED : Err.NONE;
        _sync.clearNotice();
        var config = readConfig();
        if (config == null) {
            return false;
        }
        var routine = containsId(config["routineIds"] as Array, templateId) ?
            loadRoutine(templateId) : successorRoutine(templateId);
        if (routine == null) {
            _errorCode = Err.ROUTINE_NOT_FOUND;
            return false;
        }
        if (((routine as Dictionary)["entries"] as Array).size() == 0) {
            _errorCode = Err.ROUTINE_HAS_NO_EXERCISES;
            return false;
        }
        // The last weights are read in the next callback (continueWorkoutStart).
        dropLastCache();
        _pendingStartRoutine = routine;
        _pendingStartSequence = config["nextSessionSeq"] as Number;
        _pendingStartNow = now;
        _startSequenceReserved = false;
        return true;
    }

    // Between prepare and reserve: true when this call read a record (call again from a new
    // callback). The last-weights cache, and one history record per call when it must be rebuilt.
    public function continueWorkoutStart() as Boolean {
        if (_pendingStartRoutine == null) {
            return false;
        }
        if (!_lastCacheRead) {
            readLastCache();
        } else if (_rebuildAt >= 0) {
            rebuildStep();
        } else {
            return false;
        }
        return true;
    }

    public function reserveWorkoutStart() as Boolean {
        if (_pendingStartRoutine == null || _startSequenceReserved) {
            _errorCode = Err.WORKOUT_COULD_NOT_BE_CREATED;
            cancelWorkoutStart();
            return false;
        }
        // Re-read the config: a routine sync may have replaced it since prepareWorkoutStart.
        var config = readConfig();
        var sequence = config == null ? 0 : (config as Dictionary)["nextSessionSeq"] as Number;
        if (config == null || sequence != _pendingStartSequence) {
            _errorCode = Err.COULD_NOT_RESERVE_WORKOUT_ID;
            cancelWorkoutStart();
            return false;
        }
        while (continueWorkoutStart()) {
        }
        var routine = _pendingStartRoutine as Dictionary;
        var sessionConfig = withPrefs(config as Dictionary);
        sessionConfig["routines"] = [routine];
        var candidate = Catalog.createSession(routine["id"] as String,
            "session-" + sequence.toString(), sequence, _pendingStartNow, _lastCache, sessionConfig);
        dropLastCache();
        if (candidate == null) {
            _errorCode = Err.WORKOUT_COULD_NOT_BE_CREATED;
            cancelWorkoutStart();
            return false;
        }
        var nextConfig = SessionLogic.copyDictionary(config as Dictionary);
        nextConfig["nextSessionSeq"] = sequence + 1;
        if (!writeConfig(nextConfig)) {
            _errorCode = Err.COULD_NOT_RESERVE_WORKOUT_ID;
            cancelWorkoutStart();
            return false;
        }
        _pendingStartRoutine = null;
        _pendingStartSession = candidate as Dictionary;
        _startSequenceReserved = true;
        _errorCode = Err.NONE;
        return true;
    }

    public function commitWorkoutStart(now as Number) as Boolean {
        if (_pendingStartSession == null || !_startSequenceReserved) {
            _errorCode = Err.WORKOUT_COULD_NOT_BE_CREATED;
            cancelWorkoutStart();
            return false;
        }
        var fresh = _pendingStartSession as Dictionary;
        fresh["startedAt"] = now;
        var clock = WorkoutClock.start(now);
        var clockKeys = clock.keys();
        for (var i = 0; i < clockKeys.size(); i++) {
            fresh[clockKeys[i]] = clock[clockKeys[i]];
        }
        fresh["timedRun"] = null;
        // Read here only: the session's own state decides from now on.
        var record = Prefs.saveGarminActivity();
        fresh["fitState"] = record ? "recording" : "off";
        fresh["fitSegments"] = 0;
        fresh["fitUnknownSegments"] = 0;
        _fitSavedInMemory = false;
        _historySaved = false;
        _cacheSaved = false;
        _pendingHistory = null;
        _pendingRecorderState = null;
        if (record && !_recorder.start(fresh["templateName"] as String)) {
            _errorCode = Err.ACTIVITY_RECORDING_FAILED_TO_START;
            cancelWorkoutStart();
            return false;
        }
        if (!commit(fresh)) {
            if (!_recorder.discard()) {
                _errorCode = Err.ACTIVITY_DISCARD_FAILED;
            }
            cancelWorkoutStart();
            return false;
        }
        cancelWorkoutStart();
        _sync.live().started(fresh);
        return true;
    }

    public function cancelWorkoutStart() as Void {
        _pendingStartRoutine = null;
        dropLastCache();
        _pendingStartSession = null;
        _startSequenceReserved = false;
        // Does nothing when the workout did start.
        _sync.resumeAfterFailedStart();
    }

    public function addSet(entryId as String) as Boolean {
        if (!isWorkoutRunning()) {
            return false;
        }
        var candidate = SessionLogic.addSet(_session as Dictionary, entryId);
        return candidate != null && commit(candidate as Dictionary);
    }

    public function updateDraft(entryId as String, slot as Number, field as String, value as Number) as Boolean {
        if (!isWorkoutRunning()) {
            return false;
        }
        var candidate = SessionLogic.updateDraft(_session as Dictionary, entryId, slot, field, value);
        if (candidate == null) {
            return false;
        }
        // Edits before Liftosaur's ids are known count as the lifter's own too.
        if (Prefs.liveSync() == 2) {
            SessionLogic.markOwn(candidate as Dictionary, entryId, slot, field);
        }
        // UP/DOWN edits stay in memory; any later commit includes them, else the timer saves them.
        _session = candidate;
        scheduleDraftFlush();
        return true;
    }

    private function scheduleDraftFlush() as Void {
        _draftDirty = true;
        _draftTimer.stop();
        _draftTimer.start(method(:flushDraft), 2000, false);
    }

    // Timer target and app-stop hook: persists pending draft edits once.
    public function flushDraft() as Void {
        _draftTimer.stop();
        if (_draftDirty && isWorkoutRunning()) {
            commit(_session as Dictionary);
        }
    }

    public function hasPendingDraft() as Boolean {
        return _draftDirty;
    }

    public function noteSyncMs(ms as Number) as Void {
        _syncMs = ms;
    }

    public function setNotice(text as String) as Void {
        _sync.setNotice(text);
    }

    // Settings → Diagnostics text.
    public function diagnostics() as String {
        // Version, watch, stopped-in step, last sync and upload reason, then the timings.
        var upload = LiftosaurLogic.loadUploadProblem();
        var hook = LiftosaurLogic.loadHookProblem();
        var live = _sync.live().diagnostics();
        return Breadcrumb.summary(LiftosaurLogic.loadSyncProblem()) +
            (live == null ? "" : " · " + (live as String)) +
            (upload == null ? "" : " · Last upload: " + (upload as String)) +
            (hook == null ? "" : " · Webhook: " + (hook as String)) + " · " +
            "Max commit " + _maxCommitMs.toString() + " ms · Parse " +
            (_syncMs < 0 ? "n/a" : _syncMs.toString() + " ms") + " · Free " +
            (System.getSystemStats().freeMemory / 1024).toString() + " KB";
    }

    public function completeDraft(entryId as String, slot as Number, now as Number) as Boolean {
        if (!isWorkoutRunning()) {
            return false;
        }
        var session = _session as Dictionary;
        var index = SessionLogic.exerciseIndex(session, entryId);
        if (index < 0) {
            return false;
        }
        var exercise = (session["exercises"] as Array)[index] as Dictionary;
        var found = Model.slotAt(exercise, slot);
        if (found == null) {
            return false;
        }
        var draft = (found as Dictionary)["draft"] as Dictionary;
        if (Model.sameString(exercise["loadType"], "timed")) {
            var run = session["timedRun"];
            if (run instanceof Dictionary && Model.sameString(run["entryId"], entryId) &&
                run["slot"] == slot) {
                return completeTimed(entryId, slot, now);
            }
            if (draft["measuredSec"] instanceof Number && draft["measuredSec"] > 0) {
                return completeTimed(entryId, slot, now);
            }
        }
        var candidate = SessionLogic.completeSet(session, entryId, slot, draft, now);
        if (candidate == null || !commit(candidate as Dictionary)) {
            return false;
        }
        recordSetLap(entryId, slot);
        return true;
    }

    public function correctSet(entryId as String, slot as Number, actual as Dictionary, now as Number) as Boolean {
        if (!isWorkoutRunning()) {
            return false;
        }
        var candidate = SessionLogic.correctSet(_session as Dictionary, entryId, slot, actual, now);
        if (candidate == null || !commit(candidate as Dictionary)) {
            return false;
        }
        recordSetLap(entryId, slot);  // corrected values: a later lap for the same set supersedes the earlier one
        return true;
    }

    public function undoSet(entryId as String, slot as Number) as Boolean {
        if (!isWorkoutRunning()) {
            return false;
        }
        var candidate = SessionLogic.undoSet(_session as Dictionary, entryId, slot);
        if (candidate == null) {
            return false;
        }
        var retract = lapFor(entryId, slot);  // read before the set is cleared
        if (!commit(candidate as Dictionary)) {
            return false;
        }
        if (retract != null) {
            (retract as Dictionary)["void"] = 1;
            _recorder.recordSet(retract);
        }
        return true;
    }

    public function skipWarmups(entryId as String) as Boolean {
        if (!isWorkoutRunning()) {
            return false;
        }
        var candidate = SessionLogic.skipWarmups(_session as Dictionary, entryId);
        return candidate != null && commit(candidate as Dictionary);
    }

    public function closeExercise(entryId as String, closed as Boolean) as Boolean {
        if (!isWorkoutRunning()) {
            return false;
        }
        var candidate = SessionLogic.closeExercise(_session as Dictionary, entryId, closed);
        return candidate != null && commit(candidate as Dictionary);
    }

    public function finish(outcome as String, now as Number) as Boolean {
        if (hasPendingFinalization()) {
            _errorCode = Err.WORKOUT_IS_ALREADY_FINISHING;
            return false;
        }
        if (!hasActiveSession()) {
            _errorCode = Err.NO_ACTIVE_WORKOUT;
            return false;
        }
        if (!Model.sameString(outcome, "completed") && !Model.sameString(outcome, "aborted")) {
            return false;
        }
        if (!persistPendingRecorderState()) {
            return false;
        }
        var candidate = SessionLogic.copyDictionary(_session as Dictionary);
        var run = candidate["timedRun"];
        if (run instanceof Dictionary) {
            var pausedTimed = SessionLogic.pauseTimed(candidate, run["entryId"] as String,
                run["slot"] as Number, now);
            if (pausedTimed == null) {
                return false;
            }
            candidate = pausedTimed as Dictionary;
        }
        var totals = SessionLogic.totals(candidate);
        if (Model.sameString(outcome, "completed") && totals["done"] == 0) {
            _errorCode = Err.LOG_A_SET_BEFORE_SAVING;
            return false;
        }
        candidate["status"] = "finalizing";
        candidate["finishOutcome"] = outcome;
        var skipped = false;
        var exercises = candidate["exercises"] as Array;
        for (var i = 0; i < exercises.size(); i++) {
            var exercise = exercises[i] as Dictionary;
            if (exercise["closedEarly"] == true &&
                SessionLogic.completedCount(exercise) < exercise["plannedSetCount"]) {
                skipped = true;
                break;
            }
        }
        candidate["completionKind"] = Model.sameString(outcome, "aborted") ? null :
            (totals["done"] == totals["planned"] && !skipped ? "full" : "partial");
        candidate["endedAt"] = now;
        candidate["elapsedSec"] = WorkoutClock.elapsed(candidate, now);
        candidate["activeSec"] = WorkoutClock.active(candidate, now);
        candidate["rest"] = null;
        if (Model.sameString(candidate["fitState"], "off")) {
            // Nothing was recorded, so there is nothing to save or discard.
        } else if (Model.sameString(outcome, "completed")) {
            candidate["fitState"] = _recorder.hasSession() ? "saving" :
                (candidate["fitSegments"] instanceof Number && candidate["fitSegments"] > 0 ?
                    "segment_saved" : "unknown");
        } else if (_recorder.hasSession()) {
            // The recorder is discarded in advanceFinalization, after this commit is durable.
            candidate["fitState"] = "discarding";
        }
        if (!commit(candidate)) {
            return false;
        }
        _sync.live().finishing();
        _liveRecord = null;
        _liveSaved = false;
        _historySaved = false;
        _cacheSaved = false;
        _historyAlreadyWritten = false;
        _job = null;
        _jobMade = false;
        dropLastCache();
        return true;
    }

    public function canRetryActivitySave() as Boolean {
        return _pendingHistory != null || (_session != null &&
            Model.sameString(_session["status"], "completed") &&
            Model.sameString(_session["fitState"], "failed") && _recorder.hasSession());
    }

    public function retryActivitySave() as Boolean {
        if (!canRetryActivitySave()) {
            return false;
        }
        if (_pendingHistory != null) {
            var target = historySlot(_pendingHistory as Dictionary);
            if (target < 0 || !_store.commitPair("history" + target.toString(),
                SessionLogic.archivedSession(_pendingHistory as Dictionary))) {
                _errorCode = Err.ACTIVITY_SAVED_HISTORY_UPDATE_FAILED;
                return false;
            }
            _session = _pendingHistory;
            _pendingHistory = null;
            _errorCode = Err.NONE;
            return true;
        }
        if (!saveRecording()) {
            _errorCode = Err.ACTIVITY_SAVE_FAILED;
            return false;
        }
        var ended = SessionLogic.copyDictionary(_session as Dictionary);
        var count = ended["fitSegments"] instanceof Number ? ended["fitSegments"] as Number : 0;
        ended["fitSegments"] = count + 1;
        ended["fitState"] = "saved";
        var target = historySlot(ended);
        if (target < 0 || !_store.commitPair("history" + target.toString(),
            SessionLogic.archivedSession(ended))) {
            _pendingHistory = ended;
            _fitSavedInMemory = true;
            _errorCode = Err.ACTIVITY_SAVED_HISTORY_UPDATE_FAILED;
            return false;
        }
        _fitSavedInMemory = true;
        _session = ended;
        _errorCode = Err.NONE;
        return true;
    }

    public function keepLocalLogAndCloseActivity() as Boolean {
        if (_session == null || !Model.sameString(_session["status"], "completed") ||
            (!Model.sameString(_session["fitState"], "failed") &&
             !Model.sameString(_session["fitState"], "unknown"))) {
            return false;
        }
        if (_recorder.hasSession() && !_recorder.discard()) {
            _errorCode = Err.ACTIVITY_DISCARD_FAILED;
            return false;
        }
        return true;
    }
}
