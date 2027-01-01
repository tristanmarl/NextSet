import Toybox.Application;
import Toybox.Communications;
import Toybox.Lang;

module LiftosaurLogic {
    // Peak a reply adds while it is converted, measured in the simulator with a 10-exercise,
    // 4-set day (about 91 KB), plus margin; see docs/DEVICE_TESTS.md.
    const SYNC_NEED_DAY = 112640;

    function trim(text as String) as String {
        var start = 0;
        var end = text.length();
        while (start < end && isSpace(text.substring(start, start + 1) as String)) {
            start++;
        }
        while (end > start && isSpace(text.substring(end - 1, end) as String)) {
            end--;
        }
        return text.substring(start, end) as String;
    }

    function isSpace(character as String) as Boolean {
        return Model.sameString(character, " ") || Model.sameString(character, "\t") ||
            Model.sameString(character, "\r") || Model.sameString(character, "\n");
    }

    // Entered key: trimmed, non-empty, at most 128 bytes, printable ASCII without inner spaces.
    function cleanKey(text as String?) as String? {
        if (text == null) {
            return null;
        }
        var key = trim(text as String);
        // Other control characters at the ends go too.
        var bytes = key.toUtf8Array();
        var from = 0;
        var to = bytes.size();
        while (from < to && (bytes[from] <= 32 || bytes[from] == 127)) {
            from++;
        }
        while (to > from && (bytes[to - 1] <= 32 || bytes[to - 1] == 127)) {
            to--;
        }
        if (from >= to || to - from > 128) {
            return null;
        }
        for (var i = from; i < to; i++) {
            if (bytes[i] <= 32 || bytes[i] >= 127) {
                return null;
            }
        }
        return key.substring(from, to) as String;
    }

    // Phone link or Wi-Fi available; connectionAvailable is null when the device does not report it.
    function isOnline(phoneConnected as Boolean, connectionAvailable as Boolean?) as Boolean {
        return phoneConnected || connectionAvailable == true;
    }

    // Failures worth trying again later: HTTP 408 / 429 / 5xx, and the Connect IQ transport codes
    // that say nothing about the request itself (-1 BLE_ERROR, -2 / -3 host and server timeout,
    // -4 no data, -5 cancelled by the system, -101 queue full, -103 unknown send error,
    // -300 request timed out, -1003 cancelled by the system, -1004 connection dropped).
    // Not retried: -102 request too large, -200..-202 bad request, -400 / -401 / -1002 unreadable
    // response, -402 / -403 response too large, -1000 storage full, and HTTP 400 / 401 / 403 /
    // 404 / 409 / 422 (the server will answer the same).
    function retryable(responseCode as Number) as Boolean {
        if (responseCode >= 500 && responseCode <= 599) {
            return true;
        }
        if (responseCode >= -5 && responseCode <= -1) {
            return true;
        }
        return responseCode == 408 || responseCode == 429 || responseCode == -101 ||
            responseCode == -103 || responseCode == -300 || responseCode == -1003 ||
            responseCode == -1004;
    }

    // Transient failure of a web request as an Err code (-104 phone not connected, or a retryable
    // code), Err.NONE for anything else.
    function transportError(responseCode as Number) as Number {
        if (responseCode == -104) {
            return Err.PHONE_NOT_CONNECTED;
        }
        return retryable(responseCode) ? Err.NO_RESPONSE_WILL_RETRY : Err.NONE;
    }

    // Request headers. deviceId != null marks a write (POST): only then is Content-Type set, and as
    // the REQUEST_CONTENT_TYPE_* number the API documents. A GET has no body; fenix 7 / fenix 8
    // firmware rejected the former string value "application/json" with -200 before sending
    // anything (the FR965 accepted it).
    function requestHeaders(key as String, client as String, deviceId as String?) as Dictionary {
        var headers = {
            "Authorization" => "Bearer " + key,
            "X-Liftosaur-Client" => client
        };
        if (deviceId != null) {
            headers["Content-Type"] = Communications.REQUEST_CONTENT_TYPE_JSON;
            headers["X-Liftosaur-Device-Id"] = deviceId;
        }
        return headers;
    }

    // A request without a reply is given up after this long (Test key sooner: someone is watching).
    const REQUEST_TIMEOUT_MS = 120000;
    const KEY_TEST_TIMEOUT_MS = 60000;
    const KEY_TEST_TIMEOUT_TEXT = "No response after 60 s";

    // Response code as shown to the user: "HTTP 404" for a server reply, "CIQ -400" for a
    // Connect IQ / Garmin Connect error (0 and below).
    function codeLabel(responseCode as Number) as String {
        return (responseCode > 0 ? "HTTP " : "CIQ ") + responseCode.toString();
    }

    // Settings → Test key text for a reply that is neither a success nor 401 / 403.
    function keyTestFailure(responseCode as Number) as String {
        if (responseCode == -104) {
            return "Phone not connected";
        }
        return (retryable(responseCode) ? "No response · " : "Request failed · ") +
            codeLabel(responseCode);
    }

    // Home notice for Err.ROUTINE_SYNC_REQUEST_FAILED; label null = the request was never sent.
    function syncFailedNotice(label as String?) as String {
        return label == null ? "Sync request not sent" : "Sync failed · " + (label as String);
    }

    // Auto-retry backoff: 2, 5, then 10 minutes.
    function retryDelayMinutes(attempt as Number) as Number {
        return attempt <= 0 ? 2 : (attempt == 1 ? 5 : 10);
    }

    // Summary status line for the Liftosaur upload of the workout just saved; null when the
    // workout has no upload. icon: "check" | "arrow" | "clock" | "cross".
    function summaryUpload(state as String?, uploading as Boolean, errorText as String?) as Dictionary? {
        if (Model.sameString(state, Liftosaur.STATE_DONE)) {
            return {"icon" => "check", "text" => "Uploaded"};
        }
        if (Model.sameString(state, Liftosaur.STATUS_SKIPPED)) {
            return {"icon" => "cross", "text" => "Upload skipped"};
        }
        if (!Model.sameString(state, Liftosaur.STATUS_PENDING)) {
            return null;
        }
        if (uploading) {
            return {"icon" => "arrow", "text" => "Uploading…"};
        }
        return errorText != null ? {"icon" => "cross", "text" => errorText} :
            {"icon" => "clock", "text" => "Pending · next launch"};
    }

    // A Home notice without its trailing " · MENU …" hint, for screens with no hold-UP action.
    function withoutMenuHint(text as String) as String {
        var at = text.find(" · MENU ");
        return at == null ? text : text.substring(0, at as Number) as String;
    }

    // The summary offers "Sync to Liftosaur" (START uploads now) while this workout's upload is
    // waiting or failed: pending in the queue, not uploading right now, and a key is set. Not
    // when it is done, skipped, uploading, or has no job; nothing without a key.
    function syncActionable(state as String?, uploading as Boolean, hasKey as Boolean) as Boolean {
        return hasKey && !uploading && Model.sameString(state, Liftosaur.STATUS_PENDING);
    }

    // Err code of a queued upload job from what it stopped on; Err.NONE when it has no error.
    function uploadErrorCode(job as Dictionary) as Number {
        var error = job["lastError"];
        if (Model.sameString(error, Liftosaur.ERR_PROGRAM_ERROR)) {
            return Err.WORKOUT_UPLOAD_PROGRAM_ERROR;
        }
        if (Model.sameString(error, Liftosaur.ERR_PROGRAM_CHANGED)) {
            return Err.WORKOUT_UPLOAD_MAPPING;
        }
        if (Model.sameString(error, Liftosaur.ERR_SAME_DAY)) {
            return Err.WORKOUT_UPLOAD_SAME_DAY;
        }
        if (Model.sameString(job["state"], Liftosaur.STATE_BLOCKED)) {
            return Err.WORKOUT_UPLOAD_BLOCKED;
        }
        if (Model.sameString(error, "http-401") || Model.sameString(error, "http-403")) {
            return Err.LIFTOSAUR_UNAUTHORIZED;
        }
        if (Model.sameString(error, "http--402") || Model.sameString(error, "http--403")) {
            return Err.WORKOUT_UPLOAD_RESPONSE_TOO_LARGE;
        }
        return error != null ? Err.WORKOUT_UPLOAD_FAILED : Err.NONE;
    }

    // A job's lastError "http-<code>" of a failure that is retried (no link, timeout, 5xx).
    function retryableError(error as Object?) as Boolean {
        if (!(error instanceof String) || (error as String).find("http-") != 0) {
            return false;
        }
        var code = (error as String).substring(5, (error as String).length()).toNumber();
        return code != null && transportError(code as Number) != Err.NONE;
    }

    // Home notice after an upload that left exercises out.
    function missedNotice(count as Number) as String {
        return "Uploaded · " + count.toString() + (count == 1 ? " exercise" : " exercises") + " missing";
    }

    // A live workout whose sets Liftosaur's record lacks. missing: LiveLogic.missingSets.
    function missingNotice(missing as Array) as String {
        var count = 0;
        for (var i = 0; i < missing.size(); i++) {
            count += (missing[i] as Array)[1] as Number;
        }
        return count.toString() + (count == 1 ? " set" : " sets") + " missing in Liftosaur";
    }

    function missingDetail(missing as Array) as String {
        var result = "";
        for (var i = 0; i < missing.size(); i++) {
            result += (i > 0 ? ", " : "Missing: ") + ((missing[i] as Array)[0] as String) + " " +
                ((missing[i] as Array)[1] as Number).toString();
        }
        return result;
    }

    function missedDetail(names as Array) as String {
        var text = "";
        for (var i = 0; i < names.size(); i++) {
            if (names[i] instanceof String) {
                text += (text.length() == 0 ? "" : ", ") + (names[i] as String);
            }
        }
        return Model.fit("Not in Liftosaur: " + text, 120);
    }

    // Timer due times are System.getTimer() values; the differences survive its wrap-around.
    function isDue(due as Number?, now as Number) as Boolean {
        return due != null && (due as Number) - now <= 0;
    }

    // Delay for a timer that serves several due times (null = none waiting); Timer needs 50 ms.
    function nextDelayMs(dues as Array, now as Number) as Number? {
        var best = null;
        for (var i = 0; i < dues.size(); i++) {
            if (dues[i] != null) {
                var left = (dues[i] as Number) - now;
                left = left < 50 ? 50 : left;
                if (best == null || left < best) {
                    best = left;
                }
            }
        }
        return best;
    }

    // Routines are refreshed at launch when the last sync is older than this.
    const REFRESH_AGE_SEC = 21600;

    // lastSyncAt: epoch seconds, null = never recorded. A time in the future means the clock changed.
    function refreshDue(lastSyncAt as Number?, now as Number) as Boolean {
        if (lastSyncAt == null) {
            return true;
        }
        var last = lastSyncAt as Number;
        return last > now || now - last > REFRESH_AGE_SEC;
    }

    // "lftsk_…ab12": prefix and last four characters only.
    function maskKey(key as String) as String {
        if (key.length() <= 10) {
            return "…" + key.substring(key.length() - 2, key.length());
        }
        return key.substring(0, 6) + "…" + key.substring(key.length() - 4, key.length());
    }

    // Free app memory a sync request needs before it is sent (its reply is held whole while it
    // is converted); 0 for requests that are not routine sync. Measured values: docs/DEVICE_TESTS.md.
    function syncMemoryNeed(purpose as String) as Number {
        return Model.sameString(purpose, Liftosaur.REQ_SYNC_DAY) ||
            Model.sameString(purpose, Liftosaur.REQ_SYNC_NEXT) ? SYNC_NEED_DAY : 0;
    }

    function enoughFree(purpose as String, free as Number) as Boolean {
        return free >= syncMemoryNeed(purpose);
    }

    // Reason of the last rejected sync, kept in the small storage key "diag.sync" (null = none).
    function saveSyncProblem(text as String?) as Void {
        saveDiag("diag.sync", text);
    }

    // Exercises the last upload left out, in "diag.upload" (null = none).
    function saveUploadProblem(text as String?) as Void {
        saveDiag("diag.upload", text);
    }

    // Why the last webhook call failed, in "diag.hook" (null = it did not).
    function saveHookProblem(text as String?) as Void {
        saveDiag("diag.hook", text);
    }

    function loadHookProblem() as String? {
        try {
            var value = Application.Storage.getValue("diag.hook");
            return value instanceof String ? Model.fit(value as String, 40) : null;
        } catch (error) {
            // Unreadable: as if nothing was stored.
        }
        return null;
    }

    // Epoch seconds of the last successful routine sync, in "sync.at".
    function saveSyncTime(at as Number?) as Void {
        saveDiag("sync.at", at);
    }

    function saveDiag(key as String, value as String or Number or Null) as Void {
        try {
            if (value != null) {
                Application.Storage.setValue(key, value);
            } else if (Application.Storage.getValue(key) != null) {
                Application.Storage.deleteValue(key);
            }
        } catch (error) {
            // The sync or upload goes on without this note.
        }
    }

    function loadSyncTime() as Number? {
        try {
            var value = Application.Storage.getValue("sync.at");
            return value instanceof Number ? value as Number : null;
        } catch (error) {
            // Unreadable: as if nothing was stored.
        }
        return null;
    }

    function loadUploadProblem() as String? {
        try {
            var value = Application.Storage.getValue("diag.upload");
            return value instanceof String ? Model.fit(value as String, 120) : null;
        } catch (error) {
            // Unreadable: as if nothing was stored.
        }
        return null;
    }

    function loadSyncProblem() as String? {
        try {
            var value = Application.Storage.getValue("diag.sync");
            return value instanceof String ? Model.fit(value as String, 80) : null;
        } catch (error) {
            // Unreadable: as if nothing was stored.
        }
        return null;
    }
}
