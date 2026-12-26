"""bw-suggest engine. Run only as `python3 -I -B lib/bw_suggest.py hints ROOT`, `... maprows MAPFILE ROOT [ROOT...]` or `... match [MAPFILE ROOT [ROOT...]]`.

hints ROOT : collect non-secret hints from the approved repo root and print `hint<TAB>query` lines (no vault involved, no stdin).
             Sources, and no others: host of the remote URLs in ROOT/.git/config (read as text, `git` is never run) and variable NAMES
             of top-level *.example / *.sample / *.template files (a URL value contributes host[:port] only; every other value is
             discarded unread). Regular files only, no symlinks, resolved path inside ROOT, top level only, 256 KB cap, never a file
             that is not a template (so never .env or .env.*), never an owner-only file (what bw-env-set / bw-file write).
maprows MAPFILE ROOT [ROOT...] : print the project-map rows (lib/bw-suggest-map.tsv, passed by bin/bw-suggest from the lib directory, never chosen by the
             caller's environment) whose REPO matches any ROOT relative to $HOME (`*` is the only wildcard; a ROOT outside $HOME matches nothing);
             one or more roots, identical rows printed once, in order. bin/bw-suggest passes the cwd's repo root and every directory above it up to the
             outermost approved one (all of them contain the cwd), so a worktree also gets its parent repo's rows.
             Static, operator-written; the vault is not involved and no file of the repo is read.
match      : stdin = full `bw list items` JSON (never searched beyond the bw-find keys, never printed); fd 3 = NUL-separated, no secret:
             scope (empty = the whole vault, else that folder and below), folders-json, format (lines|json), then hint, query pairs.
             Matching is the bw-find matcher (lib/bw_find.py, loaded by file path because -I removes the script directory from
             sys.path) over the same in-scope entries as bw-find (whole vault, not trashed).
             With MAPFILE ROOT [ROOT...] the matching map rows are printed first (before the hint lines): lines `@map VAR ROLE ENTRY FOLDER USABLE ACTION
             CONFIDENCE NAME` (9 TAB fields; NAME, vault text, is LAST and sanitized, so it cannot forge another column: FOLDER is empty for
             an entry with no folder; USABLE is true|false, or `missing` when the id is not in the vault, or `-` when no entry exists yet);
             json objects with "source": "map", "untrusted_hint": false and the same fields. ENTRY is looked up by id in the same listing
             (whole vault, not trashed). Never fails the run for a missing id.
Output carries only hints (names/hosts), queries, ids, entry names, usernames, folder and `usable` (true only for folder claude or below
with re-prompt off: the entry the secret-use commands accept). Exit: 0 ok, 2 usage, 70 internal.
"""
import importlib.util
import json
import os
import re
import stat
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
MAX_FILE = 256 * 1024
MAX_HINTS = 64
MAX_STDIN = 64 * 1024 * 1024
TEMPLATE_SUFFIXES = (".example", ".sample", ".template")
SECOND_LEVEL = frozenset(("co", "com", "org", "net", "gov", "edu", "ac"))
HINT_SHAPE = re.compile(r"^[A-Za-z0-9._-]{1,100}(?::[0-9]{1,5})?$")
# First column of every map line in `lines` format. It contains '@', which HINT_SHAPE never accepts, so no hint (a remote host or a template
# URL host from the repo: anyone may write those) can print a line that starts like a map line.
MAP_TAG = "@map"
MAP_REPO = re.compile(r"^[A-Za-z0-9._*/@+-]{1,200}$")
MAP_VAR = re.compile(r"^[A-Za-z0-9_*]{1,80}$")
MAP_UUID = re.compile(r"^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$")
MAP_ROLES = frozenset(("ro", "rw", "ops", "admin", "api", "smtp", "ssh"))
MAP_ACTIONS = frozenset(("use", "move", "split", "create", "none"))
MAP_CONFS = frozenset(("high", "medium", "low"))
MAX_MAP = 256 * 1024
FILE_NAME = re.compile(r"^[A-Za-z0-9._-]{1,100}$")
VAR_LINE = re.compile(r"^\s*(?:export\s+)?([A-Za-z_][A-Za-z0-9_]{0,63})\s*=(.*)$")
URL_VALUE = re.compile(r"^[A-Za-z][A-Za-z0-9+.\-]{0,20}://")
REMOTE_SECTION = re.compile(r'^\s*\[\s*remote\s+"[^"\n]{0,100}"\s*\]\s*(?:[#;].*)?$', re.I)
OTHER_SECTION = re.compile(r"^\s*\[")
MAX_LINE = 2048   # a longer .git/config line is skipped unread
MAX_LINES = 2000  # lines of .git/config scanned


class Usage(Exception):
    pass


def load_find():
    spec = importlib.util.spec_from_file_location("bw_find_matcher", os.path.join(HERE, "bw_find.py"))
    if spec is None or spec.loader is None:
        raise ImportError("bw_find.py not loadable")
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


# ---- safe file reading --------------------------------------------------------------------------------------------------------
def read_regular(root, rel, shared_only):
    """Text of root/rel, or None. Regular file (lstat, no symlink in any component), resolved path inside root, size cap,
    opened with O_NOFOLLOW and re-checked on the descriptor. shared_only: skip an owner-only file (bw-env-set / bw-file output)."""
    try:
        real_root = os.path.realpath(root)
        path = root
        for part in rel[:-1]:
            path = os.path.join(path, part)
            if not stat.S_ISDIR(os.lstat(path).st_mode):
                return None
        path = os.path.join(path, rel[-1])
        st = os.lstat(path)
        if not stat.S_ISREG(st.st_mode) or st.st_size > MAX_FILE:
            return None
        if shared_only and not st.st_mode & 0o044:
            return None
        real = os.path.realpath(path)
        if not real.startswith(real_root.rstrip(os.sep) + os.sep):
            return None
        fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK | os.O_CLOEXEC)
    except (OSError, ValueError):
        return None
    try:
        st2 = os.fstat(fd)
        if not stat.S_ISREG(st2.st_mode) or (st2.st_ino, st2.st_dev) != (st.st_ino, st.st_dev):
            return None
        chunks, n = [], 0
        while n <= MAX_FILE:
            b = os.read(fd, 65536)
            if not b:
                break
            chunks.append(b)
            n += len(b)
        if n > MAX_FILE:
            return None
        return b"".join(chunks).decode("utf-8", "replace")
    except OSError:
        return None
    finally:
        os.close(fd)


# ---- hints ----------------------------------------------------------------------------------------------------------------------
def host_label(host):
    """github.com -> github, api.github.com -> github, example.co.uk -> example, redis -> redis; IPs and localhost have no label."""
    labels = host.lower().split(".")
    if len(labels) > 1:
        labels = labels[:-1]
        if len(labels) > 1 and labels[-1] in SECOND_LEVEL:
            labels = labels[:-1]
    label = labels[-1]
    if host == "localhost" or len(label) < 2 or not re.match(r"^[a-z0-9-]+$", label) or label.isdigit():
        return None
    return label


def remote_host(bf, value):
    """Host of a git remote URL (https://u:p@h/x, ssh://git@h:22/x, git@h:org/x); never userinfo, port or path. None if not a host."""
    v = value.strip().strip('"')
    if "://" in v:
        u = bf.parse_uri(v, False)
        return None if u is None or u.is_ip else u.host
    head, sep, rest = v.partition(":")
    if not sep or "/" in head or not head or "@" in rest:
        return None  # a local path, or an '@' after the first ':' (userinfo with a password: never guess)
    host = head.rsplit("@", 1)[-1].lower()
    u = bf.parse_uri(host, False)
    return None if u is None or u.is_ip or u.port is not None else u.host


def url_value(line):
    """Value of a `url =` or `pushurl =` line, else ''. Plain str methods: linear, no backtracking."""
    key, sep, val = line.partition("=")
    return val.strip() if sep and key.strip().lower() in ("url", "pushurl") else ""


def git_hosts(bf, root):
    text = read_regular(root, (".git", "config"), False)
    out, in_remote = [], False
    for line in (text or "").splitlines()[:MAX_LINES]:
        if len(line) > MAX_LINE:
            continue
        if OTHER_SECTION.match(line):
            in_remote = bool(REMOTE_SECTION.match(line))
            continue
        h = remote_host(bf, url_value(line)) if in_remote else None
        if h:
            out.append(h)
    return out


def load_aliases():
    rules = []
    with open(os.path.join(HERE, "bw-suggest-aliases.tsv"), encoding="utf-8") as f:
        for line in f:
            line = line.rstrip("\n")
            if not line or line.startswith("#"):
                continue
            pat, _t, query = line.partition("\t")
            if not re.match(r"^[A-Za-z0-9_*]{1,64}$", pat) or not re.match(r"^[a-z0-9]{1,40}$", query):
                continue
            rules.append((re.compile("^" + ".*".join(re.escape(p) for p in pat.upper().split("*")) + "$"), query))
    return rules


def env_names(bf, root):
    """(NAME, host[:port] or None) for each assignment in the top-level template files. The value itself is never kept."""
    try:
        names = sorted(e.name for e in os.scandir(root) if e.name.endswith(TEMPLATE_SUFFIXES) and FILE_NAME.match(e.name))
    except OSError:
        return []
    out = []
    for name in names:
        text = read_regular(root, (name,), True)
        for line in (text or "").splitlines():
            m = VAR_LINE.match(line)
            if not m:
                continue
            value, hostport = m.group(2).strip().strip("\"'"), None
            if URL_VALUE.match(value):
                u = bf.parse_uri(value, False)
                if u is not None and not u.is_ip:
                    hostport = u.host + (":" + str(u.port) if u.port else "")
            out.append((m.group(1), hostport))
    return out


def collect(root):
    bf = load_find()
    rules = load_aliases()
    seen, hints = set(), []

    def add(hint, query):
        if query and HINT_SHAPE.fullmatch(hint) and (hint, query) not in seen and len(hints) < MAX_HINTS:
            seen.add((hint, query))
            hints.append((hint, query))

    for h in git_hosts(bf, root):
        add(h, host_label(h))
    for name, hostport in env_names(bf, root):
        for rx, query in rules:
            if rx.match(name.upper()):
                add(name, query)
        if hostport:
            add(hostport, host_label(hostport.partition(":")[0]))
    return hints


# ---- project map ----------------------------------------------------------------------------------------------------------------
def repo_rel(root):
    """ROOT relative to $HOME (symlinks resolved), or None when HOME is unset or ROOT is HOME or outside it."""
    home = os.environ.get("HOME", "")
    if not home.startswith("/") or not isinstance(root, str) or not root:
        return None
    try:
        home, root = os.path.realpath(home).rstrip("/"), os.path.realpath(root)
    except (OSError, ValueError):
        return None
    if not home or not root.startswith(home + "/"):
        return None
    return root[len(home) + 1:]


def map_rows(mapfile, root, *more):
    """Rows for ROOT and any extra roots (the covering approved root), deduplicated, in order."""
    out = []
    for r in (root,) + more:
        for row in map_rows_one(mapfile, r):
            if row not in out:
                out.append(row)
    return out


def map_rows_one(mapfile, root):
    """[(var, role, entry, action, confidence)] of the map rows whose REPO matches ROOT; malformed rows are skipped, a missing or
    unreadable map is no rows. Only fixed-shape fields are kept."""
    rel = repo_rel(root)
    if rel is None:
        return []
    try:
        with open(mapfile, "rb") as f:
            text = f.read(MAX_MAP + 1)
    except OSError:
        return []
    if len(text) > MAX_MAP:
        return []
    rows = []
    for line in text.decode("utf-8", "replace").splitlines():
        if not line or line.startswith("#"):
            continue
        f = line.split("\t")
        if len(f) != 6:
            continue
        repo, var, role, entry, action, conf = f
        if not (MAP_REPO.match(repo) and MAP_VAR.match(var) and role in MAP_ROLES and (entry == "-" or MAP_UUID.match(entry))
                and action in MAP_ACTIONS and conf in MAP_CONFS):
            continue
        if re.match("^" + ".*".join(re.escape(x) for x in repo.split("*")) + "$", rel):
            rows.append((var, role, entry, action, conf))
    return rows


def map_lookup(bf, folders, items, rows):
    """Map rows with the vault facts of their entry: (var, role, entry, name, folder, usable, found, action, conf)."""
    by_id = {}
    for it, folder_name in bf.in_scope("", folders, items):
        by_id[it["id"]] = (bf.clean(it.get("name")), None if folder_name is None else bf.clean(folder_name), bf.is_usable(it, folder_name))
    out = []
    for var, role, entry, action, conf in rows:
        if entry == "-":
            out.append((var, role, entry, None, None, None, None, action, conf))
        elif entry in by_id:
            n, fo, us = by_id[entry]
            out.append((var, role, entry, n, fo, us, True, action, conf))
        else:
            out.append((var, role, entry, None, None, None, False, action, conf))
    return out


# ---- matching -------------------------------------------------------------------------------------------------------------------
def read_meta():
    with open(3, "rb", closefd=False) as f:
        raw = f.read(MAX_STDIN)
    parts = raw.split(b"\0")
    if len(parts) < 4 or parts[-1] != b"" or len(parts) % 2:
        raise Usage("bad request")
    vals = [p.decode("utf-8", "replace") for p in parts[:-1]]
    return vals[0], vals[1], vals[2], list(zip(vals[3::2], vals[4::2]))


def match_all(bf, scope, folders, items, pairs):
    cands = []
    for it, folder_name in bf.in_scope(scope, folders, items):
        keys = bf.search_keys(it, bf.sites_of(it), folder_name)
        username = bf.as_dict(it.get("login")).get("username")
        cands.append((keys, bf.clean(it.get("name")), bf.clean(it["id"]), bf.clean(username), None if folder_name is None else bf.clean(folder_name), bf.is_usable(it, folder_name)))
    res = []
    for hint, query in pairs:
        q = bf.norm(query)
        hits = []
        for keys, name, iid, user, folder, usable in cands:
            best = max((bf.WEIGHT[c] for c in bf.KEY_ORDER if q and any(q in s for s in keys[c])), default=0)
            if best:
                hits.append((-best, name.casefold(), iid, name, user, folder, usable))
        hits.sort(key=lambda h: h[:5])
        res.append((hint, query, [h[2:] for h in hits]))
    return res


def run_match(mapfile=None, root=None, *more):
    scope, folders_json, fmt, pairs = read_meta()
    if fmt not in ("lines", "json"):
        raise Usage("bad request")
    bf = load_find()
    items = json.loads(sys.stdin.buffer.read(MAX_STDIN))
    folders = json.loads(folders_json)
    if not isinstance(items, list) or not isinstance(folders, list):
        raise ValueError("not a list")
    res = match_all(bf, scope, folders, items, pairs)
    maps = map_lookup(bf, folders, items, map_rows(mapfile, root, *more)) if mapfile is not None else []
    if fmt == "json":
        mjson = [{"source": "map", "var": v, "role": r, "entry": e, "name": n, "folder": fo, "usable": us, "found": fd, "action": a,
                  "confidence": c, "untrusted_hint": False} for v, r, e, n, fo, us, fd, a, c in maps]
        text = json.dumps(mjson + [{"hint": h, "query": q, "untrusted_hint": True,
                            "matches": [{"id": i, "name": n, "username": u, "folder": f, "usable": ok} for i, n, u, f, ok in ms]} for h, q, ms in res],
                          indent=2, ensure_ascii=False) + "\n"
    else:
        lines = []
        for v, r, e, n, fo, us, fd, a, c in maps:
            if e == "-":
                tail = ("", "-", a, c, "")
            elif not fd:
                tail = ("", "missing", a, c, "")
            else:
                tail = (fo or "", "true" if us else "false", a, c, n)      # the vault-controlled name goes last (already cleaned: no TAB, no control)
            lines.append("\t".join((MAP_TAG, v, r, e) + tail))
        for h, q, ms in res:
            lines += ["\t".join((h, q, i, n, u, f or "", "true" if ok else "false")) for i, n, u, f, ok in ms] or ["\t".join((h, q, "-", "no match"))]
        text = "".join(x + "\n" for x in lines)
    try:
        sys.stdout.write(text)
        sys.stdout.flush()
    except (OSError, ValueError):
        try:  # keep the interpreter's exit flush from turning this into status 120
            os.dup2(os.open(os.devnull, os.O_WRONLY), 1)
        except OSError:
            pass
        return 70
    return 0


def run_maprows(mapfile, root, *more):
    sys.stdout.write("".join("\t".join(r) + "\n" for r in map_rows(mapfile, root, *more)))
    sys.stdout.flush()
    return 0


def run_hints(root):
    if not os.path.isdir(root):
        raise Usage("bad request")
    text = "".join("%s\t%s\n" % hq for hq in collect(root))
    sys.stdout.write(text)
    sys.stdout.flush()
    return 0


def main():
    try:
        if len(sys.argv) == 3 and sys.argv[1] == "hints":
            rc = run_hints(sys.argv[2])
        elif len(sys.argv) >= 4 and sys.argv[1] == "maprows":
            rc = run_maprows(*sys.argv[2:])
        elif len(sys.argv) == 2 and sys.argv[1] == "match":
            rc = run_match()
        elif len(sys.argv) >= 4 and sys.argv[1] == "match":
            rc = run_match(*sys.argv[2:])
        else:
            raise Usage("bad request")
    except Usage as e:
        sys.stderr.write("bw-suggest: %s\n" % e)
        rc = 2
    except BaseException:  # never a traceback: it could quote part of the input
        sys.stderr.write("bw-suggest: internal error\n")
        rc = 70
    try:
        sys.stderr.flush()
    except (OSError, ValueError):
        pass
    sys.exit(rc)


if __name__ == "__main__":
    main()
