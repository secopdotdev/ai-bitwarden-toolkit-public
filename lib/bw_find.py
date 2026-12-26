"""bw-find engine: scope filter, matching, ranking and the allow-list output. Run only as `python3 -I -B lib/bw_find.py`.

stdin : the full `bw list items` JSON (it holds secrets; they are never searched, never copied and never printed).
fd 3  : NUL-separated metadata that carries no secret (written by bin/bw-find with the printf builtin, never in argv):
        scope (a folder name: that folder and below; EMPTY = the whole vault), folders-json, any(0|1), user, url, field, type, limit, format, then the TERMS (one field each).
        An empty filter field means "not given".
stdout: the result (json | lines | ids). stderr: one line on a miss (what to do next), or one line on a usage error. Exit: 0 ok, 2 usage, 6 no match, 70 internal.

Searchable keys (and only these, all of them are printed): name, username, URI host, folder name, custom field NAMES, item type name.
Never searched and never printed: notes, password, TOTP, SSH key, card data, any field value, password history, URI path/query/fragment.
Every output record is built field by field from an allow-list below; an item is never copied.
Lookups cover the whole vault (not trashed); using a secret stays limited to folder `claude` and below with re-prompt off (lib/bw-common.sh).
Opt-in --scan-notes (the format field is "json+scan-notes"): the notes of the result items go through one batched `gitleaks stdin` call (plus a rescan of the notes of any straddling match; over a
pipe only: never argv, env or a file); each JSON record then also has `notes_secret_rules`, the sorted rule ids gitleaks reported ([] for a clean or
absent note). Only RuleID is kept; Secret, Match, Line and Fingerprint are never copied. A missing or failing gitleaks is exit 70, never an empty list.
Each record says so: `usable` is true only for folder USABLE_FOLDER or below with re-prompt off. Non-secret age fields: creation_date,
revision_date, password_revision_date (the string or null).
"""
import bisect
import ipaddress
import json
import os
import re
import shutil
import subprocess
import sys
import unicodedata

TYPE_NAMES = {1: "login", 2: "note", 3: "card", 4: "identity", 5: "ssh", 6: "bank", 7: "license", 8: "passport"}
FIELD_TYPES = {0: "text", 1: "hidden", 2: "boolean", 3: "linked"}
FORMATS = ("json", "lines", "ids")
SCAN_SUFFIX = "+scan-notes"
KEY_ORDER = ("name", "username", "host", "folder", "field", "type")
WEIGHT = {"name": 6, "username": 5, "host": 4, "field": 3, "folder": 2, "type": 1}
SEPARATORS = frozenset("-_. ")
MAX_SIZE = 64 * 1024 * 1024
USABLE_FOLDER = "claude"  # the folder secret use is limited to (BWC_FOLDER in lib/bw-common.sh); only used to label records
DATE_SHAPE = re.compile(r"^[0-9]{4}-[0-9]{2}-[0-9]{2}[T0-9:.+\-Z]{0,30}$")


class Usage(Exception):
    pass


class ScanError(Exception):
    """--scan-notes could not scan: the message is fixed text (never gitleaks output, never note text)."""


def norm(s):
    """Case folded, accents stripped, `-_. ` and whitespace removed (applied to both the keys and the terms)."""
    if not isinstance(s, str):
        return ""
    s = unicodedata.normalize("NFKD", s).casefold()
    s = unicodedata.normalize("NFKD", s)
    out = []
    for c in s:
        cat = unicodedata.category(c)
        if c in SEPARATORS or c.isspace() or cat[0] == "M" or cat == "Cf":
            continue
        out.append(c)
    return "".join(out)


# ---- URI parsing: one parser for the search, the output and --url ------------------------------------------------------------
_SCHEME = re.compile(r"^([A-Za-z][A-Za-z0-9+.\-]*)://(.*)$", re.S)
_V6 = re.compile(r"^\[([0-9A-Fa-f:.]{2,45})\](?::([0-9]{0,5}))?$")
_V4 = re.compile(r"^[0-9]{1,3}(?:\.[0-9]{1,3}){3}$")
_HOST = re.compile(r"^[a-z0-9](?:[a-z0-9.\-]*[a-z0-9])?$")
_PORT = re.compile(r"^[0-9]{0,5}$")
_TLD = re.compile(r"^[a-z]{2,24}$")
DEFAULT_PORTS = {"https": 443, "http": 80}


class Uri:
    __slots__ = ("scheme", "host", "port", "segments", "is_ip")

    def __init__(self, scheme, host, port, segments, is_ip):
        self.scheme, self.host, self.port, self.segments, self.is_ip = scheme, host, port, segments, is_ip

    def site(self):  # the only form that is ever printed: scheme://host[:port], never userinfo, path, query or fragment
        return (self.scheme + "://" if self.scheme else "") + self.host + (":" + str(self.port) if self.port else "")


def parse_uri(s, stored):
    """[scheme://]host[:port][/path]. Userinfo ends at the LAST '@' of the authority (authority = up to the first / ? #).
    Fail closed: an '@' after the authority cut while the authority holds an '@' or ':' (a password with '@' then '/', '?' or '#'
    would otherwise leak its tail as host or port) drops the whole URI; a plain host[:port] authority with no later '@' stays.
    Strict host shape or the whole URI is dropped (never a partial). A stored scheme-less value must be an IP, localhost or a
    dotted name whose last label is 2-24 letters, so a token pasted into a URI field does not become a host. Returns Uri or None."""
    if not isinstance(s, str):
        return None
    s = s.strip()
    if not s or len(s) > 4096 or any(ord(c) < 32 or ord(c) == 127 for c in s):
        return None
    m = _SCHEME.match(s)
    scheme, rest = (m.group(1).lower(), m.group(2)) if m else (None, s)
    cut = re.search(r"[/?#]", rest)
    auth = rest[: cut.start()] if cut else rest
    tail = rest[cut.start():] if cut else ""
    path = re.split(r"[?#]", tail, maxsplit=1)[0] if tail[:1] == "/" else ""
    if "@" in tail and ("@" in auth or ":" in auth):
        return None
    hostport = auth.rsplit("@", 1)[-1]
    is_ip = False
    m6 = _V6.match(hostport)
    if m6:
        try:
            ipaddress.IPv6Address(m6.group(1))
        except ValueError:
            return None
        host, port_s, is_ip = "[" + m6.group(1).lower() + "]", m6.group(2) or "", True
    else:
        host, sep, port_s = hostport.partition(":")
        if sep and not _PORT.match(port_s):
            return None
        host = host.lower()
        if host.endswith("."):
            host = host[:-1]
        if not _HOST.match(host) or ".." in host or len(host) > 253 or any(len(x) > 63 for x in host.split(".")):
            return None
        if _V4.match(host) and all(int(x) <= 255 for x in host.split(".")):
            is_ip = True
    port = None
    if port_s:
        port = int(port_s)
        if not 1 <= port <= 65535:
            return None
    if stored and scheme is None and not (is_ip or host == "localhost" or ("." in host and _TLD.match(host.rsplit(".", 1)[-1]))):
        return None
    return Uri(scheme, host, port, [x for x in path.split("/") if x], is_ip)


def host_match(q, st):
    if q.is_ip or st.is_ip:
        return q.host == st.host
    return q.host == st.host or st.host.endswith("." + q.host) or q.host.endswith("." + st.host)


def port_match(q, st):
    if q.port is None:
        return True
    if st.port is not None:
        return st.port == q.port
    if st.scheme is None:
        return True  # scheme-less without a port = any port
    return DEFAULT_PORTS.get(st.scheme) == q.port


def path_match(q, st):  # prefix on a segment boundary; query and fragment were never kept
    return st.segments[: len(q.segments)] == q.segments


def url_match(q, st):
    return host_match(q, st) and port_match(q, st) and path_match(q, st)


# ---- item views (read-only; each accessor returns a fresh value of a known type) --------------------------------------------
def as_dict(v):
    return v if isinstance(v, dict) else {}


def as_list(v):
    return v if isinstance(v, list) else []


def nonempty_str(v):
    return isinstance(v, str) and v != ""


def type_name(item):
    t = item.get("type")
    if isinstance(t, int) and not isinstance(t, bool):
        return TYPE_NAMES.get(t, "unknown")
    return "unknown"


def field_type_name(f):
    t = f.get("type")
    if isinstance(t, int) and not isinstance(t, bool):
        return FIELD_TYPES.get(t, "unknown")
    return "unknown"


def reprompt_ok(item):
    r = item.get("reprompt")
    return r is None or (type(r) in (int, float) and r == 0)


def is_usable(item, folder_name):
    """True when the secret-use commands would accept this entry: folder USABLE_FOLDER or below, re-prompt off (not trashed is scope's job)."""
    in_folder = isinstance(folder_name, str) and (folder_name == USABLE_FOLDER or folder_name.startswith(USABLE_FOLDER + "/"))
    return in_folder and reprompt_ok(item)


def date_of(v):
    return v if isinstance(v, str) and DATE_SHAPE.match(v) else None


def sites_of(item):
    out = []
    for u in as_list(as_dict(item.get("login")).get("uris")):
        p = parse_uri(as_dict(u).get("uri"), True)
        if p is not None:
            out.append(p)
    return out


def fields_of(item):
    return [f for f in as_list(item.get("fields")) if isinstance(f, dict) and isinstance(f.get("name"), str)]


def has_key(item, k):
    login = as_dict(item.get("login"))
    if k == "totp":
        return nonempty_str(login.get("totp"))
    if k == "password":
        return nonempty_str(login.get("password"))
    if k == "notes":
        return nonempty_str(item.get("notes"))
    if k == "attachments":
        return bool(as_list(item.get("attachments")))
    return False


def search_keys(item, sites, folder_name):
    """THE function that defines what is searchable: category -> normalized strings. Everything here is also printed."""
    login = as_dict(item.get("login"))
    return {
        "name": [norm(item.get("name"))],
        "username": [norm(login.get("username"))],
        "host": [norm(p.host) for p in sites],
        "folder": [norm(folder_name)],
        "field": [norm(f["name"]) for f in fields_of(item)],
        "type": [norm(type_name(item))],
    }


def attachments_of(item):
    """[{id, name, size}] per attachment, field by field: id and file name through clean(), size an integer byte count or None
    (bw reports it as a digit string). Never the url or any key. Entries that are not objects are skipped."""
    out = []
    for a in as_list(item.get("attachments")):
        if not isinstance(a, dict):
            continue
        size = a.get("size")
        if isinstance(size, str) and re.fullmatch(r"[0-9]{1,15}", size):
            size = int(size)
        elif not isinstance(size, int) or isinstance(size, bool) or size < 0:
            size = None
        out.append({"id": clean(a.get("id")), "name": clean(a.get("fileName")), "size": size})
    return out


def record(item, sites, folder_name, matched):
    """Allow-list output, field by field. Nothing is copied from the item as a whole. matched is None without terms."""
    username = as_dict(item.get("login")).get("username")
    name = item.get("name")
    rec = {
        "id": item["id"],
        "name": name if isinstance(name, str) else None,
        "folder": folder_name,
        "sites": sorted({p.site() for p in sites}),
        "username": username if isinstance(username, str) else None,
        "has_password": has_key(item, "password"),
        "has_totp": has_key(item, "totp"),
        "has_notes": has_key(item, "notes"),
        "field_names": [f["name"] for f in fields_of(item)],
        "type": type_name(item),
        "field_types": [{"name": f["name"], "type": field_type_name(f)} for f in fields_of(item)],
        "has_attachments": has_key(item, "attachments"),
        "attachments": attachments_of(item),
        "reprompt": not reprompt_ok(item),
        "usable": is_usable(item, folder_name),
        "creation_date": date_of(item.get("creationDate")),
        "revision_date": date_of(item.get("revisionDate")),
        "password_revision_date": date_of(as_dict(item.get("login")).get("passwordRevisionDate")),
    }
    if matched is not None:
        rec["matched"] = matched
    return rec


def clean(v):
    """THE sanitizer for every printed field of --format lines and ids (and of bw-suggest): each control or format character
    (C0, DEL, C1 incl. ESC and U+009B, bidi controls, TAB, newline) becomes a space, then whitespace is collapsed."""
    if not isinstance(v, str):
        return ""
    return " ".join("".join(" " if unicodedata.category(c)[0] == "C" else c for c in v).split())


def read_meta():
    with open(3, "rb", closefd=False) as f:
        raw = f.read(MAX_SIZE)
    parts = raw.split(b"\0")
    if len(parts) < 10 or parts[-1] != b"":
        raise Usage("bad request")
    vals = [p.decode("utf-8", "replace") for p in parts[:-1]]
    return vals[:9], vals[9:]


def in_scope(scope, folders, items):
    """The one scope filter (also used by bw_suggest): [(item, folder_name)], not trashed. Empty scope = the whole vault (an entry with
    no folder has folder_name None); a scope = that folder and below. Re-prompt entries are in scope (record() marks them unusable)."""
    fname = {}
    for f in folders:
        if isinstance(f, dict) and isinstance(f.get("id"), str) and isinstance(f.get("name"), str):
            if not scope or f["name"] == scope or f["name"].startswith(scope + "/"):
                fname[f["id"]] = f["name"]
    out = []
    for it in items:
        if not isinstance(it, dict) or not isinstance(it.get("id"), str):
            continue
        fid = it.get("folderId")
        name = fname.get(fid) if isinstance(fid, str) else None
        if scope and name is None:
            continue
        if it.get("deletedDate") is not None:
            continue
        out.append((it, name))
    return out


# ---- opt-in notes scan with gitleaks ----------------------------------------------------------------------------------
# A rule id is kept only in this shape (lowercase words joined by '-', at most 64 characters, e.g. github-pat); anything else becomes
# "unknown-rule". This is a shape check, not an allow-list of the default rule set: that set changes with every gitleaks release, so a
# list would rot. What stops a hostile config from naming rules after note text is that no config the user can write is read (see
# gitleaks_run); the shape only keeps a rule id short and free of spaces, quotes and punctuation.
RULE_SHAPE = re.compile(r"[a-z0-9-]{1,64}")      # used with fullmatch: no trailing newline either
GITLEAKS_TIMEOUT = 120
GITLEAKS_CWD = "/"      # root-owned and without .gitleaks.toml / .gitleaksignore


def scan_env():
    return {"PATH": os.environ.get("PATH", ""), "HOME": "/nonexistent", "LC_ALL": "C.UTF-8"}


def check_gitleaks(exe):
    """The gitleaks on the PATH must have the `stdin` command with --redact and --ignore-gitleaks-allow (gitleaks 8.30 has them; the
    Ubuntu 8.16 package at /usr/bin/gitleaks has no `stdin` command and exits 1 with nothing on stdout). Asked once per scan with
    `stdin --help`; anything else is exit 70. Its output is never shown."""
    try:
        p = subprocess.run([exe, "stdin", "--help"], capture_output=True, stdin=subprocess.DEVNULL, cwd=GITLEAKS_CWD, env=scan_env(), timeout=30)
    except (OSError, subprocess.SubprocessError):
        raise ScanError("gitleaks could not be run")
    text = p.stdout + p.stderr
    if p.returncode != 0 or b"--ignore-gitleaks-allow" not in text or b"--redact" not in text:
        raise ScanError("--scan-notes needs gitleaks 8.30 or newer (the `stdin` command with --redact and --ignore-gitleaks-allow); "
                        "the gitleaks found on the PATH of bw-find does not have them")


def gitleaks_run(exe, unshare, text):
    """One `gitleaks stdin` call. The note text goes over the pipe only (no file is written). Findings: a list of dicts (only RuleID,
    StartLine and EndLine are read). Hardened: bare --redact (never a partial one), --ignore-gitleaks-allow (a `gitleaks:allow` comment must
    not hide a hit), no -c: gitleaks' embedded default config, a minimal environment (no GITLEAKS_*, HOME not the caller's) and cwd "/".
    Where gitleaks 8.30.1 looks for configuration (strace of `gitleaks stdin`, tested in smoke-11): the --config flag, GITLEAKS_CONFIG and
    GITLEAKS_CONFIG_TOML (the environment is rebuilt without them), and `.gitleaks.toml` and `.gitleaksignore` in the CURRENT directory.
    It reads nothing under $HOME or $XDG_CONFIG_HOME. cwd "/" is root-owned and holds neither file, so nothing the user (or a repo) can
    write is consulted. (Code running as the same user is out of scope: README.md says the toolkit is not a boundary against it, and it could replace gitleaks or bw itself.)
    `unshare -rn` (empty network namespace) is added when it works.
    A run is accepted only when it exits 0 or 1 AND stdout is a JSON list, and exit 1 (leaks found) comes with a non-empty list: gitleaks
    also exits 1 on its own fatal errors with nothing on stdout, and a clean run always prints `[]`, so an empty or odd answer is never "clean"."""
    cmd = [exe, "stdin", "--no-banner", "--redact", "--ignore-gitleaks-allow", "-l", "error", "-f", "json", "-r", "-"]
    if unshare:
        cmd = [unshare, "-rn"] + cmd
    try:
        p = subprocess.run(cmd, input=text.encode("utf-8", "replace"), capture_output=True, cwd=GITLEAKS_CWD, env=scan_env(), timeout=GITLEAKS_TIMEOUT)
    except (OSError, subprocess.SubprocessError):
        raise ScanError("gitleaks could not be run")
    if p.returncode not in (0, 1):
        raise ScanError("gitleaks failed (exit %d; it must support --ignore-gitleaks-allow, e.g. gitleaks 8.30)" % p.returncode)
    try:
        out = json.loads(p.stdout)
    except ValueError:
        raise ScanError("gitleaks gave no usable report (exit %d)" % p.returncode)
    if not isinstance(out, list) or not all(isinstance(f, dict) for f in out) or (p.returncode == 1 and not out):
        raise ScanError("gitleaks gave no usable report (exit %d)" % p.returncode)
    return out


def rule_of(f):
    r = f.get("RuleID")
    return r if isinstance(r, str) and RULE_SHAPE.fullmatch(r) else "unknown-rule"   # nothing else of a finding is ever kept


def line_of(f, k):
    v = f.get(k)
    if isinstance(v, int) and not isinstance(v, bool) and v >= 1:
        return v
    raise ScanError("gitleaks gave an unreadable report")


def scan_notes(items):
    """[sorted rule ids] per item (same order). Notes without text are never scanned. One batched call over the others; a finding is
    mapped back to its note by StartLine. A finding that straddles notes (an unterminated key block in one note and the end of one in a
    later note) is dropped and the notes it spans are scanned again: gitleaks matches do not overlap, so the straddling match can have
    used up a full key that starts in a later note of the span, which would then show as clean. The first note of the span is scanned
    alone (one note cannot straddle) and the rest as a new, smaller batch, recursively: at most one call per non-empty note of a span,
    however many empty entries lie in between."""
    exe = shutil.which("gitleaks")      # the PATH bin/bw-find inherited from lib/bw-common.sh (unsafe entries already dropped)
    if exe is None:
        raise ScanError("--scan-notes needs gitleaks, which is not on the PATH of bw-find (an unsafe PATH entry such as a "
                        "group- or world-writable directory is dropped by lib/bw-common.sh); install it or fix the directory")
    check_gitleaks(exe)
    unshare = None
    u = shutil.which("unshare")
    if u:
        try:
            if subprocess.run([u, "-rn", "true"], capture_output=True, timeout=10).returncode == 0:
                unshare = u
        except (OSError, subprocess.SubprocessError):
            pass
    notes = [it.get("notes") if isinstance(it.get("notes"), str) else "" for it in items]
    rules = [set() for _ in notes]

    def scan_group(idxs):
        if not idxs:
            return
        starts, cur, buf = [], 1, []
        for k in idxs:
            blk = notes[k] + "\n\n"
            starts.append(cur)
            buf.append(blk)
            cur += blk.count("\n")
        redo = set()
        for f in gitleaks_run(exe, unshare, "".join(buf)):
            i = bisect.bisect_right(starts, line_of(f, "StartLine")) - 1
            j = bisect.bisect_right(starts, line_of(f, "EndLine")) - 1
            if i != j:
                redo.update(range(i, j + 1))
                continue
            rules[idxs[i]].add(rule_of(f))
        redo = sorted(redo)
        if redo:
            scan_group([idxs[redo[0]]])
            scan_group([idxs[k] for k in redo[1:]])

    scan_group([k for k, n in enumerate(notes) if n.strip()])
    return [sorted(r) for r in rules]


def run():
    (scope, folders_json, any_s, f_user, f_url, f_field, f_type, f_limit, fmt), raw_terms = read_meta()
    if any_s not in ("0", "1"):
        raise Usage("bad request")
    if f_type and f_type.lower() not in TYPE_NAMES.values():
        raise Usage("bad --type")
    if f_limit and not re.match(r"^[1-9][0-9]{0,8}$", f_limit):
        raise Usage("bad --limit")
    scan = fmt.endswith(SCAN_SUFFIX)
    if scan:
        fmt = fmt[: -len(SCAN_SUFFIX)]
        if fmt != "json":
            raise Usage("--scan-notes needs --format json")
    if fmt not in FORMATS:
        raise Usage("bad --format")
    q_url = None
    if f_url:
        q_url = parse_uri(f_url, False)
        if q_url is None:
            raise Usage("bad --url")
    f_user_n, f_field_n = norm(f_user), norm(f_field)
    terms = []
    for t in raw_terms:
        for w in t.split():
            n = norm(w)
            if n and n not in terms:
                terms.append(n)

    raw = sys.stdin.buffer.read(MAX_SIZE)
    items = json.loads(raw)
    folders = json.loads(folders_json)
    if not isinstance(items, list) or not isinstance(folders, list):
        raise ValueError("not a list")

    # 1. scope filter (trash, and the folder when --folder was given), always first
    inscope = in_scope(scope, folders, items)

    # 2. filters (ANDed) and 3. terms
    results, partial = [], 0
    for it, folder_name in inscope:
        login = as_dict(it.get("login"))
        sites = sites_of(it)
        if f_user and not (isinstance(login.get("username"), str) and f_user_n in norm(login["username"])):
            continue
        if q_url is not None and not any(url_match(q_url, p) for p in sites):
            continue
        if f_field and not any(norm(f["name"]) == f_field_n for f in fields_of(it)):
            continue
        if f_type and type_name(it) != f_type.lower():
            continue
        matched, score, hit = None, 0, 0
        if terms:
            keys = search_keys(it, sites, folder_name)
            hits = set()
            for t in terms:
                best = 0
                for cat in KEY_ORDER:
                    if any(t in s for s in keys[cat]):
                        hits.add(cat)
                        best = max(best, WEIGHT[cat])
                if best:
                    hit += 1
                    score += 10 + best
            matched = [c for c in KEY_ORDER if c in hits]
            if hit:
                partial += 1
            if hit < (1 if any_s == "1" else len(terms)):
                continue
        results.append((score, it, sites, folder_name, matched))

    if terms:  # more terms matched first, then name > username > host > field name > folder > type; ties by name
        results.sort(key=lambda r: (-r[0], clean(r[1].get("name")).casefold()))
    if f_limit:
        results = results[: int(f_limit)]
    if not results:
        msg = "bw-find: not found (0 matches)"
        if terms and any_s != "1" and partial:
            msg += "; %d entries match some of the terms: retry with --any" % partial
        msg += "; list everything with bw-find, or bw-status --sync if the entry was just added or moved; else ask the operator (it may be trashed)"
        sys.stderr.write(msg + "\n")
        return 6
    if fmt == "ids":
        text = "".join(clean(r[1]["id"]) + "\n" for r in results)
    elif fmt == "lines":
        text = "".join("\t".join([clean(r[1]["id"]), clean(r[1].get("name")), clean(as_dict(r[1].get("login")).get("username")),
                                  type_name(r[1]), clean(",".join(sorted({p.site() for p in r[2]}))), clean(r[3]),
                                  "true" if is_usable(r[1], r[3]) else "false"]) + "\n" for r in results)
    else:
        recs = [record(it, sites, fn, m) for _s, it, sites, fn, m in results]
        if scan:
            for rec, found in zip(recs, scan_notes([r[1] for r in results])):
                rec["notes_secret_rules"] = found
        text = json.dumps(recs, indent=2, ensure_ascii=False) + "\n"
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


def main():
    try:
        rc = run()
    except Usage as e:
        sys.stderr.write("bw-find: %s\n" % e)
        rc = 2
    except ScanError as e:
        sys.stderr.write("bw-find: %s\n" % e)
        rc = 70
    except BaseException:  # never a traceback: it could quote part of the input
        sys.stderr.write("bw-find: internal error\n")
        rc = 70
    try:
        sys.stderr.flush()
    except (OSError, ValueError):
        pass
    sys.exit(rc)


if __name__ == "__main__":
    main()
