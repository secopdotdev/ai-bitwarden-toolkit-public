"""Test helper: poll /proc/<pid>/cmdline of every process created while it runs and record any argument that carries a toolkit
secret (BWC_PW=, BW_SESSION=, BW_CLIENTSECRET=, BW_CLIENTID=, BWS_ACCESS_TOKEN=) or one of the dummy secret values.
Usage: python3 -I -B argvscan.py OUTFILE READYFILE STOPFILE   (writes READYFILE once polling, stops when STOPFILE exists)
Dummy values only; unprivileged (reads /proc/sys/kernel/ns_last_pid for the newest pid, walks the new pids)."""
import os
import sys

out, ready, stop = sys.argv[1:4]
PFX = (b"BWC_PW=", b"BW_SESSION=", b"BW_CLIENTSECRET=", b"BW_CLIENTID=", b"BWS_ACCESS_TOKEN=")
VALS = (b"dummy-master-pw", b"dummy-client-secret", b"dummy-client-id", b"ZHVtbXktc2Vzc2lvbi1rZXk")
seen = set()
npids = 0


def last():
    with open("/proc/sys/kernel/ns_last_pid") as f:
        return int(f.read())


base = last()
open(ready, "w").close()
n = 0
while True:
    n += 1
    if n % 500 == 0 and os.path.exists(stop):
        break
    hi = last()
    lo = base if 0 <= hi - base < 4000 else max(1, hi - 200)       # pid counter wrapped or jumped: look at the newest only
    for p in range(lo, hi + 4):
        try:
            with open("/proc/%d/cmdline" % p, "rb") as f:
                c = f.read()
        except OSError:
            continue
        npids += 1
        for a in c.split(b"\0"):
            if a.startswith(PFX) or any(v in a for v in VALS):
                seen.add("%s... in argv of a `%s` process" % (a.split(b"=")[0].decode(errors="replace"), c.split(b"\0")[0].decode(errors="replace")))
    base = hi
with open(out, "w") as f:
    f.write("\n".join(sorted(seen)) + ("\n" if seen else ""))
    f.write("# pids inspected: %d\n" % npids)
