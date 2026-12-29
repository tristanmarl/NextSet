import Toybox.Lang;

// UploadLogic.mapChecked with the checks its caller makes (the job passed validUpload when it was
// loaded, the reply passed validLiftosaurWorkout in the web callback).
module UploadMaps {
    function map(job as Dictionary, reply as Object?, exactStart as Boolean) as Dictionary? {
        return Model.validUpload(job) && Model.validLiftosaurWorkout(reply) ?
            UploadLogic.mapChecked(job, reply, exactStart) : null;
    }

    function withStartedWorkout(job as Dictionary, reply as Object?) as Dictionary? {
        return map(job, reply, true);
    }

    function previewMaps(job as Dictionary, reply as Object?) as Boolean {
        return map(job, reply, false) != null;
    }
}
