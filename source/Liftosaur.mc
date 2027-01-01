import Toybox.Lang;

// Stored and wire strings of the Liftosaur sync. The values are persisted (upload job states,
// sync journal phases, last-error codes): never change them.
module Liftosaur {
    // Upload job "state".
    const STATE_START = "start";
    const STATE_SETS = "sets";
    const STATE_FINISH = "finish";
    const STATE_BLOCKED = "blocked";
    const STATE_DONE = "done";

    // Live workout: the link's "state" in the record "live".
    const LIVE_OFF = "off";
    const LIVE_WAITING = "waiting";
    const LIVE_OPENING = "opening";
    const LIVE_OPEN = "open";
    const LIVE_JOINED = "joined";
    const LIVE_ENDED = "ended";
    const LIVE_DISCARD = "discard";
    // Reasons of LIVE_ENDED.
    const LIVE_PHONE_FINISHED = "finished on phone";
    const LIVE_PHONE_DELETED = "deleted on phone";
    // In place of a set's confirmed text: sent as logged, deleted on the watch by Save.
    const LIVE_DELETED = "deleted";
    // In place of a set's confirmed text: sent, without an answer that could be read.
    const LIVE_UNKNOWN = "unknown";
    // In place of a set's confirmed text: added on the watch, Liftosaur does not have it. Sent
    // with "append" once logged.
    const LIVE_NEW = "new";
    // In place of a set's confirmed text: logged on the watch, gone in Liftosaur. Not sent.
    const LIVE_GONE = "gone";

    // History upload status (besides STATE_DONE).
    const STATUS_SKIPPED = "skipped";
    const STATUS_PENDING = "pending";

    // Routine sync journal "phase".
    // Written by versions up to 0.6.x (program text parsed for the day names). They still load,
    // but a journal in one of them restarts the sync from PHASE_FIRST: the routines it already
    // committed are rewritten under the same ids.
    const PHASE_PROGRAM = "program";
    const PHASE_NEXT = "next";
    const PHASE_DAYS = "days";
    const PHASE_WEEK = "week";
    // Current flow: PHASE_FIRST (the first /workout/next gives program, name, week and next day),
    // PHASE_PROBE (day 1, 2, ... of that week one request each; "index" days are done), PHASE_PROBED
    // (the week's last day was seen: only the pivot is left).
    const PHASE_FIRST = "first";
    const PHASE_PROBE = "probe";
    const PHASE_PROBED = "probed";

    // Request purposes (in memory only).
    const REQ_SYNC_NEXT = "sync_next";
    const REQ_SYNC_DAY = "sync_day";
    const REQ_KEY_TEST = "key_test";
    const REQ_UPLOAD_PREVIEW = "upload_preview";
    const REQ_UPLOAD_HISTORY = "upload_history";
    const REQ_UPLOAD_START = "upload_start";
    const REQ_UPLOAD_RESUME_SETS = "upload_resume_sets";
    const REQ_UPLOAD_SETS = "upload_sets";
    const REQ_UPLOAD_FINISH = "upload_finish";
    const REQ_LIVE_PREVIEW = "live_preview";
    const REQ_LIVE_HISTORY = "live_history";
    const REQ_LIVE_START = "live_start";
    const REQ_LIVE_CURRENT = "live_current";
    const REQ_LIVE_SETS = "live_sets";
    // A look at the open workout, for what the phone changed.
    const REQ_LIVE_LOOK = "live_look";
    const REQ_LIVE_DISCARD = "live_discard";
    // After the phone ended the workout: finished or deleted there.
    const REQ_LIVE_ENDED = "live_ended";
    // At the launch after a live workout: are its sets still in Liftosaur's record.
    const REQ_LIVE_VERIFY = "live_verify";
    const REQ_UPLOAD_CURRENT = "upload_current";
    // The sync webhook (not Liftosaur; same transport and one-request rule).
    const REQ_WEBHOOK = "webhook";
    const REQ_WEBHOOK_TEST = "webhook_test";

    // Job "lastError" values and Liftosaur error codes.
    const ERR_PROGRAM_CHANGED = "program_changed";
    const ERR_SAME_DAY = "same_day";
    const ERR_PROGRAM_ERROR = "program_error";
    const ERR_ALREADY_ACTIVE = "workout_already_active";
    const ERR_START_TIME_TAKEN = "workout_start_time_taken";
    const ERR_DAY_NOT_FOUND = "day_not_found";
    const ERR_NO_ACTIVE_WORKOUT = "no_active_workout";
    const ERR_SET_NOT_FOUND = "set_not_found";
    const ERR_ENTRY_NOT_FOUND = "entry_not_found";
    const ERR_AMBIGUOUS_ENTRY = "ambiguous_entry";
    const ERR_MISSING_SET_INPUT = "missing_set_input";
}
