#!/usr/bin/env python3
"""Helper of scripts/watchdog.sh.
watch <checkout> <dir>: the copy for a real watch ("NextSet Probe", scripts/watch-probe.sh).
build <checkout> <dir> <spare> [steps]: a copy of the app that runs Probe.mc instead of its own
start; spare is the share of the budget a step must leave (0: measure exactly), steps a regular
expression for the names of the steps to measure.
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


def short(name):
    """A measurement's name, short enough for a line on the watch."""
    for old, new in ((", last weights lost", " (lost)"), (" of four workouts", ""), (" of eight days", " (8)"),
                     ("the ", ""), (" reply", ""), ("upload step after", "upload after"), ("waiting", "wait")):
        name = name.replace(old, new)
    return name


def build(src, dst, spare, steps, watch=False):
    for name in ("source", "resources", "resources-launcher40", "monkey.jungle"):
        subprocess.check_call(["cp", "-R", os.path.join(src, name), dst])
    # Its own app id: the probe never touches the data of a NextSet in the simulator or on a watch.
    manifest = open(os.path.join(src, "manifest.xml")).read()
    manifest = re.sub(r'(<iq:application[^>]*?\sid=")[^"]+', r"\g<1>0f0e0d0c0b0a0908070605040302010" + ("2" if watch else "1"),
                      manifest, count=1)
    open(os.path.join(dst, "manifest.xml"), "w").write(manifest)

    if watch:
        path = os.path.join(dst, "resources/strings/strings.xml")
        strings = open(path).read()
        if ">NextSet</string>" not in strings:
            sys.exit("strings.xml changed, adapt scripts/watchdog/probe.py: AppName")
        open(path, "w").write(strings.replace(">NextSet</string>", ">NextSet Probe</string>", 1))

    # Raw sets with every field Liftosaur sends, from the unit tests.
    fixture = open(os.path.join(src, "tests/Phase2Tests.mc")).read()
    fixture = fixture[fixture.index("    function phase2ApiSet"):fixture.index("    function phase2ApiWorkout")]
    probe = open(os.path.join(HERE, "Probe.mc")).read()
    # A new number clears the storage of the run before.
    probe = re.sub(r"const VERSION = \d+;", "const VERSION = %d;" % (int(time.time()) % 1000000000), probe)
    probe = probe.replace("SPARE = 0;", "SPARE = %d;" % spare)
    if steps:
        only = [n for n, name in names().items() if name.startswith("seed") or re.search(steps, name)]
        probe = probe.replace("ONLY = [] as", "ONLY = [%s] as" % ", ".join(only))
    if watch:
        table = ", ".join('%s => "%s"' % (n, short(name)) for n, name in names().items())
        probe = probe.replace("const WATCH = false;", "const WATCH = true;")
        probe = probe.replace("NAMES = {} as", "NAMES = {%s} as" % table)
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
         "    public function probeController(c as SessionController?) as Void { _controller = c; }\n"
         "    // The real onStop, as a measured step.\n"
         "    public function probeClose() as Void { var p = _probe; _probe = null; onStop(null); _probe = p; }\n\n"
         "    public function onStart("),
        ("    public function onStop(state as Dictionary?) as Void {\n",
         "    public function onStop(state as Dictionary?) as Void {\n"
         "        if (_probe != null) { (_probe as Probe).stop(); return; }\n"),
        # The probe runs instead of the launch. From here, not from onStart: the background
        # process runs that too. A reminder a measured step left behind goes first.
        ("    public function getInitialView() as [Views] or [Views, InputDelegates] {\n",
         "    public function getInitialView() as [Views] or [Views, InputDelegates] {\n"
         "        Reminder.cancel();\n"
         '        Prefs.useTestStore({"saveGarminActivity" => false, "liftosaurKey" => "test_fake_key_0000"});\n'
         "        _probe = new Probe();\n        _probe.start();\n"
         "        if (_probe != null) { return (_probe as Probe).views(); }\n"),
    ):
        if old not in app:
            sys.exit("NextSetApp.mc changed, adapt scripts/watchdog/probe.py: " + old.strip())
        app = app.replace(old, new, 1)
    app += ("\nclass EmptyStore extends Store {\n    public function initialize() { Store.initialize(); }\n"
            "    public function loadPair(domain as String) as Dictionary? { return null; }\n}\n")
    open(path, "w").write(app)

    # The controller and the sync class hold each other, and Connect IQ never frees such a pair. The
    # app makes only one; a quick run makes one per step and lets it go.
    path = os.path.join(dst, "source/LiftosaurSync.mc")
    sync = open(path).read()
    held = "    private var _host as SessionController;\n"
    if held not in sync:
        sys.exit("LiftosaurSync.mc changed, adapt scripts/watchdog/probe.py: " + held.strip())
    open(path, "w").write(sync.replace(held, held + "    public function probeRelease() as Void { "
                                       "_host = (null as Object?) as SessionController; }\n", 1))


def measurements(log):
    """[number, its part of the output] in order; a run that ended in the middle keeps its error."""
    parts = []
    for run in open(log).read().split("--- run ")[1:]:
        number = None
        for line in run.splitlines()[1:]:
            start = re.match(r"##? (\d+) ", line)
            if start and start.group(1) != number:
                number = start.group(1)
                # The same number again: a quick measurement died and is repeated exactly.
                if parts and parts[-1][0] == number:
                    parts.pop()
                parts.append([number, ""])
            if number is not None:
                parts[-1][1] += line + "\n"
    return parts


def report(log, limit):
    known = names()
    base, bad, done = None, 0, "ALL DONE" in open(log).read()
    for number, text in measurements(log):
        name = known.get(number, number)
        finished = re.search(r"^ok (.*)$", text, re.M)
        left = re.findall(r"^left (\d+)$", text, re.M)
        error = re.search(r"^Error: (.*)$", text, re.M)
        frames = [line.strip().split(" at ")[0][2:] for line in text.splitlines() if line.startswith("  - ")]
        left = int(left[-1]) if left else 0
        # The result shows whether the step did its work ("true", an id, the next request).
        if finished and "\nfits " in text:
            print(" <%d%%   %-42s %s" % (limit, name, finished.group(1)[:60]))
        elif finished and frames:
            base = base or left or 1
            used = 100 - 100 * left // base
            bad += used > limit
            print("%4d%% %s %-42s %s" % (used, "!" if used > limit else " ", name, finished.group(1)[:60]))
        elif frames:
            bad += 1
            code = re.findall(r"^##? \d+ (.*)$", text, re.M)[-1]
            print("OVER ! %s, in %s: %s (%s)" % (name, code, error.group(1) if error else "stopped",
                                                 " < ".join(frames[:4])))
        else:
            # The simulator went away or did not answer in the middle of a step.
            bad += 1
            print("LOST ! %s: not measured" % name)
    if not done:
        print("not finished")
    sys.exit(1 if bad or not done else 0)


if sys.argv[1] == "watch":
    build(sys.argv[2], sys.argv[3], 0, "", True)
elif sys.argv[1] == "build":
    build(sys.argv[2], sys.argv[3], int(sys.argv[4]), sys.argv[5] if len(sys.argv) > 5 else "")
else:
    report(sys.argv[2], int(sys.argv[3]))
