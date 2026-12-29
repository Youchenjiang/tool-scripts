"""A made-up copy of a real five-hop gambling spam chain (seen December 2026).

The structure, headers and page code follow the original. Every tracking code,
click id, cookie, campaign number, domain and brand is invented, and the domains
use the reserved .example ending, so nothing here can reach a real site.
"""

import base64
import codecs
import json
import threading
import time
import uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

START = (
    "https://storage.googleapis.com/sample-bucket/page.html"
    "#/redirect.html?od=1syl0a111b22cddd3_vl_samplevl_2ab4.7sample.S00abcde1fg222hi03j_x10001"
)
GATE = "gate-check.example"
CLICK = "shop-click.example"
ROUTER_A = "qwxyz.first-router.example"
ROUTER_B = "qwxyz.second-router.example"
VISIT = "123456789"
CLICK_CODE = "abcd__1a2bc30de4567890f1g23"


def hidden(text):
    """The encoding the original used: Base64, then ROT13."""
    return codecs.encode(base64.b64encode(text.encode()).decode(), "rot13")


CLICK_PATH = "/Sample0Token0Sample0Token~~/%s/ab1cd|%s|k5ab9|11abcd|100v0xy|100001|S|%s|PC|1234ab5/%s" % (
    CLICK_CODE, hidden("gmail"), hidden("mailcamp"), hidden("syl0a111b22cddd3_vl_samplevl_2ab4"),
)
OFFER = {
    "id": "0SAMPLE0",
    "data": {"name": "Example Casino", "description": "New Players Spin the Wheel and Get Your Bonus!"},
    "campaign_id": "1000",
}


def time_uuid(moment):
    """A version 1 UUID for a given Unix time, with a made-up node."""
    ticks = int(moment * 1e7) + 0x01B21DD213814000
    return str(uuid.UUID(fields=(
        ticks & 0xFFFFFFFF, (ticks >> 32) & 0xFFFF, ((ticks >> 48) & 0x0FFF) | 0x1000, 0x80, 0, 0x020000000001,
    )))


def respond(host, path, headers):
    """Return (status, headers, body) the way each original server did."""
    if host == "storage.googleapis.com":
        return 200, [("Content-Type", "text/html")], (
            "<script>document.location.href = 'http://%s/'+window.location.href.split('#')[1];</script>" % GATE
        )
    if host == GATE:
        server = [("Server", "Apache/2.4.58 (Ubuntu)"), ("X-Powered-By", "PHP/7.4.33")]
        if "od=" not in path or "Mozilla" not in headers.get("User-Agent", ""):
            return 404, server + [("Content-Type", "text/html")], "<h1>Not Found</h1>"
        return 302, server + [("Location", "https://www.%s%s" % (CLICK, CLICK_PATH))], ""
    if host == "www." + CLICK:
        cookie = "uid100=%s-20260101000000-00000000000000000000000000000000-; domain=%s; path=/" % (VISIT, CLICK)
        return 200, [("Server", "nginx"), ("Content-Type", "text/html"), ("Set-Cookie", cookie)], (
            '<script type="text/javascript">window.location.href="https://%s/?s1=%s&kw=100200&s2=100200&s3=%s"</script>'
            % (ROUTER_A, VISIT, CLICK_CODE)
        )
    seal = "eyJpdiI6InNhbXBsZS%s" % host.split(".")[1]
    router = [
        ("Content-Type", "text/html; charset=utf-8"), ("X-Redir", "true"), ("X-Served-By", "sample-router"),
        ("Set-Cookie", "XSRF-TOKEN=%s; path=/" % seal),
        ("Set-Cookie", "router_session=%s; path=/; httponly" % seal),
    ]
    if host == ROUTER_A:
        target = "https://%s/t/00112233aabb/%s/%s" % (ROUTER_B, time_uuid(time.time()), time_uuid(time.time() + 0.08))
        page = "<meta http-equiv=\"refresh\" content=\"0;url='%s'\" /><title>Redirecting to %s</title>" % (target, target)
        return 302, router + [("Location", target)], page
    if host == ROUTER_B:
        return 200, router, """<!DOCTYPE html><html><head><title>&#10024;</title>
<script>let templateVars = {"feed1":"\\/f\\/1000\\/sample?","enable_push":false};</script></head>
<body style="background-color:#000"><script>
let offer_1 = %s;
let offerLink_1 = "/fo/0SAMPLE0/sample/1000?";
</script>
<script src="https://hcaptcha.com/1/api.js" async defer></script>
<div class="h-captcha" data-sitekey="00000000-0000-0000-0000-000000000000" data-callback="onCaptchaSuccess"></div>
<script>function onCaptchaSuccess(token) { window.location.href = offerLink_1; }</script>
</body></html>""" % json.dumps(OFFER)
    return 404, [], ""


class LocalSites:
    """Serve made-up sites from this computer, chosen by the Host header."""

    def __init__(self, answer=respond):
        self.requests = []
        sites = self

        class Handler(BaseHTTPRequestHandler):
            def do_GET(self):
                host = self.headers.get("Host", "").split(":")[0]
                path = self.requestline.split()[1]  # self.path merges leading slashes
                sites.requests.append((host, path, dict(self.headers.items())))
                status, headers, body = answer(host, path, self.headers)
                body = body.encode() if isinstance(body, str) else body
                self.send_response_only(status)
                for name, value in headers:
                    self.send_header(name, value)
                if not any(name.lower() == "content-length" for name, _ in headers):
                    self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                try:
                    self.wfile.write(body)
                except OSError:
                    pass

            def log_message(self, *args):
                pass

        self._server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        self._server.daemon_threads = True
        threading.Thread(target=self._server.serve_forever, args=(0.02,), daemon=True).start()
        self.port = self._server.server_address[1]

    def close(self):
        self._server.shutdown()
        self._server.server_close()
