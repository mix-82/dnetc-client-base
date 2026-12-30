#!/usr/bin/env python3
"""TEST ONLY. Runs a client that was built with test-only-network.patch.

run.py CLIENT table    calculated cases, crunches nothing
run.py CLIENT normal   11 minutes, 2 threads
run.py CLIENT feeder   13 minutes, one client feeds another
"""
import os
import shutil
import subprocess
import sys
import time

client = os.path.abspath(sys.argv[1])
test = sys.argv[2]
here = os.path.dirname(os.path.abspath(__file__))
top = os.path.abspath("run-" + test)

INI = """[parameters]
id=test@example.com
[misc]
project-priority=RC5-72,OGR-NG=0
[processor-usage]
max-threads=%d
[networking]
disabled=%s
[buffers]
frequent-threshold-checks=%d
threshold-check-interval=%s
[logging]
log-file=%s.log
log-file-type="no limit"
[triggers]
exit-flag-filename=stop.flag
"""


def prepare():
    shutil.rmtree(top, ignore_errors=True)
    os.makedirs(top)
    folder = os.path.dirname(client)
    for name in ("dnetc", "dnetc.exe", "dnetc.com"):
        if os.path.exists(os.path.join(folder, name)):
            shutil.copy(os.path.join(folder, name), top)


def ini(name, threads, offline="no", often=4, interval="0:00"):
    with open(os.path.join(top, name + ".ini"), "w") as f:
        f.write(INI % (threads, offline, often, interval, name))


def start(name, **env):
    exe = os.path.join(top, os.path.basename(client))
    full = dict(os.environ, **env)
    out = open(os.path.join(top, name + "-console.txt"), "w")
    return subprocess.Popen([exe, "-ini", name + ".ini", "-multiok=1"], cwd=top, env=full,
                            stdin=subprocess.DEVNULL, stdout=out, stderr=subprocess.STDOUT)


def stop(procs):
    open(os.path.join(top, "stop.flag"), "w").close()
    clean = True
    for p in procs:
        try:
            p.wait(90)
        except subprocess.TimeoutExpired:
            clean = False
            p.kill()
    if not clean:
        print("a client did not stop by itself")
    return clean


def log(name):
    with open(os.path.join(top, name + ".log"), errors="replace") as f:
        return f.read()


prepare()
if test == "table":
    ini("dnetc", 4)
    p = start("dnetc", AUTOSCALE_TABLE="200000")
    try:
        p.wait(300)
    except subprocess.TimeoutExpired:
        p.kill()
    time.sleep(3)
    lines = [l for l in log("dnetc").splitlines() if "TEST" in l]
    print("\n".join(lines))
    sys.exit(0 if lines and "done" in lines[-1] and ", 0 failed" in lines[-1] else 1)
if test == "normal":
    ini("dnetc", 2)
    p = start("dnetc", AUTOSCALE_PKTS="12")
    time.sleep(660)
    ok = stop([p])
    check = [os.path.join(top, "dnetc.log"), "2"]
else:
    ini("feeder", 1, often=3, interval="0:03")
    ini("worker", 3, offline="yes")
    a = start("feeder")
    time.sleep(5)
    b = start("worker")
    time.sleep(760)
    ok = stop([a, b])
    print("worker: %d updates, %d packets done" % (log("worker").count("TEST update"), log("worker").count("Completed")))
    check = [os.path.join(top, "feeder.log"), "1", "24", "200000", os.path.join(top, "worker.log"), "3"]
code = subprocess.call([sys.executable, os.path.join(here, "check.py")] + check)
sys.exit(code if ok else 1)
