"""Minimal fake Chrome DevTools endpoint for offline checks of lib/bw_cdp.py. Dummy data only.
Usage: python3 -I -B fake_cdp.py PORT PAGE_ORIGIN LOGFILE [FORGE_ORIGIN]
Serves GET /json (one page tab at PAGE_ORIGIN) and a websocket. LOGFILE gets one line per value that reached the page:
'insert len=N' (typed, whichever way) and 'click' (submit clicked); lengths only, never a value. Stop it with SIGTERM.
websockets is vendored under lib/vendor; -I drops the user site, so it is put on sys.path here.

Page model (mutable): origin, generation (gen, bumped by every navigation; old execution contexts die with it), main frame
id (F1; a "swap" gives the page a new frame id), loaderId (L<gen>), optional child iframe (FAKE_CHILD). The browser-side
answer (Page.getFrameTree) is always the truth; the page-script verdict of Runtime.evaluate (main world, forgeable)
reports FORGE_ORIGIN when given, while the isolated-world function of Runtime.callFunctionOn sees the true origin.
Answers: Runtime.evaluate (legacy page-script verdicts), Page.getFrameTree, Page.createIsolatedWorld,
Runtime.callFunctionOn (args [selector, expectedOrigin, text, mode]; the guards `window.top !== window` and
`location.origin !== expect` are honoured only if they appear in the functionDeclaration text, so a helper copy with the
guard sed-deleted behaves like a helper without it), Input.insertText (NOT bound to a document: it lands in the frame that
has keyboard focus). A selector containing 'nope' (or 'inframe', which exists only inside the iframe) reports 'missing'.

Env (all optional):
 FAKE_CDP_R       every page-script verdict becomes {"r": that text} (hostile-page check)
 FAKE_TRACE       file: detailed trace, one line per event: 'insertText|setvalue len=N origin=O gen=G frame=F',
                  'click origin=O gen=G frame=F', 'read origin=O gen=G frame=F', 'NAVIGATED ...', 'world frame=F ctx=N',
                  'http GET PATH'
 FAKE_NAV         comma list of [pre@]WHAT:N:TARGET. WHAT = a CDP method name or a pseudo name: type (Input.insertText or a
                  callFunctionOn set), click (submit click), read (capture read). The N-th occurrence (counted over all
                  connections) navigates the page to TARGET (an origin; 'swap=ORIGIN' also gives it a new frame id) right
                  AFTER it is answered, or right BEFORE it is processed with the pre@ prefix.
 FAKE_CTX_STICKY  1: execution contexts never die (an old context id still runs, in the page as it is now)
 FAKE_CHILD       origin of an iframe inside the page (frame id C1, in getFrameTree.childFrames)
 FAKE_FOCUS_STEAL 1: once the page-script focus check ran, keyboard focus sits in the iframe (Input.insertText lands there)
 FAKE_WORLD_IN_CHILD 1: Page.createIsolatedWorld answers with the iframe's context although the main frame was named
 FAKE_REDIRECT    port: GET /json answers 302 to http://127.0.0.1:PORT/json"""
import json
import os
import sys
import threading

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "lib", "vendor"))
from websockets.datastructures import Headers  # noqa: E402
from websockets.http11 import Response  # noqa: E402
from websockets.sync.server import serve  # noqa: E402

PORT, ORIGIN, LOG = int(sys.argv[1]), sys.argv[2], sys.argv[3]
FORGE = sys.argv[4] if len(sys.argv) > 4 else ORIGIN
TRACE = os.environ.get("FAKE_TRACE")
STICKY = os.environ.get("FAKE_CTX_STICKY") == "1"
CHILD = os.environ.get("FAKE_CHILD") or None
STEAL = os.environ.get("FAKE_FOCUS_STEAL") == "1"
WORLD_IN_CHILD = os.environ.get("FAKE_WORLD_IN_CHILD") == "1"
REDIRECT = os.environ.get("FAKE_REDIRECT")
S = {"origin": ORIGIN, "gen": 0, "frame": "F1", "swaps": 0, "focus": "main", "n": {}}
LK = threading.Lock()
SPECS = []                                           # (pre, what, n, target)
for part in filter(None, os.environ.get("FAKE_NAV", "").split(",")):
    pre = part.startswith("pre@")
    what, n, target = part[4:].split(":", 2) if pre else part.split(":", 2)
    SPECS.append((pre, what, int(n), target))


def log(s):
    open(LOG, "a").write(s + "\n")


def trace(s):
    if TRACE:
        open(TRACE, "a").write(s + "\n")


def frame_origin(where):
    return CHILD if where == "C1" else S["origin"]


def navigate(ws, target):
    if target.startswith("swap="):
        S["swaps"] += 1
        S["frame"] = "F%d" % (S["swaps"] + 1)
        target = target[5:]
    S["origin"] = target
    S["gen"] += 1
    S["focus"] = "main"
    trace("NAVIGATED to %s gen=%d frame=%s" % (S["origin"], S["gen"], S["frame"]))
    ws.send(json.dumps({"method": "Page.frameNavigated", "params": {"frame": {"id": S["frame"], "loaderId": "L%d" % S["gen"], "url": S["origin"] + "/login"}}}))


def keys_of(m):
    """The names a request counts under: its method plus the pseudo names type / click / read."""
    meth, p = m["method"], m["params"]
    ks = [meth]
    if meth == "Input.insertText":
        ks.append("type")
    elif meth == "Runtime.callFunctionOn":
        a = [x.get("value") for x in p.get("arguments", [])]
        mode = a[3] if len(a) > 3 else ""
        ks += {"set": ["type"], "click": ["click"], "capture": ["read"]}.get(mode, [])
    elif meth == "Runtime.evaluate":
        ex = p["expression"]
        if "e.click()" in ex:
            ks.append("click")
        elif "typeof e.value" in ex:
            ks.append("read")
    return ks


def process_request(conn, req):
    trace("http GET %s" % req.path)
    if req.path == "/json":
        if REDIRECT:
            return Response(302, "Found", Headers([("Location", "http://127.0.0.1:%s/json" % REDIRECT), ("Content-Length", "0")]), b"")
        body = json.dumps([{"type": "page", "url": ORIGIN + "/login",
                            "webSocketDebuggerUrl": "ws://127.0.0.1:1/devtools/page/X"}]).encode()
        return Response(200, "OK", Headers([("Content-Type", "application/json"), ("Content-Length", str(len(body)))]), body)
    if req.path == "/json/version":
        return Response(200, "OK", Headers([("Content-Length", "2")]), b"{}")


def run_function(p):
    """Runtime.callFunctionOn: returns (error, value). Models the page task, including the guards the helper's function carries."""
    ctx, fd = p.get("executionContextId"), p.get("functionDeclaration", "")
    where = "C1" if isinstance(ctx, int) and 200 <= ctx < 300 else "main"
    live = (ctx == (200 if where == "C1" else 100) + S["gen"]) or STICKY
    if not isinstance(ctx, int) or not live or (where == "C1" and not CHILD):
        return {"code": -32000, "message": "Cannot find context with specified id"}, None
    a = [x.get("value") for x in p.get("arguments", [])]
    sel, expect, text, mode = (a + ["", "", "", ""])[:4]
    if os.environ.get("FAKE_CDP_R"):
        return None, {"r": os.environ["FAKE_CDP_R"]}
    if "window.top !== window" in fd and where != "main":
        return None, {"r": "frame"}
    here = frame_origin(where)
    if "location.origin !== expect" in fd and here != expect:
        return None, {"r": "origin"}
    if "nope" in sel or ("inframe" in sel and where == "main"):
        return None, {"r": "missing"}
    detail = "origin=%s gen=%d frame=%s" % (here, S["gen"], where)
    if mode == "set":
        log("insert len=%d" % len(text))
        trace("setvalue len=%d %s" % (len(text), detail))
    elif mode == "click":
        log("click")
        trace("click " + detail)
    elif mode == "capture":
        trace("read " + detail)
        return None, {"r": "ok", "v": "dmy-captured-token"}
    return None, {"r": "ok"}


def handler(ws):
    for raw in ws:
        m = json.loads(raw)
        meth, p = m["method"], m["params"]
        err, result, post = None, {}, []
        with LK:
            for k in keys_of(m):
                S["n"][k] = S["n"].get(k, 0) + 1
                for sp in SPECS:
                    if sp[1] == k and sp[2] == S["n"][k]:
                        if sp[0]:
                            navigate(ws, sp[3])
                        else:
                            post.append(sp[3])
            if meth == "Runtime.evaluate":
                ex = p["expression"]
                sel = ex.rsplit("})(", 1)[1][:-1]
                if "nope" in sel:
                    value = {"r": "missing"}
                elif "e.click()" in ex:
                    log("click")
                    trace("click origin=%s gen=%d frame=main" % (S["origin"], S["gen"]))
                    value = {"r": "ok", "o": FORGE}
                elif "typeof e.value" in ex:
                    trace("read origin=%s gen=%d frame=main" % (S["origin"], S["gen"]))
                    value = {"r": "ok", "o": FORGE, "v": "dmy-captured-token"}
                else:
                    if "e.focus()" in ex and STEAL and CHILD:
                        S["focus"] = "C1"
                    value = {"r": "ok", "o": FORGE}
                if os.environ.get("FAKE_CDP_R"):          # hostile page: its script verdict is attacker-chosen text
                    value = {"r": os.environ["FAKE_CDP_R"]}
                result = {"result": {"value": json.dumps(value)}}
            elif meth == "Page.getFrameTree":
                fr = {"id": S["frame"], "loaderId": "L%d" % S["gen"], "url": S["origin"] + "/login"}
                ft = {"frame": fr, "childFrames": []}
                if CHILD:
                    ft["childFrames"].append({"frame": {"id": "C1", "parentId": S["frame"], "loaderId": "LC%d" % S["gen"], "url": CHILD + "/frame"}})
                result = {"frameTree": ft}
            elif meth == "Page.createIsolatedWorld":
                fid = p.get("frameId")
                if fid == S["frame"] or (fid == "C1" and CHILD):
                    child = fid == "C1" or WORLD_IN_CHILD
                    ctx = (200 if child else 100) + S["gen"]
                    trace("world frame=%s ctx=%d" % (fid, ctx))
                    result = {"executionContextId": ctx}
                else:
                    err = {"code": -32000, "message": "No frame for given id found"}
            elif meth == "Runtime.callFunctionOn":
                err, v = run_function(p)
                if v is not None:
                    result = {"result": {"value": json.dumps(v)}}
            elif meth == "Input.insertText":
                where = S["focus"]
                log("insert len=%d" % len(p["text"]))
                trace("insertText len=%d origin=%s gen=%d frame=%s" % (len(p["text"]), frame_origin(where), S["gen"], where))
        out = {"id": m["id"]}
        out.update({"error": err} if err else {"result": result})
        ws.send(json.dumps(out))
        with LK:
            for t in post:
                navigate(ws, t)


with serve(handler, "127.0.0.1", PORT, process_request=process_request) as srv:
    srv.serve_forever()
