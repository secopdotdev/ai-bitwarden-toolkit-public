"""bw-run helper: run CMD with secret env vars, mask accidental echoes. Run as a FILE: `python3 -I -B bw_run.py`.

  bw_run.py [--clean-env] [--no-mask] -- CMD [ARGS...]      fd 3 = NUL-terminated records NAME\0VALUE\0 ...
A record named "@stdin" is fed to the command's standard input instead of being exported.
Exit: the command's own code (128+signal if killed); 125 on any failure before the command started
(stderr then ends in "(before run; code N)").
Masking is accident-prevention (exact, per-line, base64, url-encoded and json-escaped forms of values >= 4 bytes),
not a security boundary. Messages never contain values.
"""
import argparse
import base64
import fcntl
import json
import os
import re
import signal
import subprocess
import sys
import threading
import urllib.parse

sys.dont_write_bytecode = True
NAME_RE = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*$")
STRIP_PREFIXES = ("BW_", "BWS_", "BITWARD", "BWC_")
# bash/sh startup hooks and options: the toolkit's own shell mutates SHELLOPTS (errexit, nounset, privileged) and an ambient
# BASH_ENV/ENV would run code in a bash/sh child that holds secrets, so none of them reach the command.
STRIP_NAMES = ("SHELLOPTS", "BASHOPTS", "BASH_ENV", "ENV")
STARTED = [False]
KEEP_CLEAN = ("PATH", "HOME", "USER", "LOGNAME", "LANG", "LC_ALL", "TERM", "TMPDIR", "SHELL", "XDG_RUNTIME_DIR")


def die(msg):
    try:
        sys.stderr.write("bw_run: %s (before run; code 70)\n" % msg)    # stderr may be closed: still exit 125
        sys.stderr.flush()
    except Exception:
        pass
    sys.exit(125)


def fix_std_fds():
    """A closed stdout/stderr may have been reused by another descriptor (e.g. the launching shell's script file) before
    this process started; make fd 1 and 2 writable (/dev/null) so neither the pumps nor the exit flush can fail."""
    bad = []
    for fd in (1, 2):
        try:
            mode = fcntl.fcntl(fd, fcntl.F_GETFL) & os.O_ACCMODE
        except OSError:
            mode = None
        if mode not in (os.O_WRONLY, os.O_RDWR):
            bad.append(fd)
    if not bad:
        return
    null = os.open(os.devnull, os.O_RDWR)              # may itself land on fd 1 or 2 when that one was closed
    for fd in bad:
        if null != fd:
            os.dup2(null, fd)
    if null not in (1, 2):
        os.close(null)


def out_stream(stream):
    """Binary stream for the pump; a closed standard stream (sys.stdout is None) becomes /dev/null."""
    return stream.buffer if stream is not None else open(os.devnull, "wb")


def variants(v):
    out = set()
    for part in [v] + v.replace(b"\r\n", b"\n").split(b"\n"):
        if len(part) < 4:
            continue
        out.add(part)
        out.add(base64.b64encode(part))
        out.add(base64.b64encode(part + b"\n"))          # `echo "$S" | base64` encodes the newline too
        out.update(base64.encodebytes(part).split() + base64.encodebytes(part + b"\n").split())   # wrapped at 76 columns
        out.add(urllib.parse.quote_from_bytes(part, safe="").encode())
        out.add(json.dumps(part.decode("utf-8", "replace"))[1:-1].encode())
    return [s for s in out if len(s) >= 4]


def pump(src, dst, masks, child):
    for line in iter(src.readline, b""):
        for s in masks:
            line = line.replace(s, b"***")
        try:
            dst.write(line)
            dst.flush()
        except OSError:                       # consumer went away (e.g. BrokenPipeError): stop, do not block the child
            null = os.open(os.devnull, os.O_WRONLY)
            os.dup2(null, dst.fileno())       # exit-time flush must not fail again (that would exit 120)
            os.close(null)
            src.close()                       # child and any grandchild holding the pipe get SIGPIPE on next write
            try:
                child.kill()
            except OSError:
                pass
            return


def read_records():
    with os.fdopen(3, "rb", closefd=True) as fh:
        parts = fh.read().split(b"\0")
    if parts and parts[-1] == b"":
        parts.pop()
    if len(parts) % 2:
        raise ValueError("odd record count")
    return [(parts[i].decode(), parts[i + 1]) for i in range(0, len(parts), 2)]


def main():
    streams = (sys.stdout, sys.stderr)                 # as Python saw them at startup (None = that fd was closed)
    fix_std_fds()
    ap = argparse.ArgumentParser(prog="bw_run")
    ap.add_argument("--clean-env", action="store_true")
    ap.add_argument("--no-mask", action="store_true")
    ap.add_argument("cmd", nargs=argparse.REMAINDER)
    a = ap.parse_args()
    cmd = a.cmd[1:] if a.cmd[:1] == ["--"] else a.cmd
    if not cmd:
        die("no command")
    try:
        records = read_records()
    except Exception as e:
        die("bad secret records (%s)" % type(e).__name__)
    env = {k: v for k, v in os.environ.items() if not k.startswith(STRIP_PREFIXES) and k not in STRIP_NAMES}
    if a.clean_env:
        env = {k: v for k, v in env.items() if k in KEEP_CLEAN}
    feed, masks = None, []
    for name, val in records:
        if name == "@stdin":
            feed = val
        elif NAME_RE.match(name):
            env[name] = val.decode("utf-8", "surrogateescape")
        else:
            die("bad variable name")
        masks.extend(variants(val))
    masks = sorted(set(masks), key=len, reverse=True)
    pipe = None if a.no_mask else subprocess.PIPE
    out, err = out_stream(streams[0]), out_stream(streams[1])       # resolved before the command starts
    try:
        p = subprocess.Popen(cmd, env=env, stdin=subprocess.PIPE if feed is not None else None, stdout=pipe, stderr=pipe)
    except OSError:
        die("cannot start command")
    STARTED[0] = True
    for sig in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP):
        signal.signal(sig, lambda n, f: p.send_signal(n))
    threads = []
    if not a.no_mask:
        threads = [threading.Thread(target=pump, args=(p.stdout, out, masks, p)),
                   threading.Thread(target=pump, args=(p.stderr, err, masks, p))]
        for t in threads:
            t.start()
    if feed is not None:
        try:
            p.stdin.write(feed)
            p.stdin.close()
        except OSError:
            pass
    rc = p.wait()
    for t in threads:
        t.join()
    sys.exit(rc if rc >= 0 else 128 - rc)


if __name__ == "__main__":
    try:
        main()
    except SystemExit:
        raise
    except BaseException as e:               # type name only: messages may carry values
        try:
            sys.stderr.write("bw_run: internal error (%s) %s\n" % (
                type(e).__name__, "(command may have started)" if STARTED[0] else "(before run; code 70)"))
        except Exception:
            pass
        sys.exit(125)
