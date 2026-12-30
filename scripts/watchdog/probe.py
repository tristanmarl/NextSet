#!/usr/bin/env python3
"""Helper of scripts/watchdog.sh.
build <checkout> <dir> [steps]: a copy of the app that runs Probe.mc instead of its own start;
steps is a regular expression for the names of the steps to measure.
report <log> <limit>: one line per step; exit 1 when a step is above the limit or did not finish."""
import os
import re
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))


def names():
    """Number -> name of every measurement, from the comments above the cases in Probe.mc."""
    return dict(re.findall(r'^\s*// (\d+) = (.*)$', open(os.path.join(HERE, "Probe.mc")).read(), re.M))


def build(src, dst, steps):
    for name in ("source", "resources", "resources-launcher40", "monkey.jungle"):
        subprocess.check_call(["cp", "-R", os.path.join(src, name), dst])
    # Its own app id: the probe never touches the data of a NextSet in the simulator.
    manifest = open(os.path.join(src, "manifest.xml")).read()
    manifest = re.sub(r'(<iq:application[^>]*?\sid=")[^"]+', r"\g<1>0f0e0d0c0b0a09080706050403020101", manifest, count=1)
    open(os.path.join(dst, "manifest.xml"), "w").write(manifest)

    # Raw sets with every field Liftosaur sends, from the unit tests.
    fixture = open(os.path.join(src, "tests/Phase2Tests.mc")).read()
    fixture = fixture[fixture.index("    function phase2ApiSet"):fixture.index("    function phase2ApiWorkout")]
    probe = open(os.path.join(HERE, "Probe.mc")).read()
    # A new number clears the storage of the run before.
    probe = re.sub(r"const VERSION = \d+;", "const VERSION = %d;" % (int(time.time()) % 1000000000), probe)
    if steps:
        only = [n for n, name in names().items() if name.startswith("seed") or re.search(steps, name)]
        probe = probe.replace("ONLY = [] as", "ONLY = [%s] as" % ", ".join(only))
    probe += "\nmodule Seed {\n" + fixture.replace("phase2ApiSet", "rawSet") + '''
    function apiSet(id as String, index as Number) as Dictionary {
        return rawSet(id, index, "60kg", 10, null, false, false);
    }
}
'''
    open(os.path.join(dst, "source/Probe.mc"), "w").write(probe)

    path = os.path.join(dst, "source/NextSetApp.mc")
    app = open(path).read()
    for old, new in (
        # Only reached when a step did not set its own controller: never the stored data.
        ("            _controller = new SessionController(new Store());",
         "            _controller = new SessionController(new EmptyStore());"),
        ("    public function onStart(",
         "    private var _probe as Probe? = null;\n"
         "    public function probeController(c as SessionController) as Void { _controller = c; }\n"
         "    // The real onStop, as a measured step.\n"
         "    public function probeClose() as Void { var p = _probe; _probe = null; onStop(null); _probe = p; }\n\n"
         "    public function onStart("),
        ("    public function onStop(state as Dictionary?) as Void {\n",
         "    public function onStop(state as Dictionary?) as Void {\n        if (_probe != null) { return; }\n"),
        # The probe runs instead of the launch. From here, not from onStart: the background
        # process runs that too. A reminder a measured step left behind goes first.
        ("    public function getInitialView() as [Views] or [Views, InputDelegates] {\n",
         "    public function getInitialView() as [Views] or [Views, InputDelegates] {\n"
         "        Reminder.cancel();\n"
         '        Prefs.useTestStore({"saveGarminActivity" => false, "liftosaurKey" => "test_fake_key_0000"});\n'
         "        _probe = new Probe();\n        _probe.start();\n"
         "        if (_probe != null) { return [new ProbeView()]; }\n"),
    ):
        if old not in app:
            sys.exit("NextSetApp.mc changed, adapt scripts/watchdog/probe.py: " + old.strip())
        app = app.replace(old, new, 1)
    app += ("\nclass EmptyStore extends Store {\n    public function initialize() { Store.initialize(); }\n"
            "    public function loadPair(domain as String) as Dictionary? { return null; }\n}\n")
    open(path, "w").write(app)


def report(log, limit):
    known = names()
    base, bad, done = None, 0, "ALL DONE" in open(log).read()
    for run in open(log).read().split("--- run ")[1:]:
        measured = re.search(r"^## (\d+) (.*)$", run, re.M)
        finished = re.search(r"^ok (.*)$", run, re.M)
        left = re.findall(r"^left (\d+)$", run, re.M)
        error = re.search(r"^Error: (.*)$", run, re.M)
        frames = [line.strip().split(" at ")[0][2:] for line in run.splitlines() if line.startswith("  - ")]
        left = int(left[-1]) if left else 0
        if measured and base is None:
            base = left or 1
        if measured and finished:
            used = 100 - 100 * left // base
            bad += used > limit
            # The result shows whether the step did its work ("true", an id, the next request).
            print("%3d%% %s %-42s %s" % (used, "!" if used > limit else " ",
                  known.get(measured.group(1), measured.group(2)), finished.group(1)[:60]))
        elif frames:
            setup = re.findall(r"^# (\d+) (.*)$", run, re.M)
            number, code = measured.groups() if measured else (setup[-1] if setup else ("?", "?"))
            bad += 1
            print("OVER ! %s, in %s: %s (%s)" % (known.get(number, number), code,
                  error.group(1) if error else "stopped", " < ".join(frames[:4])))
        elif measured or "\n# " in run:
            # The simulator went away or did not answer in the middle of a step.
            number = measured.group(1) if measured else re.findall(r"^# (\d+) ", run, re.M)[-1]
            bad += 1
            print("LOST ! %s: not measured" % known.get(number, number))
    if not done:
        print("not finished")
    sys.exit(1 if bad or not done else 0)


if sys.argv[1] == "build":
    build(sys.argv[2], sys.argv[3], sys.argv[4] if len(sys.argv) > 4 else "")
else:
    report(sys.argv[2], int(sys.argv[3]))
