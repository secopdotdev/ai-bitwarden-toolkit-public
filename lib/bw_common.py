"""bitward shared Python helpers. Run as a FILE with `python3 -I -B` (never import it, never `python3 -`).

Subcommands (values arrive on stdin, never argv):
  env-set    --root R --file P --key K [--create] [--dry]   stdin = value
  file-write --root R --out P [--force] [--dry]             stdin = bytes
R is the approved repository root the caller (bin/ script) derived from its cwd. --root is required: every write
target must resolve (realpath) inside R, outside any nested repository, and be git-ignored, untracked and owner-only.
Exit codes: 0 ok, 2 usage, 5 refused by policy (including any I/O failure on the target), 70 internal.
Messages never contain values: only key names, paths and fixed reasons.
"""
import argparse
import errno
import fcntl
import importlib
import importlib.util
import os
import re
import secrets
import stat
import subprocess
import sys
import time

sys.dont_write_bytecode = True


class Refuse(Exception):
    """Exit 5. Message is a fixed reason, never a value."""


def die(code, msg):
    sys.stderr.write("bw_common: %s\n" % msg)
    sys.exit(code)


# ---------------------------------------------------------------- target vetting
def _git(args, cwd, literal=False):
    # Whether a path is "git-ignored" must depend only on the repository itself. The caller's environment must not
    # contribute ignore rules: GIT_* is dropped, XDG_CONFIG_HOME (git reads $XDG_CONFIG_HOME/git/config and .../ignore)
    # is dropped, the global and system config are replaced by /dev/null, and core.excludesFile is pinned to /dev/null
    # on the command line (which also beats a repo-local setting and disables git's default ~/.config/git/ignore).
    env = {k: v for k, v in os.environ.items() if not k.startswith("GIT_") and k != "XDG_CONFIG_HOME"}
    env.update({"GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_SYSTEM": "/dev/null", "GIT_CONFIG_NOSYSTEM": "1"})
    if literal:                                      # a file name is a path, not a pathspec (check-ignore rejects this mode: see vet)
        env["GIT_LITERAL_PATHSPECS"] = "1"
    # The target's repo is untrusted: its config must not run programs (fsmonitor, hooks) during the vet.
    neutral = ["-c", "core.fsmonitor=false", "-c", "core.hooksPath=/dev/null", "-c", "protocol.allow=never",
               "-c", "core.excludesFile=/dev/null"]
    try:
        return subprocess.run(["git", "-C", cwd] + neutral + args, env=env, stdin=subprocess.DEVNULL,
                              capture_output=True, text=True)
    except OSError:
        raise Refuse("git check failed")


def _on_windows_mount(path):
    best, fstype = "", ""
    with open("/proc/self/mountinfo") as fh:
        for line in fh:
            f = line.split()
            mp = re.sub(r"\\([0-7]{3})", lambda m: chr(int(m.group(1), 8)), f[4])
            ft = f[f.index("-") + 1]
            if (path == mp or path.startswith(mp.rstrip("/") + "/")) and len(mp) >= len(best):
                best, fstype = mp, ft
    return fstype in ("9p", "drvfs")


def _inside(d, root):
    return d == root or d.startswith(root.rstrip("/") + "/")


def _errname(ex):
    return errno.errorcode.get(getattr(ex, "errno", None), "OSError")


def _tmp_location_problem(gitdir, d):
    """Why the private temp directory <gitdir>/bitward-tmp cannot be used (None if it can). Checked by --dry too."""
    td = os.path.join(gitdir, "bitward-tmp")
    try:
        ts = os.lstat(td)
    except FileNotFoundError:
        ts = None
    except OSError:
        return "no private temp location"
    if ts is None:
        if not os.access(gitdir, os.W_OK | os.X_OK):
            return "no private temp location"
        probe = gitdir
    else:
        if not stat.S_ISDIR(ts.st_mode) or ts.st_uid != os.getuid() or ts.st_mode & 0o022 \
                or not os.access(td, os.W_OK | os.X_OK):
            return "no private temp location"
        probe = td
    if os.stat(probe).st_dev != os.stat(d).st_dev:
        return "no private temp location on the target's device"
    return None


def vet(path, kind, root):
    """Check a write target. kind: 'update' (must exist), 'create' (must not exist, must be git-ignored),
    'file' (new, or existing -> caller decides about --force). The target must resolve inside `root` (the approved
    repository), not inside a nested repository, and be writable by us. Refusals are decided here, so --dry sees them.
    Returns dict(path, dir, name, st, gitdir)."""
    if path.endswith("/") or not path.isprintable():
        raise Refuse("path ends in / or contains a control character")
    p = os.path.abspath(path)
    d, name = os.path.split(p)
    d = os.path.realpath(d)
    t = os.path.join(d, name)
    if not name or not os.path.isdir(d):
        raise Refuse("directory missing")
    if len(name.encode("utf-8", "surrogateescape")) > 255:
        raise Refuse("file name too long")
    rootr = os.path.realpath(root)
    if not _inside(d, rootr):
        raise Refuse("target is outside the approved repository")
    w = d
    while w != rootr:                                  # a nested repository is not the approved one
        if os.path.lexists(os.path.join(w, ".git")):
            raise Refuse("target is inside a nested repository")
        w = os.path.dirname(w)
    if not os.access(d, os.W_OK | os.X_OK):
        raise Refuse("directory is not writable")
    if _on_windows_mount(d):
        raise Refuse("target is on a Windows-mounted drive")
    try:
        st = os.lstat(t)
    except FileNotFoundError:
        st = None
    except OSError as ex:
        raise Refuse("cannot inspect the target (%s)" % _errname(ex))
    if st is not None:
        if stat.S_ISLNK(st.st_mode):
            raise Refuse("target is a symlink")
        if not stat.S_ISREG(st.st_mode):
            raise Refuse("target is not a regular file")
        if st.st_nlink != 1:
            raise Refuse("target is hard-linked")
        if st.st_uid != os.getuid():
            raise Refuse("target is not owned by this user")
        if not st.st_mode & 0o200 or not os.access(t, os.R_OK):
            raise Refuse("target is read-only or unreadable")
        if st.st_mode & 0o111:
            raise Refuse("target is executable")
    if kind == "update" and st is None:
        raise Refuse("target file does not exist (use --create)")
    if kind == "create" and st is not None:
        raise Refuse("target already exists")
    r = _git(["rev-parse", "--is-inside-work-tree"], d)
    gitdir = None
    if r.returncode == 0 and r.stdout.strip() == "true":
        # The name reaches git as a pathspec. git reads a leading ':' as pathspec magic (':.env' and '::.env' mean '.env',
        # ':(top).env' means <top>/.env), so the answer would be about another file. Magic is recognised only at the start of
        # a pathspec: "./" + name pins the name as a plain path. ls-files also gets GIT_LITERAL_PATHSPECS=1 (no glob, no magic) as a
        # second layer; check-ignore refuses that mode ("pathspec magic not supported ... 'literal'"), so it relies on the "./"
        # prefix alone (a glob character in the name can only make it refuse more, never less: an unmatched glob is not ignored).
        if st is not None and _git(["ls-files", "--error-unmatch", "--", "./" + name], d, literal=True).returncode == 0:
            raise Refuse("target is tracked by git")
        if _git(["check-ignore", "-q", "--", "./" + name], d).returncode != 0:
            raise Refuse("target is not git-ignored")
        g = _git(["rev-parse", "--absolute-git-dir"], d)
        if g.returncode != 0:
            raise Refuse("git directory unavailable")
        gitdir = g.stdout.strip()
        why = _tmp_location_problem(gitdir, d)
        if why:
            raise Refuse(why)
    elif r.returncode == 0:
        raise Refuse("target is inside a git directory")
    elif "not a git repository" in r.stderr:
        raise Refuse("target is not inside a git work tree")
    else:
        raise Refuse("git check failed")
    return {"path": t, "dir": d, "name": name, "st": st, "gitdir": gitdir}


def _sweep(tfd):
    """Remove our own stale temp files (a writer that was killed) from the temp directory."""
    now = time.time()
    for n in os.listdir(tfd):
        if not re.fullmatch(r"[0-9a-f]{16}", n):
            continue
        try:
            s = os.lstat(n, dir_fd=tfd)
            if stat.S_ISREG(s.st_mode) and s.st_uid == os.getuid() and now - s.st_mtime > STALE_TMP_SECS:
                os.unlink(n, dir_fd=tfd)
        except OSError:
            pass


STALE_TMP_SECS = 600


def locked_write(path, kind, build, root, force=False, dry=False):
    """Vet, then (under a per-directory flock) re-vet, build new bytes from the old, and atomically replace.
    After the re-vet every step goes through file descriptors of the vetted directory, so a parent swapped for a
    symlink afterwards cannot redirect the write."""
    info = vet(path, kind, root)
    if kind == "file" and info["st"] is not None and not force:
        raise Refuse("target exists (use --force)")
    if dry:
        return info
    dfd = os.open(info["dir"], os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
    gfd = tfd = None
    tmpname = None
    try:
        fcntl.flock(dfd, fcntl.LOCK_EX)
        info = vet(path, kind, root)                 # re-check under the lock
        if not os.path.samestat(os.fstat(dfd), os.stat(info["dir"])):
            raise Refuse("target directory changed during write")
        if kind == "file" and info["st"] is not None and not force:
            raise Refuse("target exists (use --force)")
        old = None
        if info["st"] is not None:
            fd = os.open(info["name"], os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=dfd)
            with os.fdopen(fd, "rb") as fh:
                fs = os.fstat(fh.fileno())
                if not stat.S_ISREG(fs.st_mode) or fs.st_ino != info["st"].st_ino:
                    raise Refuse("target changed during write")
                old = fh.read()
        data = build(old)
        gfd = os.open(info["gitdir"], os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
        try:
            os.mkdir("bitward-tmp", 0o700, dir_fd=gfd)
        except FileExistsError:
            pass
        tfd = os.open("bitward-tmp", os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW, dir_fd=gfd)
        ts = os.fstat(tfd)
        if ts.st_uid != os.getuid() or ts.st_mode & 0o022:
            raise Refuse("no private temp location")
        if ts.st_dev != os.fstat(dfd).st_dev:
            raise Refuse("no private temp location on the target's device")
        _sweep(tfd)
        tmpname = secrets.token_hex(8)
        fd = os.open(tmpname, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600, dir_fd=tfd)
        with os.fdopen(fd, "wb") as fh:
            fh.write(data)
            fh.flush()
            os.fchmod(fh.fileno(), 0o600)
            os.fsync(fh.fileno())
        cur = None
        try:
            cur = os.lstat(info["name"], dir_fd=dfd)
        except FileNotFoundError:
            pass
        if (cur is None) != (info["st"] is None) or (cur is not None and cur.st_ino != info["st"].st_ino):
            raise Refuse("target changed during write")
        os.replace(tmpname, info["name"], src_dir_fd=tfd, dst_dir_fd=dfd)   # anchored to the vetted inode, not a path
        tmpname = None
        os.fsync(dfd)
        return info
    finally:
        if tmpname and tfd is not None:
            try:
                os.unlink(tmpname, dir_fd=tfd)
            except OSError:
                pass
        for x in (tfd, gfd, dfd):
            if x is not None:
                try:
                    os.close(x)
                except OSError:
                    pass


# ---------------------------------------------------------------- env-set
KEY_RE = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*$")


def _merge_lines():
    # The ai-dotenv-cli-toolkit checkout beside this toolkit, found from this file's own resolved path.
    # No environment override.
    root = os.path.dirname(os.path.dirname(os.path.realpath(__file__)))
    src = os.path.join(os.path.dirname(root), "ai-dotenv-cli-toolkit", "src")
    pkg = os.path.join(src, "env_toolkit")

    def trusted(f):
        try:
            st = os.stat(f)
        except OSError:
            raise Refuse("env-toolkit not found at %s" % f)
        if st.st_uid != os.getuid() or st.st_mode & 0o022:
            raise Refuse("env-toolkit path %s is not owned by this user or is group/world-writable "
                         "(operator: chmod -R go-w %s)" % (f, src))

    # Code is imported from here with the value in memory: the source dir, the package dir and everything in the
    # package (modules, caches, subdirectories) must be ours and not writable by group or others.
    trusted(src)
    trusted(pkg)
    for must in ("__init__.py", "core.py"):
        trusted(os.path.join(pkg, must))
    for root, dirs, files in os.walk(pkg):
        for n in dirs:
            if os.path.islink(os.path.join(root, n)):
                raise Refuse("env-toolkit contains a symlinked directory (%s)" % os.path.join(root, n))
        for n in dirs + files:
            trusted(os.path.join(root, n))
    # Loaded by path from the checked tree: src is never put on sys.path (a module planted in it cannot shadow the
    # standard library) and an env_toolkit installed in this Python is not used.
    spec = importlib.util.spec_from_file_location("env_toolkit", os.path.join(pkg, "__init__.py"),
                                                  submodule_search_locations=[pkg])
    sys.modules["env_toolkit"] = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(sys.modules["env_toolkit"])
    logical_lines = importlib.import_module("env_toolkit.core").logical_lines   # the only library function used

    def merge_lines(text, key, new_line):
        """Replace every KEY= assignment in text with new_line, or append it; return (text, replaced).
        logical_lines keeps a quoted value that spans lines as one item, so all of it is replaced. A replaced value that
        holds NAME= lines is refused instead: a stray quote would otherwise delete the other keys."""
        parts = logical_lines(text, keepends=True)
        assign = re.compile(r"(?:export\s+)?%s=" % key)
        replaced = False
        for i, part in enumerate(parts):
            if assign.match(part.strip()):
                # the base64 padding inside a PEM block looks like NAME=, so inside those blocks only padding lines are ignored
                rest = re.sub(r"-----BEGIN [^\r\n]*?-----.*?-----END [^\r\n]*?-----",
                              lambda m: re.sub(r"(?m)^[A-Za-z0-9+/]+={1,2}\r?$", "", m.group(0)), part, flags=re.S)
                if any(re.match(r"\s*(?:export\s+)?[A-Za-z_][A-Za-z0-9_]*=", x) for x in rest.splitlines()[1:]):
                    raise Refuse("the value of %s in the file spans lines that look like other assignments "
                                 "(a stray quote?); nothing written, fix the file first" % key)
                parts[i] = new_line + part[len(part.rstrip("\r\n")):]
                replaced = True
        out = "".join(parts)
        if not replaced:
            out += ("" if out == "" or out.endswith("\n") else "\n") + new_line + "\n"
        return out, replaced

    return merge_lines


def value_problem(v):
    """Return a fixed reason string if v cannot be stored safely as KEY='v' in a dotenv line, else None."""
    if v == "":
        return "empty value"
    if not v.isprintable():
        return "contains a control or line-break character"
    if "'" in v or "\\" in v:
        return "contains a quote or backslash"
    if "${" in v:
        return "contains ${ (would be interpolated by some parsers)"
    if len(v) > 4096:
        return "too long"
    return None


def _say(line):
    """Report on stdout after the write has happened. A closed or full stdout must not turn a done write into a failure."""
    try:
        sys.stdout.write(line + "\n")
        sys.stdout.flush()
    except OSError:
        try:
            os.dup2(os.open(os.devnull, os.O_WRONLY), 1)
        except OSError:
            pass


def cmd_env_set(a):
    if not KEY_RE.match(a.key):
        die(2, "invalid variable name")
    kind = "create" if a.create else "update"
    if a.dry:
        locked_write(a.file, kind, None, a.root, dry=True)
        _merge_lines()                               # an untrusted importer tree is refused before the secret is fetched
        return
    raw = sys.stdin.buffer.read()
    try:
        value = raw.decode("utf-8")
    except UnicodeDecodeError:
        raise Refuse("value for %s is not valid UTF-8" % a.key)
    why = value_problem(value)
    if why:
        raise Refuse("value for %s cannot be stored safely (%s)" % (a.key, why))
    merge_lines = _merge_lines()
    result = {}

    def build(old):
        text = old.decode("utf-8", "surrogateescape") if old is not None else ""
        out, replaced = merge_lines(text, a.key, "%s='%s'" % (a.key, value))
        result["action"] = "replaced" if replaced else "added"
        return out.encode("utf-8", "surrogateescape")

    info = locked_write(a.file, kind, build, a.root)
    _say("%s %s in %s" % (a.key, result["action"], info["path"]))


def cmd_file_write(a):
    if a.dry:
        locked_write(a.out, "file", None, a.root, force=a.force, dry=True)
        return
    data = sys.stdin.buffer.read()
    if not data:
        raise Refuse("empty content")
    info = locked_write(a.out, "file", lambda old: data, a.root, force=a.force)
    _say("wrote %s" % info["path"])


def main():
    ap = argparse.ArgumentParser(prog="bw_common")
    sub = ap.add_subparsers(dest="c", required=True)
    e = sub.add_parser("env-set")
    e.add_argument("--root", required=True)
    e.add_argument("--file", required=True)
    e.add_argument("--key", required=True)
    e.add_argument("--create", action="store_true")
    e.add_argument("--dry", action="store_true")
    f = sub.add_parser("file-write")
    f.add_argument("--root", required=True)
    f.add_argument("--out", required=True)
    f.add_argument("--force", action="store_true")
    f.add_argument("--dry", action="store_true")
    a = ap.parse_args()
    try:
        {"env-set": cmd_env_set, "file-write": cmd_file_write}[a.c](a)
    except Refuse as ex:
        die(5, "refused by policy: %s" % ex)
    except SystemExit:
        raise
    except OSError as ex:                        # I/O failure on the target (race, quota, EACCES): a refusal, not a crash
        die(5, "refused by policy: cannot write the target (%s)" % _errname(ex))
    except BaseException as ex:                  # never print exception text: it may contain a value
        die(70, "internal error (%s)" % type(ex).__name__)


if __name__ == "__main__":
    main()
