"""bitward Chrome helper: fill form fields / capture a page value over CDP, without the value touching argv,
logs or any agent-visible tool call. Run as a FILE: `python3 -I -B bw_cdp.py fill|capture`.

stdin = NUL-terminated records: record 0 is a JSON meta object (no secrets), records 1.. are field values
(fill only), in the order of meta["fields"]. Meta keys: cdp (http://host:port), target (URL substring or ""),
origins (allowed scheme://host[:port] list), fields [{"sel": CSS}], submit (CSS or null), sel (capture).
Exit: 0 ok, 5 refused by policy, 70 internal (incl. CDP unreachable).
Origin: taken from the browser (Page.getFrameTree, top-level frame URL), never from page script; the page's JS verdict
about its own origin is ignored. The document is pinned: the helper reads the top frame (id, loaderId, URL), refuses unless
its origin is allowed, creates an isolated world in exactly that frame and does every check and every action (assign a
value, click, read a value) in ONE page task (Runtime.callFunctionOn) that first requires window.top===window and
location.origin===the pinned origin. A navigation can not interleave with a page task, and a navigation destroys the
isolated world, so a stale call fails; either way the helper exits 5 ("page changed ..."). Input.insertText is never used
(it is not bound to a document and lands wherever keyboard focus is, e.g. in an iframe). Defence in depth: the frame's
(id, loaderId, origin) is re-read after the last action and a change is refused too. The success line is printed only
after every action returned ok in the pinned document. Values are assigned with the element's native value setter
followed by input and change events (no key events). A refusal after field N means fields 1..N were already set in the
verified document; the message says how many. The CDP endpoint must be an http loopback/private IPv4 address or localhost.
Never prints a value; never enables websockets logging; never reads a filled value back; the websocket never uses a proxy.
websockets is vendored next to this file (lib/vendor); -I drops the user site, so it is put on sys.path here.
"""
import ipaddress
import json
import logging
import os
import re
import sys
import urllib.parse
import urllib.request

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "vendor"))
for _n in ("websockets", "asyncio"):
    logging.getLogger(_n).setLevel(logging.CRITICAL)
from websockets.sync.client import connect  # noqa: E402


class Refuse(Exception):
    pass


def die(code, msg):
    sys.stderr.write("bw_cdp: %s\n" % msg)
    sys.exit(code)


def norm_origin(o):
    m = re.match(r"^(https?)://([^/:?#]+)(?::(\d+))?$", (o or "").lower())
    if not m:
        return None
    scheme, host, port = m.groups()
    if port and not ((scheme == "http" and port == "80") or (scheme == "https" and port == "443")):
        return "%s://%s:%s" % (scheme, host, port)
    return "%s://%s" % (scheme, host)


# One page task: guards first (top-level document, pinned origin), then selector checks, then the action. Run only via
# Runtime.callFunctionOn(executionContextId=<isolated world of the pinned frame>). Args: selector, pinned origin, text, mode.
# mode: check (field), checksubmit, set, click, capture. Returns JSON {r: verdict[, v: value]}.
PAGE_FN = """function(sel, expect, text, mode){
 if (window.top !== window) return JSON.stringify({r:'frame'});
 if (location.origin !== expect) return JSON.stringify({r:'origin'});
 var all=document.querySelectorAll(sel);
 if(all.length===0) return JSON.stringify({r:'missing'});
 if(all.length>1) return JSON.stringify({r:'ambiguous'});
 var e=all[0], t=(e.type||'').toLowerCase();
 if(mode==='checksubmit'||mode==='click'){
  if(!(e.tagName==='BUTTON'||(e.tagName==='INPUT'&&(t==='submit'||t==='button')))) return JSON.stringify({r:'badtype'});
  if(mode==='click') e.click();
  return JSON.stringify({r:'ok'});
 }
 if(mode==='capture'){
  var v=(typeof e.value==='string'&&e.value!=='')?e.value:e.textContent;
  v=(v||'').trim();
  if(!v) return JSON.stringify({r:'empty'});
  if(v.length>8192) return JSON.stringify({r:'toolong'});
  return JSON.stringify({r:'ok',v:v});
 }
 if(e.tagName!=='INPUT'&&e.tagName!=='TEXTAREA') return JSON.stringify({r:'badtype'});
 if(e.tagName==='INPUT'&&['text','password','email','tel','url','search','number'].indexOf(t||'text')<0) return JSON.stringify({r:'badtype'});
 if(e.disabled||e.readOnly) return JSON.stringify({r:'badtype'});
 if(mode==='check') return JSON.stringify({r:'ok'});
 e.focus();
 if(document.activeElement!==e) return JSON.stringify({r:'nofocus'});
 var proto=e.tagName==='TEXTAREA'?HTMLTextAreaElement.prototype:HTMLInputElement.prototype;
 Object.getOwnPropertyDescriptor(proto,'value').set.call(e,text);
 e.dispatchEvent(new Event('input',{bubbles:true}));
 e.dispatchEvent(new Event('change',{bubbles:true}));
 return JSON.stringify({r:'ok'});
}"""


class Cdp:
    def __init__(self, ws):
        self.ws, self.n = ws, 0

    def call(self, method, **params):
        self.n += 1
        i = self.n
        self.ws.send(json.dumps({"id": i, "method": method, "params": params}))
        while True:
            m = json.loads(self.ws.recv(timeout=15))
            if m.get("id") == i:
                if "error" in m:
                    raise RuntimeError("cdp error %s" % m["error"].get("code"))   # never the message text
                return m.get("result", {})


CDP_NETS = [ipaddress.ip_network(n) for n in ("127.0.0.0/8", "10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16")]


def check_endpoint(cdp_url):
    """The typed values travel to this endpoint, so it must be plain http to localhost or a loopback/private IPv4 literal
    with a port and nothing else (no userinfo, path, query): a hostname, a public address or a redirect is refused."""
    try:
        u = urllib.parse.urlsplit(cdp_url or "")
        port, host = u.port, u.hostname
    except ValueError:
        raise Refuse("CDP endpoint is not a plain http host:port")
    if u.scheme != "http" or not host or not port or u.username is not None or u.password is not None \
            or u.path not in ("", "/") or u.query or u.fragment or not (1 <= port <= 65535) or "@" in u.netloc:
        raise Refuse("CDP endpoint is not a plain http host:port")
    if host != "localhost":
        try:
            ip = ipaddress.IPv4Address(host)
        except ValueError:
            raise Refuse("CDP endpoint host is not localhost or a private IPv4 address")
        if not any(ip in n for n in CDP_NETS):
            raise Refuse("CDP endpoint host is not localhost or a private IPv4 address")


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *a, **k):
        return None                                    # a redirect would move the endpoint (and the typed values) elsewhere


def open_tab(cdp_url, target):
    check_endpoint(cdp_url)
    opener = urllib.request.build_opener(urllib.request.ProxyHandler({}), NoRedirect)
    try:
        tabs = json.load(opener.open(cdp_url.rstrip("/") + "/json", timeout=10))
    except Exception:
        die(70, "CDP endpoint unreachable")
    pages = [t for t in tabs if t.get("type") == "page" and str(t.get("url", "")).startswith(("http://", "https://"))
             and (not target or target in t["url"])]
    if not pages:
        raise Refuse("no matching http(s) page")
    u = urllib.parse.urlsplit(pages[0]["webSocketDebuggerUrl"])
    ws_url = urllib.parse.urlunsplit((u.scheme, urllib.parse.urlsplit(cdp_url).netloc, u.path, "", ""))
    # proxy=None: an ambient http_proxy/ALL_PROXY must never see the websocket (it carries the typed values)
    return Cdp(connect(ws_url, open_timeout=10, max_size=2 ** 22, compression=None, proxy=None))


def url_origin(url):
    try:
        u = urllib.parse.urlsplit(url or "")
        port = u.port
    except ValueError:
        return None
    if u.scheme not in ("http", "https") or not u.hostname:
        return None
    return norm_origin("%s://%s%s" % (u.scheme, u.hostname, (":%d" % port) if port else ""))


def main_frame(c):
    """The top-level frame as the browser reports it: (id, loaderId, origin or None). Page script cannot write any of it."""
    fr = c.call("Page.getFrameTree")["frameTree"]["frame"]
    return fr.get("id"), fr.get("loaderId"), url_origin(fr.get("url"))


VERDICTS = ("missing", "ambiguous", "badtype", "nofocus", "empty", "toolong")


def verdict(res):
    """The page task's verdict word, restricted to the fixed set: page-supplied text is never echoed."""
    r = res.get("r") if isinstance(res, dict) else None
    return r if r in VERDICTS else "unexpected"


class Doc:
    """One pinned document: the top frame (id, loaderId, origin) and the isolated world created in exactly that frame."""

    def __init__(self, c, allowed, what):
        self.c, self.what = c, what
        self.frame, self.loader, self.origin = main_frame(c)
        if self.origin not in allowed:
            raise Refuse("origin mismatch: page is %s" % (self.origin or "not http(s)"))
        if not isinstance(self.frame, str) or not isinstance(self.loader, str) or not self.loader:
            raise Refuse("the page document cannot be identified")
        try:
            self.ctx = c.call("Page.createIsolatedWorld", frameId=self.frame, worldName="bitward")["executionContextId"]
        except RuntimeError as e:                      # frame gone (navigated or swapped) or the call is unsupported: not told apart
            raise Refuse("page changed during %s, or the document could not be pinned (%s); nothing was set" % (what, e))

    def run(self, sel, text, mode):
        """One page task in the pinned document. Returns the parsed verdict dict; refuses if the document is gone."""
        try:
            r = self.c.call("Runtime.callFunctionOn", executionContextId=self.ctx, functionDeclaration=PAGE_FN,
                            returnByValue=True, arguments=[{"value": sel}, {"value": self.origin}, {"value": text}, {"value": mode}])
        except RuntimeError as e:                      # context destroyed or unknown: normally the document was replaced
            raise Refuse("page changed during %s, or the page task failed (%s): the verified document is gone" % (self.what, e))
        if "exceptionDetails" in r:
            raise RuntimeError("page script error")
        res = json.loads(r["result"]["value"])
        v = res.get("r") if isinstance(res, dict) else None
        if v == "origin":
            raise Refuse("page changed during %s: the page is no longer %s" % (self.what, self.origin))
        if v == "frame":
            raise Refuse("the verified document is not the top-level frame")
        if v != "ok":
            raise Refuse("selector %s: %s" % (sel, verdict(res)))
        return res

    def still_here(self):
        """Defence in depth, not the guarantee: the same frame, document (loaderId) and origin as when pinned."""
        if main_frame(self.c) != (self.frame, self.loader, self.origin):
            raise Refuse("page changed during %s" % self.what)


def do_fill(meta, values):
    allowed = {norm_origin(o) for o in meta.get("origins", [])} - {None}
    fields = meta["fields"]
    if not allowed:
        raise Refuse("entry has no http(s) address to compare with the page origin")
    if not fields or len(values) != len(fields):
        raise Refuse("field/value count mismatch")
    c = open_tab(meta["cdp"], meta.get("target", ""))
    try:
        _fill(c, meta, fields, values, allowed)
    finally:
        c.ws.close()


def _fill(c, meta, fields, values, allowed):
    doc = Doc(c, allowed, "fill")
    for f in fields:                                   # pass 1: verify everything in the pinned document, set nothing
        doc.run(f["sel"], "", "check")
    submit = meta.get("submit")
    if submit:
        doc.run(submit, "", "checksubmit")
    done = 0
    try:
        for f, v in zip(fields, values):               # pass 2: guards + assignment in one page task per field
            doc.run(f["sel"], v, "set")
            done += 1
        doc.still_here()
        if submit:
            doc.run(submit, "", "click")
    except Refuse as e:
        raise Refuse("%s (%d of %d fields were set on %s before this; the submit was %s)"
                     % (e, done, len(fields), doc.origin, "not clicked" if submit else "not requested"))
    print("filled %d fields on %s" % (len(fields), doc.origin))


def do_capture(meta):
    allowed = {norm_origin(o) for o in meta.get("origins", [])} - {None}
    if not allowed:
        raise Refuse("entry has no http(s) address to compare with the page origin")
    c = open_tab(meta["cdp"], meta.get("target", ""))
    try:
        doc = Doc(c, allowed, "capture")
        res = doc.run(meta["sel"], "", "capture")      # guards + read in one page task in the pinned document
        doc.still_here()                               # the value is dropped unless the document is still the pinned one
    finally:
        c.ws.close()
    sys.stdout.write(res["v"])                          # the caller captures this into a variable
    sys.stdout.flush()
    sys.stderr.write("captured %d chars from %s\n" % (len(res["v"]), doc.origin))


def main():
    if len(sys.argv) != 2 or sys.argv[1] not in ("fill", "capture"):
        die(2, "usage: bw_cdp.py fill|capture")
    parts = sys.stdin.buffer.read().split(b"\0")
    if parts and parts[-1] == b"":
        parts.pop()
    try:
        meta = json.loads(parts[0])
        values = [p.decode("utf-8") for p in parts[1:]]
        if sys.argv[1] == "fill":
            do_fill(meta, values)
        else:
            do_capture(meta)
    except Refuse as e:
        die(5, "refused by policy: %s" % e)
    except SystemExit:
        raise
    except BaseException as e:                          # type name only: messages may carry values
        die(70, "internal error (%s)" % type(e).__name__)


if __name__ == "__main__":
    main()
