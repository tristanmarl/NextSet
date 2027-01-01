import Toybox.Application;
import Toybox.Lang;

module QueueLimits {
    const MAX_PENDING_UPLOADS = 4;
    const MAX_RETIRED_UPLOADS = 8;
}

class Store {
    private var _badRecord as Boolean = false;
    private var _futureRecord as Boolean = false;
    private var _recoveredRecord as Boolean = false;

    public function readKey(key as String) as Object? {
        return Application.Storage.getValue(key);
    }

    public function writeKey(key as String, value as Object) as Void {
        Application.Storage.setValue(key, value);
    }

    // Ordered ids of the routines stored under routine.<id>; ids are lowercase letters, digits, "-".
    private function validRoutineIds(value as Object?, allowEmpty as Boolean) as Boolean {
        if (!(value instanceof Array) || (!allowEmpty && (value as Array).size() < 1) ||
            (value as Array).size() > Model.MAX_TEMPLATES) {
            return false;
        }
        var ids = value as Array;
        for (var i = 0; i < ids.size(); i++) {
            if (!Model.validId(ids[i])) {
                return false;
            }
            for (var j = 0; j < i; j++) {
                if (Model.sameString(ids[j], ids[i])) {
                    return false;
                }
            }
        }
        return true;
    }

    private function validConfig(payload as Dictionary) as Boolean {
        var version = payload["schemaVersion"];
        if (version instanceof Number && version > 4) {
            _futureRecord = true;
            return false;
        }
        if ((version != null && !(version instanceof Number)) ||
            !Model.inRange(payload["nextSessionSeq"], 1, 2147483647, false)) {
            return false;
        }
        if (version != 4) {
            // An older schema is a readable record; SessionController starts fresh from defaults.
            return true;
        }
        if ((payload["settings"] != null && !(payload["settings"] instanceof Dictionary)) ||
            (payload["incrementOverrides"] != null &&
             !(payload["incrementOverrides"] instanceof Dictionary)) ||
            !validRoutineIds(payload["routineIds"], true) ||
            !Model.inRange(payload["routineSyncSeq"], 0, 2147483647, false) ||
            !Model.validText(payload["programId"], 64, true) ||
            !Model.validText(payload["programName"], 64, true) ||
            !Model.validText(payload["nextRoutineId"], 40, true)) {
            return false;
        }
        if (payload["settings"] instanceof Dictionary) {
            var settings = payload["settings"] as Dictionary;
            if ((settings["defaultRestSec"] != null &&
                 !Model.inRange(settings["defaultRestSec"], 0, Model.MAX_REST_SEC, false)) ||
                (settings["vibrationEnabled"] != null &&
                 !(settings["vibrationEnabled"] instanceof Boolean))) {
                return false;
            }
        }
        return true;
    }

    private function validUploadQueue(payload as Dictionary) as Boolean {
        var ids = payload["ids"];
        var retired = payload["retired"];
        if (!(ids instanceof Array) || (ids as Array).size() > QueueLimits.MAX_PENDING_UPLOADS ||
            (retired != null && (!(retired instanceof Array) ||
                (retired as Array).size() > QueueLimits.MAX_RETIRED_UPLOADS))) {
            return false;
        }
        var rows = ids as Array;
        for (var i = 0; i < rows.size(); i++) {
            if (!Model.validId(rows[i])) {
                return false;
            }
            for (var j = 0; j < i; j++) {
                if (Model.sameString(rows[i], rows[j])) {
                    return false;
                }
            }
        }
        if (retired instanceof Array) {
            var done = retired as Array;
            for (var i = 0; i < done.size(); i++) {
                if (!Model.validId(done[i])) {
                    return false;
                }
                for (var j = 0; j < i; j++) {
                    if (Model.sameString(done[i], done[j])) {
                        return false;
                    }
                }
            }
        }
        return true;
    }

    private function validRoutineSync(payload as Dictionary) as Boolean {
        var phase = payload["phase"];
        var days = payload["days"];
        var weeks = payload["weeks"];
        var routineIds = payload["routineIds"];
        if (!Model.inRange(payload["sequence"], 1, 2147483647, false) ||
            !(phase instanceof String) ||
            !(Model.sameString(phase, Liftosaur.PHASE_PROGRAM) || Model.sameString(phase, Liftosaur.PHASE_NEXT) ||
              Model.sameString(phase, Liftosaur.PHASE_DAYS) || Model.sameString(phase, Liftosaur.PHASE_FIRST) ||
              Model.sameString(phase, Liftosaur.PHASE_WEEK) || Model.sameString(phase, Liftosaur.PHASE_PROBE) ||
              Model.sameString(phase, Liftosaur.PHASE_PROBED)) ||
            !Model.inRange(payload["index"], 0, Model.MAX_TEMPLATES, false) ||
            (days != null && (!(days instanceof Array) ||
                (days as Array).size() > Model.MAX_PROGRAM_DAYS ||
                (Model.sameString(phase, Liftosaur.PHASE_DAYS) &&
                    (days as Array).size() > Model.MAX_TEMPLATES))) ||
            !validRoutineIds(routineIds, true)) {
            return false;
        }
        // No program yet (first request pending), program id only (week known, name not yet; a
        // retired phase), or both (every later phase).
        var noProgram = Model.sameString(phase, Liftosaur.PHASE_PROGRAM) ||
            Model.sameString(phase, Liftosaur.PHASE_FIRST);
        var weekOnly = Model.sameString(phase, Liftosaur.PHASE_WEEK);
        if (noProgram && (payload["programId"] != null || payload["programName"] != null)) {
            return false;
        }
        if (weekOnly && (!Model.validNonblankText(payload["programId"], 64) ||
            payload["programName"] != null || payload["nextWeek"] == null ||
            payload["nextDay"] == null)) {
            return false;
        }
        var probing = Model.sameString(phase, Liftosaur.PHASE_PROBE) ||
            Model.sameString(phase, Liftosaur.PHASE_PROBED);
        if (probing && (payload["nextWeek"] == null || payload["nextDay"] == null || days != null)) {
            return false;
        }
        if (!noProgram && !weekOnly && (!Model.validNonblankText(payload["programId"], 64) ||
            !Model.validNonblankText(payload["programName"], 64))) {
            return false;
        }
        if (weeks != null) {
            // Day names by week (index 0 = week 1); coordinates are implied by position.
            if (!(weeks instanceof Array) || (weeks as Array).size() > Model.MAX_PROGRAM_WEEKS ||
                !Model.sameString(phase, Liftosaur.PHASE_NEXT)) {
                return false;
            }
            var total = 0;
            for (var w = 0; w < (weeks as Array).size(); w++) {
                var names = (weeks as Array)[w];
                if (!(names instanceof Array)) {
                    return false;
                }
                total += (names as Array).size();
                if (total > Model.MAX_PROGRAM_DAYS) {
                    return false;
                }
                for (var n = 0; n < (names as Array).size(); n++) {
                    if (!Model.validNonblankText((names as Array)[n], 64)) {
                        return false;
                    }
                }
            }
        }
        if (days instanceof Array) {
            var rows = days as Array;
            for (var i = 0; i < rows.size(); i++) {
                if (!(rows[i] instanceof Dictionary)) {
                    return false;
                }
                var day = rows[i] as Dictionary;
                if (!Model.inRange(day["week"], 1, 1000, false) ||
                    !Model.inRange(day["dayInWeek"], 1, 1000, false) ||
                    !Model.validNonblankText(day["name"], 64)) {
                    return false;
                }
                for (var j = 0; j < i; j++) {
                    var prior = rows[j] as Dictionary;
                    if (prior["week"] == day["week"] &&
                        prior["dayInWeek"] == day["dayInWeek"]) {
                        return false;
                    }
                }
            }
        }
        if ((payload["nextWeek"] != null || payload["nextDay"] != null) &&
            (!Model.inRange(payload["nextWeek"], 1, 1000, false) ||
                !Model.inRange(payload["nextDay"], 1, 1000, false))) {
            return false;
        }
        if (!Model.inRange(payload["skipCount"], 0, Model.MAX_PROGRAM_DAYS, true) ||
            !Model.validText(payload["skipNote"], 80, true)) {
            return false;
        }
        // Skipped days (no exercises, or not supported) advance the index without a routine id.
        return (days == null || payload["index"] <= (days as Array).size()) &&
            (routineIds as Array).size() <= payload["index"];
    }

    private function validPayload(domain as String, payload as Dictionary) as Boolean {
        if (domain.length() > 8 && Model.sameString(domain.substring(0, 8), "routine.")) {
            return Catalog.validRoutine(payload) && Model.validNonblankText(payload["name"], Model.MAX_DAY_NAME_BYTES);
        }
        if (Model.sameString(domain, "config")) {
            return validConfig(payload);
        }
        if (Model.sameString(domain, "uploadq")) {
            return validUploadQueue(payload);
        }
        if (Model.sameString(domain, "rsync")) {
            return validRoutineSync(payload);
        }
        if (Model.sameString(domain, "apikey")) {
            return Model.validNonblankText(payload["key"], 128);
        }
        if (Model.sameString(domain, "device")) {
            return Model.validId(payload["id"]);
        }
        if (domain.length() > 7 && Model.sameString(domain.substring(0, 7), "upload.")) {
            var id = domain.substring(7, domain.length());
            return Model.validId(id) && Model.sameString(payload["sessionId"], id) &&
                Model.validUpload(payload);
        }
        if (Model.sameString(domain, "active")) {
            return Model.validStoredSession(payload, false);
        }
        if (Model.sameString(domain, "last")) {
            return LastPerformance.validCache(payload);
        }
        for (var i = 0; i < 4; i++) {
            if (Model.sameString(domain, "history" + i.toString())) {
                return Model.validStoredSession(payload, true);
            }
        }
        return true;
    }

    // Records validated since launch: "domain.generation" -> rev. A commit or delete drops the
    // entry, so an unchanged generation is validated once per launch.
    private var _validated as Dictionary = {};
    // Revisions of the generations seen or written in this launch ("domain.a" -> rev, 0 = no
    // record), filled by the first read or write of a domain so commitPair never reads the old
    // envelopes back (each one briefly doubles the payload in memory). Only clean outcomes are
    // cached (a valid envelope or no key); a damaged or newer-version record is read again so its
    // flag is raised every time. A delete or a failed write drops the domain's entries.
    private var _revs as Dictionary = {};

    public function forgetRevisions(domain as String) as Void {
        _revs.remove(domain + ".a");
        _revs.remove(domain + ".b");
    }

    private function readGeneration(domain as String, generation as String) as Dictionary? {
        return usable(domain, generation, readEnvelope(domain, generation));
    }

    // The envelope with a payload that may be used (null: none, or the payload is rejected).
    private function usable(domain as String, generation as String,
                            record as Dictionary?) as Dictionary? {
        if (record == null) {
            return null;
        }
        var payload = record["payload"] as Dictionary;
        if (Model.sameString(domain, "last")) {
            var cleanCache = LastPerformance.sanitizeCache(payload);
            if (cleanCache.keys().size() != payload.keys().size()) {
                // A bad prefill entry is isolated; valid exercise entries stay usable.
                _badRecord = true;
            }
            record["payload"] = cleanCache;
            return record;
        }
        var key = domain + "." + generation;
        if (_validated[key] == record["rev"]) {
            return record;
        }
        if (!validPayload(domain, payload)) {
            _badRecord = true;
            return null;
        }
        _validated[key] = record["rev"];
        return record;
    }

    // The payload of the newer generation. Only that one is validated (a heavy record takes a
    // large share of the watchdog budget); the older one is validated when the newer is unusable.
    public function loadPair(domain as String) as Dictionary? {
        _badRecord = false;
        _futureRecord = false;
        _recoveredRecord = false;
        // Both revisions known (both envelopes were clean): read only the newer one first, so a
        // load holds one stored copy, not two.
        var ra = _revs[domain + ".a"];
        var rb = _revs[domain + ".b"];
        var known = ra instanceof Number && rb instanceof Number;
        var a = null;
        var b = null;
        var aFirst = true;
        var otherAbsent = false;
        if (known) {
            aFirst = (ra as Number) >= (rb as Number);
            otherAbsent = (aFirst ? rb : ra) == 0;
        } else {
            a = readEnvelope(domain, "a");
            b = readEnvelope(domain, "b");
            aFirst = b == null || (a != null && a["rev"] >= b["rev"]);
            otherAbsent = (aFirst ? b : a) == null;
        }
        var first = aFirst ? "a" : "b";
        var record = usable(domain, first,
            known ? readEnvelope(domain, first) : (aFirst ? a : b) as Dictionary?);
        if (record != null) {
            _recoveredRecord = otherAbsent;
            return record["payload"] as Dictionary;
        }
        var second = aFirst ? "b" : "a";
        record = usable(domain, second,
            known ? readEnvelope(domain, second) : (aFirst ? b : a) as Dictionary?);
        if (record == null) {
            return null;
        }
        _recoveredRecord = true;
        return record["payload"] as Dictionary;
    }

    // The lower valid generation is retained as the config fallback after an atomic routine pivot.
    public function loadOlderPair(domain as String) as Dictionary? {
        _badRecord = false;
        _futureRecord = false;
        _recoveredRecord = false;
        var a = readGeneration(domain, "a");
        var b = readGeneration(domain, "b");
        if (a == null || b == null || a["rev"] == b["rev"]) {
            return null;
        }
        return (a["rev"] < b["rev"] ? a : b)["payload"] as Dictionary;
    }

    public function loadUploadQueue() as Array? {
        var payload = loadPair("uploadq");
        if (payload == null) {
            return hasCorruptRecord() || hasUnsupportedRecord() ? null : [];
        }
        if (hasUnsupportedRecord()) {
            return null;
        }
        return payload["ids"] as Array;
    }

    public function loadRoutineSync() as Dictionary? {
        var payload = loadPair("rsync");
        return hasCorruptRecord() || hasUnsupportedRecord() ? null : payload;
    }

    public function saveUploadQueue(ids as Array) as Boolean {
        var current = loadPair("uploadq");
        if (hasUnsupportedRecord() || hasCorruptRecord()) {
            return false;
        }
        var retired = current == null || !(current["retired"] instanceof Array) ? [] :
            (current["retired"] as Array).slice(0, null);
        if (!commitPair("uploadq", {"ids" => ids, "retired" => retired})) {
            return false;
        }
        cleanupRetiredUploads();
        return true;
    }

    public function removeUploadFromQueue(id as String) as Boolean {
        var current = loadPair("uploadq");
        if (hasUnsupportedRecord() || hasCorruptRecord()) {
            return false;
        }
        var ids = current == null ? [] : (current["ids"] as Array).slice(0, null);
        var retired = current == null || !(current["retired"] instanceof Array) ? [] :
            (current["retired"] as Array).slice(0, null);
        var older = loadOlderPair("uploadq");
        if (hasUnsupportedRecord() || hasCorruptRecord()) {
            return false;
        }
        if (older != null && older["retired"] instanceof Array) {
            var oldRetired = older["retired"] as Array;
            for (var i = 0; i < oldRetired.size(); i++) {
                if (!contains(retired, oldRetired[i])) {
                    retired.add(oldRetired[i]);
                }
            }
        }
        var kept = [];
        for (var i = 0; i < ids.size(); i++) {
            if (!Model.sameString(ids[i], id)) {
                kept.add(ids[i]);
            }
        }
        if (!contains(retired, id)) {
            if (retired.size() >= QueueLimits.MAX_RETIRED_UPLOADS) {
                cleanupRetiredUploads();
                return false;
            }
            retired.add(id);
        }
        if (!commitPair("uploadq", {"ids" => kept, "retired" => retired})) {
            return false;
        }
        cleanupRetiredUploads();
        return true;
    }

    // Small bounded map of finished uploads (newest 8) so History can show the outcome after the
    // queue has retired the job.
    public function loadUploadStatus() as Dictionary {
        var payload = loadPair("upstatus");
        var map = payload != null && payload["map"] instanceof Dictionary ?
            payload["map"] as Dictionary : {};
        var result = {};
        var keys = map.keys();
        for (var i = 0; i < keys.size(); i++) {
            result[keys[i]] = map[keys[i]];
        }
        return result;
    }

    public function markUploadStatus(id as String, state as String) as Void {
        var payload = loadPair("upstatus");
        var order = (payload != null && payload["order"] instanceof Array ?
            (payload["order"] as Array).slice(0, null) : []) as Array;
        var map = loadUploadStatus();
        if (!map.hasKey(id)) {
            order.add(id);
        }
        map[id] = state;
        while (order.size() > 8) {
            map.remove(order[0]);
            order = order.slice(1, null);
        }
        commitPair("upstatus", {"order" => order, "map" => map});
    }

    // Escape hatch for a damaged queue: drops the manifest and every upload record it lists.
    // Local workout history is untouched.
    public function clearUploadQueue(deleteJobs as Boolean) as Void {
        if (deleteJobs) {
            var found = [loadPair("uploadq"), loadOlderPair("uploadq")];
            for (var i = 0; i < found.size(); i++) {
                var payload = found[i];
                var lists = payload == null ? [] : [payload["ids"], payload["retired"]];
                for (var l = 0; l < lists.size(); l++) {
                    if (!(lists[l] instanceof Array)) {
                        continue;
                    }
                    var ids = lists[l] as Array;
                    for (var j = 0; j < ids.size(); j++) {
                        if (Model.validId(ids[j])) {
                            deleteUpload(ids[j] as String);
                        }
                    }
                }
            }
        }
        deletePair("uploadq");
    }

    private function contains(values as Array, value as Object?) as Boolean {
        for (var i = 0; i < values.size(); i++) {
            if (Model.sameString(values[i], value)) {
                return true;
            }
        }
        return false;
    }

    private function cleanupRetiredUploads() as Void {
        var latest = loadPair("uploadq");
        if (hasUnsupportedRecord() || hasCorruptRecord() || latest == null) {
            return;
        }
        var older = loadOlderPair("uploadq");
        if (hasUnsupportedRecord() || hasCorruptRecord()) {
            return;
        }
        var active = (latest["ids"] as Array).slice(0, null);
        if (older != null && older["ids"] instanceof Array) {
            var oldIds = older["ids"] as Array;
            for (var i = 0; i < oldIds.size(); i++) {
                if (!contains(active, oldIds[i])) {
                    active.add(oldIds[i]);
                }
            }
        }
        var retired = latest["retired"] instanceof Array ? latest["retired"] as Array : [];
        var kept = [];
        for (var i = 0; i < retired.size(); i++) {
            var id = retired[i] as String;
            if (contains(active, id)) {
                kept.add(id);
            } else {
                deleteUpload(id);
            }
        }
        if (kept.size() != retired.size()) {
            // Advance the second queue generation too; the older one may still hold only retired ids.
            commitPair("uploadq", {"ids" => latest["ids"], "retired" => kept});
        }
    }

    public function loadUpload(id as String) as Dictionary? {
        return loadPair("upload." + id);
    }

    public function loadDeviceId() as String? {
        var payload = loadPair("device");
        if (payload == null || hasUnsupportedRecord() || hasCorruptRecord() ||
            !Model.validId(payload["id"])) {
            return null;
        }
        return payload["id"] as String;
    }

    // The Liftosaur key lives in the app property "liftosaurKey", which the phone settings write
    // too. Properties reach the disk only when the app stops, so the "apikey" domain (the only
    // place up to 0.6.x) keeps a safety copy until a later launch finds a key in the property.
    // The copy of a saved key also holds "over", what the property held before: a property still
    // (or again) saying that has lost the newer key.
    private var _keyWritten as Boolean = false;

    // Seams for tests. null = the property cannot be read, "" = no key.
    public function readKeyProperty() as String? {
        return Prefs.apiKey();
    }

    public function writeKeyProperty(key as String) as Boolean {
        return Prefs.setApiKey(key);
    }

    // True when the property holds the key now (read back).
    private function fillKeyProperty(key as String) as Boolean {
        if (!writeKeyProperty(key) || !Model.sameString(readKeyProperty(), key)) {
            return false;
        }
        _keyWritten = true;
        return true;
    }

    private function loadKeyCopy() as Dictionary? {
        var payload = loadPair("apikey");
        return payload == null || hasUnsupportedRecord() || hasCorruptRecord() ||
            !Model.validNonblankText(payload["key"], 128) ? null : payload;
    }

    public function loadApiKey() as String? {
        var raw = readKeyProperty();
        var key = LiftosaurLogic.cleanKey(raw);
        var payload = loadKeyCopy();
        if (payload == null) {
            return key;
        }
        var copy = payload["key"] as String;
        if (key != null) {
            var over = payload["over"];
            var same = Model.sameString(key, copy);
            if (!_keyWritten && !same && over instanceof String && Model.sameString(raw, over)) {
                fillKeyProperty(copy);
                return copy;
            }
            // Written in this launch and different now: changed on the phone, even back to "over".
            if (!_keyWritten || !same) {
                deletePair("apikey");
            }
            return key;
        }
        // Unreadable, or something that is no key: leave both alone and go on with the copy.
        if (raw == null || LiftosaurLogic.trim(raw as String).length() > 0) {
            return copy;
        }
        if (_keyWritten) {
            // Written and read back in this launch and empty now: cleared on the phone.
            deletePair("apikey");
            _keyWritten = false;
            return null;
        }
        if (!fillKeyProperty(copy)) {
            // A value that reads back differently must not win over the copy later.
            writeKeyProperty("");
        }
        return copy;
    }

    // Saved when either the property or the copy took it.
    public function saveApiKey(key as String) as Boolean {
        if (!Model.validNonblankText(key, 128)) {
            return false;
        }
        var before = readKeyProperty();
        var prior = loadKeyCopy();
        // Typed again in one launch: what is on disk is still what came before the first one.
        if (_keyWritten && prior != null && Model.sameString(before, prior["key"]) &&
            prior["over"] instanceof String) {
            before = prior["over"] as String;
        }
        var written = fillKeyProperty(key);
        if (!written) {
            // Only the copy holds the new key: loadApiKey must not take the property for newer.
            _keyWritten = false;
            before = readKeyProperty();
        }
        var payload = {"key" => key};
        if (before != null) {
            payload["over"] = before;
        }
        return commitPair("apikey", payload) || written;
    }

    public function deleteApiKey() as Boolean {
        _keyWritten = false;
        deletePair("apikey");
        return writeKeyProperty("");
    }

    public function saveDeviceId(id as String) as Boolean {
        return Model.validId(id) && commitPair("device", {"id" => id});
    }

    public function saveUpload(payload as Dictionary) as Boolean {
        return Model.validId(payload["sessionId"]) &&
            commitPair("upload." + (payload["sessionId"] as String), payload);
    }

    // As saveUpload, for a job that is valid by construction: loaded with loadUpload and changed
    // only in its state or error, or just returned by UploadLogic (which validated it).
    public function saveUploadChecked(payload as Dictionary) as Boolean {
        return Model.validId(payload["sessionId"]) &&
            commitPairChecked("upload." + (payload["sessionId"] as String), payload);
    }

    public function deleteUpload(id as String) as Void {
        deletePair("upload." + id);
    }

    public function hasUnsupportedRecord() as Boolean {
        return _futureRecord;
    }

    public function hasCorruptRecord() as Boolean {
        return _badRecord;
    }

    public function recoveredEarlierGeneration() as Boolean {
        return _recoveredRecord || _badRecord;
    }

    // Envelope-only read: returns rev (0 if missing/unusable) without validating the payload.
    private function readEnvelope(domain as String, generation as String) as Dictionary? {
        var raw = null;
        var revKey = domain + "." + generation;
        _revs.remove(revKey);
        try {
            raw = readKey(revKey);
        } catch (error) {
            _badRecord = true;
            return null;
        }
        if (raw == null) {
            _revs[revKey] = 0;
            return null;
        }
        if (!(raw instanceof Dictionary)) {
            _badRecord = true;
            return null;
        }
        var record = raw as Dictionary;
        if (record["v"] != 1) {
            if (record["v"] instanceof Number && record["v"] > 1) {
                _futureRecord = true;
            } else {
                _badRecord = true;
            }
            return null;
        }
        if (!(record["rev"] instanceof Number) || record["rev"] < 1 ||
            !(record["payload"] instanceof Dictionary)) {
            _badRecord = true;
            return null;
        }
        _revs[revKey] = record["rev"];
        return record;
    }

    // Revision of one generation from the cache; a miss reads the envelope once (0 = unusable).
    private function revisionOf(domain as String, generation as String) as Number {
        var known = _revs[domain + "." + generation];
        if (known instanceof Number) {
            return known as Number;
        }
        var record = readEnvelope(domain, generation);
        return record == null ? 0 : record["rev"] as Number;
    }

    // Newest valid-envelope generation's id, sessionSeq, templateId, endedAt and status, without validating the payload.
    // Returns null when nothing usable (or a non-session payload) is stored.
    public function peekSession(domain as String) as Dictionary? {
        _badRecord = false;
        _futureRecord = false;
        _recoveredRecord = false;
        var a = readEnvelope(domain, "a");
        var b = readEnvelope(domain, "b");
        var newest = a == null ? b : (b == null || a["rev"] >= b["rev"] ? a : b);
        if (newest == null) {
            return null;
        }
        var payload = newest["payload"] as Dictionary;
        if (!(payload["id"] instanceof String) || !(payload["sessionSeq"] instanceof Number)) {
            return null;
        }
        return {"id" => payload["id"], "sessionSeq" => payload["sessionSeq"],
            "templateId" => payload["templateId"], "endedAt" => payload["endedAt"],
            "status" => payload["status"]};
    }

    const PEEK_ROUTINE = 0;
    const PEEK_UPLOAD = 1;
    const PEEK_HISTORY = 2;

    // The fields a list shows, read from the newest generation that has them, without walking
    // the whole record; the record is validated when it is loaded for use. Null when nothing
    // usable is stored (hasCorruptRecord / hasUnsupportedRecord as after loadPair).
    private function peek(domain as String, kind as Number, id as String) as Dictionary? {
        _badRecord = false;
        _futureRecord = false;
        _recoveredRecord = false;
        var best = null;
        var bestRev = 0;
        var badRev = 0;
        for (var g = 0; g < 2; g++) {
            // One envelope at a time: a routine is large.
            var record = readEnvelope(domain, g == 0 ? "a" : "b");
            if (record == null) {
                continue;
            }
            var rev = record["rev"] as Number;
            var payload = record["payload"] as Dictionary;
            record = null;
            var summary = kind == PEEK_ROUTINE ? routineSummary(payload, id) :
                (kind == PEEK_UPLOAD ? uploadSummary(payload, id) : historySummary(payload));
            if (summary == null) {
                badRev = rev > badRev ? rev : badRev;
            } else if (best == null || rev > bestRev) {
                best = summary;
                bestRev = rev;
            }
        }
        if (badRev > bestRev) {
            _badRecord = true;
        }
        return best;
    }

    // {id, name, week, dayInWeek, programId, exercises (count), empty} of a stored routine.
    public function peekRoutine(id as String) as Dictionary? {
        return peek("routine." + id, PEEK_ROUTINE, id);
    }

    // {sessionId, state, lastError, name (of the workout)} of a stored upload job.
    public function peekUpload(id as String) as Dictionary? {
        return peek("upload." + id, PEEK_UPLOAD, id);
    }

    // What the History list shows of one workout, plus "domain" to load it by.
    public function peekHistory(domain as String) as Dictionary? {
        var summary = peek(domain, PEEK_HISTORY, "");
        if (summary != null) {
            summary["domain"] = domain;
        }
        return summary;
    }

    private function routineSummary(payload as Dictionary, id as String) as Dictionary? {
        var entries = payload["entries"];
        if (!Model.sameString(payload["id"], id) ||
            !Model.validNonblankText(payload["name"], Model.MAX_DAY_NAME_BYTES) ||
            !Model.inRange(payload["week"], 1, 1000, false) ||
            !Model.inRange(payload["dayInWeek"], 1, 1000, false) ||
            !Model.validProgramId(payload["programId"]) ||
            !(entries instanceof Array) || (entries as Array).size() > Model.MAX_ENTRIES) {
            return null;
        }
        var count = (entries as Array).size();
        return {"id" => id, "name" => payload["name"], "week" => payload["week"],
            "dayInWeek" => payload["dayInWeek"], "programId" => payload["programId"],
            "exercises" => count, "empty" => count == 0};
    }

    private function uploadSummary(payload as Dictionary, id as String) as Dictionary? {
        var routine = payload["routine"];
        var state = payload["state"];
        if (!Model.sameString(payload["sessionId"], id) || !(routine instanceof Dictionary) ||
            !Model.validNonblankText((routine as Dictionary)["name"], Model.MAX_DAY_NAME_BYTES) ||
            !(Model.sameString(state, Liftosaur.STATE_START) ||
              Model.sameString(state, Liftosaur.STATE_SETS) ||
              Model.sameString(state, Liftosaur.STATE_FINISH) ||
              Model.sameString(state, Liftosaur.STATE_BLOCKED) ||
              Model.sameString(state, Liftosaur.STATE_DONE)) ||
            !Model.validText(payload["lastError"], 48, true)) {
            return null;
        }
        return {"sessionId" => id, "state" => state, "lastError" => payload["lastError"],
            "name" => (routine as Dictionary)["name"]};
    }

    private function historySummary(payload as Dictionary) as Dictionary? {
        var exercises = payload["exercises"];
        var status = payload["status"];
        if (!Model.validId(payload["id"]) ||
            !Model.inRange(payload["sessionSeq"], 1, 2147483647, false) ||
            !(Model.sameString(status, "completed") || Model.sameString(status, "aborted")) ||
            !Model.validNonblankText(payload["templateName"], Model.MAX_DAY_NAME_BYTES) ||
            !Model.inRange(payload["endedAt"], 0, 2147483647, false) ||
            !(exercises instanceof Array) || (exercises as Array).size() < 1 ||
            (exercises as Array).size() > Model.MAX_ENTRIES) {
            return null;
        }
        // The counts of SessionLogic.totals.
        var done = 0;
        var planned = 0;
        for (var i = 0; i < (exercises as Array).size(); i++) {
            var exercise = (exercises as Array)[i];
            if (!(exercise instanceof Dictionary)) {
                return null;
            }
            var slots = (exercise as Dictionary)["slots"];
            var count = (exercise as Dictionary)["plannedSetCount"];
            if (!(slots instanceof Array) || (slots as Array).size() > Model.MAX_SETS ||
                !Model.inRange(count, 1, Model.MAX_SETS, false)) {
                return null;
            }
            var logged = 0;
            for (var s = 0; s < (slots as Array).size(); s++) {
                var slot = (slots as Array)[s];
                if (!(slot instanceof Dictionary)) {
                    return null;
                }
                if ((slot as Dictionary)["completed"] != null) {
                    logged++;
                }
            }
            done += logged;
            planned += (exercise as Dictionary)["closedEarly"] == true ? logged : count as Number;
        }
        return {"id" => payload["id"], "sessionSeq" => payload["sessionSeq"],
            "templateName" => payload["templateName"], "status" => status,
            "completionKind" => payload["completionKind"], "fitState" => payload["fitState"],
            "endedAt" => payload["endedAt"], "done" => done, "planned" => planned};
    }

    // Removes both generations of a domain (a leftover key is harmless, so failures are ignored).
    public function deletePair(domain as String) as Void {
        forgetRevisions(domain);
        var generations = ["a", "b"];
        for (var i = 0; i < generations.size(); i++) {
            _validated.remove(domain + "." + generations[i]);
            try {
                Application.Storage.deleteValue(domain + "." + generations[i]);
            } catch (error) {
                // A leftover key is harmless.
            }
        }
    }

    public function commitPair(domain as String, payload as Dictionary) as Boolean {
        if (!validPayload(domain, payload)) {
            _badRecord = false;
            _futureRecord = false;
            _recoveredRecord = false;
            return false;
        }
        return commitPairChecked(domain, payload);
    }

    // Commit of a payload the caller has just validated with the same rules (validPayload), so
    // a heavy routine is not walked twice in one callback. Everything else is as commitPair.
    public function commitPairChecked(domain as String, payload as Dictionary) as Boolean {
        _badRecord = false;
        _futureRecord = false;
        _recoveredRecord = false;
        var a = revisionOf(domain, "a");
        var b = revisionOf(domain, "b");
        if (_futureRecord || (_badRecord && a == 0 && b == 0)) {
            return false;
        }
        var currentRevision = a > b ? a : b;
        var target = "a";
        if (a == 0) {
            target = "a";
            _recoveredRecord = b != 0;
        } else if (b == 0) {
            target = "b";
            _recoveredRecord = true;
        } else {
            target = a <= b ? "a" : "b";
        }
        var envelope = {};
        envelope["v"] = 1;
        envelope["rev"] = currentRevision + 1;
        envelope["payload"] = payload;
        _validated.remove(domain + "." + target);
        try {
            writeKey(domain + "." + target, envelope);
        } catch (error) {
            forgetRevisions(domain);
            return false;
        }
        if (!Model.sameString(domain, "last")) {
            _validated[domain + "." + target] = currentRevision + 1;
        }
        _revs[domain + "." + target] = currentRevision + 1;
        return true;
    }

    // A webhook call still to be made: [epoch seconds since when, attempts that got no answer].
    // A damaged value counts as none.
    public function loadHook() as Array? {
        var raw = null;
        try {
            raw = readKey("hook.due");
        } catch (error) {
            return null;
        }
        if (!(raw instanceof Array) || (raw as Array).size() != 2 ||
            !Model.inRange((raw as Array)[0], 0, 2147483647, false) ||
            !Model.inRange((raw as Array)[1], 0, 2147483647, false)) {
            return null;
        }
        return raw as Array;
    }

    public function saveHook(since as Number, attempts as Number) as Void {
        try {
            writeKey("hook.due", [since, attempts]);
        } catch (error) {
            // The webhook is optional, the upload itself is done.
        }
    }

    public function clearHook() as Void {
        try {
            removeKey("hook.due");
        } catch (error) {
            // The webhook is optional, the upload itself is done.
        }
    }

    public function removeKey(key as String) as Void {
        Application.Storage.deleteValue(key);
    }

    // Workout clock checkpoint: [sessionId, time] in one small key, written every 30 s instead of
    // the whole session. Failures are ignored; recovery then uses the session's own checkpoint.
    public function saveCheckpoint(sessionId as String, at as Number) as Void {
        try {
            writeKey("ckpt", [sessionId, at]);
        } catch (error) {
            // Recovery then uses the session's own checkpoint.
        }
    }

    // The live link's record: a small key of its own like "ckpt". Failures are ignored: without it
    // every set is sent again.
    public function saveLive(record as Dictionary) as Void {
        try {
            writeKey("live", record);
        } catch (error) {
            // As if nothing was confirmed.
        }
    }

    // The validated record of this session, else null.
    public function loadLive(sessionId as String) as Dictionary? {
        var raw = null;
        try {
            raw = readKey("live");
        } catch (error) {
            return null;
        }
        return LiveLogic.validRecord(raw) && Model.sameString((raw as Dictionary)["id"], sessionId) ?
            raw as Dictionary : null;
    }

    // The validated record of any session: a discard outlives its workout.
    public function loadAnyLive() as Dictionary? {
        var raw = null;
        try {
            raw = readKey("live");
        } catch (error) {
            return null;
        }
        return LiveLogic.validRecord(raw) ? raw as Dictionary : null;
    }

    public function clearLive() as Void {
        try {
            removeKey("live");
        } catch (error) {
            // Another session's id: never loaded for the next one.
        }
    }

    // [session id, Liftosaur's start time]: the live workout to look at again at the next launch.
    public function saveLiveCheck(sessionId as String, startTime as Long) as Void {
        try {
            writeKey("liveCheck", [sessionId, startTime]);
        } catch (error) {
            // No second look.
        }
    }

    public function loadLiveCheck() as Array? {
        var raw = null;
        try {
            raw = readKey("liveCheck");
        } catch (error) {
            return null;
        }
        return raw instanceof Array && (raw as Array).size() == 2 && Model.validId((raw as Array)[0]) &&
            Model.validEpochMillis((raw as Array)[1]) ? raw as Array : null;
    }

    public function clearLiveCheck(sessionId as String) as Void {
        var check = loadLiveCheck();
        if (check == null || !Model.sameString((check as Array)[0], sessionId)) {
            return;
        }
        try {
            removeKey("liveCheck");
        } catch (error) {
            // Looked at once more.
        }
    }

    // The stored history of this workout, else null.
    public function loadHistory(sessionId as String) as Dictionary? {
        for (var i = 0; i < 4; i++) {
            var summary = peekSession("history" + i.toString());
            if (summary != null && Model.sameString((summary as Dictionary)["id"], sessionId)) {
                return loadPair("history" + i.toString());
            }
        }
        return null;
    }

    public function loadCheckpoint(sessionId as String) as Number? {
        var raw = null;
        try {
            raw = readKey("ckpt");
        } catch (error) {
            return null;
        }
        if (!(raw instanceof Array) || (raw as Array).size() != 2 ||
            !Model.sameString((raw as Array)[0], sessionId) ||
            !Model.inRange((raw as Array)[1], 0, 2147483647, false)) {
            return null;
        }
        return (raw as Array)[1] as Number;
    }
}
