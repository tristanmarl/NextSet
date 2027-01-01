#!/usr/bin/env python3
"""The bench copy of NextSet (bench/README.md).

build.py build <checkout> <dir> [--broken name] [--port 8787]

Copies the app, adds Robot.mc and patches the copy. Every patch below replaces an exact text and
stops the build when the text is not there; its reason says how the copy differs from the store
app and why.

Differences that are not a single patch: its own app id; the app launches from a timer callback
once the robot has its script, not from getInitialView; phone settings are a test store in memory
(Prefs.useTestStore), never the real properties; the robot keeps small "bench." keys in the app's
storage and clears all storage for a new run; app timers fire up to 50 ms late, one per callback."""
import argparse
import json
import os
import re
import shutil
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
APP_ID = "0f0e0d0c0b0a09080706050403020102"


def patches(port):
    """(file in source/, old text, new text, how often, reason)"""
    return [
        ("LiftosaurSync.mc", '"https://www.liftosaur.com/api/v1"', '"http://127.0.0.1:%d/api/v1"' % port, 2,
         "The bench server instead of Liftosaur."),

        # Timers: only the robot may use a real one (three per app, NextSet uses all of them).
        ("SessionController.mc", "Timer.Timer", "BenchTimer", 2, "One real timer drives the app's timers."),
        ("NextSetApp.mc", "Timer.Timer", "BenchTimer", 8, "One real timer drives the app's timers."),
        ("LiftosaurSync.mc", "Timer.Timer", "BenchTimer", 4, "One real timer drives the app's timers."),

        # Start: the robot fetches the script and the key first, then launches the app.
        ("NextSetApp.mc", "    public function getInitialView() as [Views] or [Views, InputDelegates] {\n",
         "    public function getInitialView() as [Views] or [Views, InputDelegates] {\n"
         "        Bench.start();\n"
         "        return [new BenchView()];\n"
         "    }\n\n"
         "    public function benchBusy() as Boolean {\n"
         "        return _startPending || _finishPending;\n"
         "    }\n\n"
         "    public function benchFirstView() as [Views] or [Views, InputDelegates] {\n", 1,
         "Launch and first view wait for the script."),
        ("NextSetApp.mc", "        AppBase.onStop(state);\n    }\n\n    // Settings from the phone.",
         '        AppBase.onStop(state);\n        System.println("benchclosed");\n    }\n\n'
         "    // Settings from the phone.", 1,
         "Tells the runner that onStop is through."),

        ("LiftosaurSync.mc", "        var owner = _owner.get();\n",
         '        if (data instanceof Dictionary && data.hasKey("_benchCode")) {\n'
         '            responseCode = data["_benchCode"] as Number;\n'
         "            data = null;\n"
         "        }\n"
         "        var owner = _owner.get();\n", 1,
         "A Connect IQ code cannot come from a server: the reply body names it."),

        ("LiftosaurSync.mc", "LiftosaurLogic.retryDelayMinutes(_retryAttempt) * 60000", "3000", 1,
         "Retry after 3 s instead of 2, 5 and 10 minutes."),
        ("LiftosaurLogic.mc", "const REQUEST_TIMEOUT_MS = 120000;", "const REQUEST_TIMEOUT_MS = 15000;", 1,
         "A request without a callback is given up after 15 s instead of 120 s."),
        ("LiftosaurLogic.mc", "const KEY_TEST_TIMEOUT_MS = 60000;", "const KEY_TEST_TIMEOUT_MS = 15000;", 1,
         "Test key and Test webhook give up after 15 s instead of 60 s."),

        # Crash points (the script's "crash" step) and the lowest free memory.
        ("Store.mc", '            writeKey("ckpt", [sessionId, at]);\n',
         '            writeKey("ckpt", [sessionId, at]);\n            Bench.point("stored");\n', 1,
         'A "stored" point: the workout clock.'),
        ("Store.mc", '            writeKey("hook.due", [since, attempts]);\n',
         '            writeKey("hook.due", [since, attempts]);\n            Bench.point("stored");\n', 1,
         'A "stored" point: a webhook call is due.'),
        ("Store.mc", '            removeKey("hook.due");\n',
         '            removeKey("hook.due");\n            Bench.point("stored");\n', 1,
         'A "stored" point: the webhook call is done.'),
        ("Store.mc", '            writeKey("live", record);\n',
         '            writeKey("live", record);\n            Bench.point("stored");\n', 1,
         'A "stored" point: what the live link knows.'),
        ("Store.mc", "    public function deletePair(domain as String) as Void {\n",
         "    public function deletePair(domain as String) as Void {\n"
         "        benchDeletePair(domain);\n"
         '        Bench.point("stored");\n'
         "    }\n\n"
         "    private function benchDeletePair(domain as String) as Void {\n", 1,
         'A "stored" point: a deleted record.'),
        ("LiftosaurLogic.mc", '        saveDiag("sync.at", at);\n',
         '        saveDiag("sync.at", at);\n        Bench.point("stored");\n', 1,
         'A "stored" point: the time of the last sync.'),
        ("Breadcrumb.mc", "                [step, w, d, System.getSystemStats().freeMemory / 1024, startSeq] as Array<Number>);\n",
         "                [step, w, d, System.getSystemStats().freeMemory / 1024, startSeq] as Array<Number>);\n"
         '            Bench.point("stored");\n', 1,
         'A "stored" point: the breadcrumb, which decides what is held after a crash.'),
        ("LiftosaurSync.mc", "                }, ticket.method(:onReply));\n",
         "                }, ticket.method(:onReply));\n"
         '            if (url.find("/api/v1") != null) {\n'
         '                Bench.line("@request", {"t" => System.getTimer(),\n'
         '                    "active" => getApp().controller().hasActiveSession()});\n'
         '                Bench.point("asked");\n            }\n', 1,
         'Prints @request with the time on the watch, and the "asked" points.'),
        ("LiftosaurSync.mc", "        endRequest();\n        handleApiResponse(purpose, uploadId, responseCode, data);\n",
         '        Bench.sample("reply " + purpose);\n'
         '        Bench.point("answered");\n'
         "        endRequest();\n        handleApiResponse(purpose, uploadId, responseCode, data);\n", 1,
         'The "answered" points.'),

        # Speed: the guards against a doubled key press are not what the bench tests.
        ("ui/ExerciseView.mc", "now - (lastSavedAt as Number) < 800;", "now - (lastSavedAt as Number) < 200;", 1,
         "START is ignored for 200 ms after a logged set instead of 800."),
        ("ui/FinishViews.mc", "const OPEN_GUARD_MS = 800;", "const OPEN_GUARD_MS = 200;", 1,
         "START is ignored for 200 ms on a screen just opened instead of 800."),

        # What the lifter reads from a screen.
        ("ui/SetEditView.mc", "    public function mode() as Number {",
         "    public function benchEntry() as String {\n        return _entryId;\n    }\n\n"
         "    public function benchSlot() as Number {\n        return _slot;\n    }\n\n"
         "    public function benchCorrecting() as Boolean {\n        return _correcting;\n    }\n\n"
         "    public function benchRows() as Array {\n        return _rows;\n    }\n\n"
         "    public function benchSelected() as Number {\n        return _selected;\n    }\n\n"
         "    public function benchValues() as Dictionary {\n        var values = {};\n"
         "        for (var i = 0; i < _fields.size(); i++) {\n            values[_fields[i]] = _values[i];\n"
         "        }\n        return values;\n    }\n\n"
         "    public function mode() as Number {", 1,
         "The robot reads the editor."),

        ("LiftosaurSync.mc", "    // Tests drive replies through onApiReply",
         "    public function benchIdle() as Boolean {\n"
         "        return !busy() && _stage == STAGE_NONE && _asyncDue == null && !_syncRequested;\n"
         "    }\n\n"
         "    public function benchHeld() as Boolean {\n        return _uploadHeld;\n    }\n\n"
         "    // Tests drive replies through onApiReply", 1,
         "Lets the robot wait until the sync and upload work is through, and see a held queue."),
        ("ui/OverviewView.mc", "    public function moveSelection(",
         "    public function benchSelected() as Number {\n        return _selectedIndex;\n    }\n\n"
         "    public function moveSelection(", 1,
         "The robot reads which exercise is selected."),

        ("Store.mc", "        _revs[domain + \".\" + target] = currentRevision + 1;\n        return true;\n",
         "        _revs[domain + \".\" + target] = currentRevision + 1;\n        Bench.commit(domain);\n"
         "        return true;\n", 1,
         "Prints @commit for every stored record (one println more per save)."),
        ("SessionController.mc", "    public function commitMerged(candidate as Dictionary) as Boolean {\n",
         "    public function commitMerged(candidate as Dictionary) as Boolean {\n"
         "        Bench.line(\"@mergecommit\", {});\n", 1,
         "Tells the commit of a phone change from the commit of a press."),
        ("NextSetApp.mc", "Attention.vibrate(", "Bench.vibrate(", 5, "Prints @buzz for every vibration."),
    ]


def read(path):
    with open(path) as f:
        return f.read()


def write(path, text):
    with open(path, "w") as f:
        f.write(text)


def replace(path, old, new, count, what):
    text = read(path)
    found = text.count(old)
    if found != count:
        sys.exit("%s changed, adapt bench/app/%s: expected %d x %r, found %d"
                 % (os.path.basename(path), what, count, old.strip(), found))
    write(path, text.replace(old, new))


def build(src, dst, broken, port):
    source = os.path.join(dst, "source")
    for name in ("source", "resources", "resources-launcher40"):
        shutil.rmtree(os.path.join(dst, name), ignore_errors=True)
        shutil.copytree(os.path.join(src, name), os.path.join(dst, name))
    shutil.copy(os.path.join(src, "monkey.jungle"), dst)

    # Its own app id: the bench never touches the data of a NextSet in the simulator.
    manifest, count = re.subn(r'(<iq:application[^>]*?\sid=")[^"]+', r"\g<1>" + APP_ID,
                              read(os.path.join(src, "manifest.xml")), count=1)
    if count != 1:
        sys.exit("manifest.xml changed, adapt bench/app/build.py")
    write(os.path.join(dst, "manifest.xml"), manifest)

    # The deliberate bug goes first: it is written against the app as it is.
    if broken:
        spec = os.path.join(HERE, "broken", broken + ".json")
        if not os.path.isfile(spec):
            sys.exit("no broken build named " + broken)
        patches_of_bug = json.loads(read(spec))["patches"]
        # Unpatched it would pass for the bug that was not caught.
        if not patches_of_bug:
            sys.exit("broken/%s.json: the patch text is still open" % broken)
        for patch in patches_of_bug:
            replace(os.path.join(source, patch["file"]), patch["old"], patch["new"], 1,
                    "broken/%s.json" % broken)

    for name, old, new, count, _reason in patches(port):
        replace(os.path.join(source, name), old, new, count, "build.py")

    for folder, _dirs, files in os.walk(dst):
        for name in files:
            if not name.endswith((".mc", ".xml", ".jungle")):
                continue
            text = read(os.path.join(folder, name))
            path = os.path.relpath(os.path.join(folder, name), dst)
            if path.startswith("source") and "liftosaur.com" in text:
                sys.exit("liftosaur.com is left in " + path)
            if path.startswith("source") and "Timer.Timer" in text:
                sys.exit("a real timer is left in " + path)

    write(os.path.join(source, "Robot.mc"), read(os.path.join(HERE, "Robot.mc")).replace("@PORT@", str(port)))


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("command", choices=["build"])
    parser.add_argument("checkout")
    parser.add_argument("dir")
    parser.add_argument("--broken")
    parser.add_argument("--port", type=int, default=int(os.environ.get("BENCH_PORT", 8787)))
    args = parser.parse_args()
    os.makedirs(args.dir, exist_ok=True)
    build(args.checkout, args.dir, args.broken, args.port)


if __name__ == "__main__":
    main()
