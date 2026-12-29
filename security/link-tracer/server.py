"""The local page: listens on this computer only and drives one trace at a time."""

import hmac
import json
import secrets
import threading
import time
import traceback
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

from findings import conclude
from report import render
from tracer import Tracer
from urls import BadUrl, clean_input

_WEB = Path(__file__).with_name("web")
_FILES = {
    "/": ("index.html", "text/html; charset=utf-8"),
    "/app.css": ("app.css", "text/css; charset=utf-8"),
    "/app.js": ("app.js", "text/javascript; charset=utf-8"),
}
_MAX_REQUEST = 64 * 1024
# The report is shown in a frame without scripts; its styles are inline.
_POLICY = (
    "default-src 'none'; script-src 'self'; style-src 'self' 'unsafe-inline'; connect-src 'self'; "
    "frame-src 'self'; frame-ancestors 'none'; base-uri 'none'; form-action 'none'"
)


class Job:
    """One running or finished analysis."""

    def __init__(self, url, offline, tracer):
        self.id = secrets.token_hex(8)
        self.url = url
        self.offline = offline
        self.tracer = tracer
        self.report = ""
        self.domains = []
        self.error = ""
        self.done = False

    def run(self):
        try:
            trace = self.tracer.run(self.url, self.offline)
            findings = conclude(trace)
            self.domains = [domain for domain, _ in findings.block] if findings.level != "unknown" else []
            self.report = render(trace, findings)
        except Exception:  # a hostile page must not leave the screen spinning
            traceback.print_exc()
            self.error = "分析時發生沒預料到的錯誤，詳細內容在黑色視窗裡。"
        finally:
            self.done = True

    def state(self):
        trace = self.tracer.trace
        hops = [hop.host for hop in list(trace.hops)] if trace and not self.offline else []
        return {
            "done": self.done, "error": self.error, "hops": hops,
            "report": self.report if self.done else "", "domains": self.domains,
            "filename": "link-report-%s.html" % time.strftime("%Y%m%d-%H%M%S"),
        }


class LinkTracerServer(ThreadingHTTPServer):
    daemon_threads = True
    allow_reuse_address = False  # on Windows, reuse would let another program share the port

    def __init__(self, port=0, make_tracer=Tracer):
        super().__init__(("127.0.0.1", port), Handler)
        self.token = secrets.token_urlsafe(24)
        self.make_tracer = make_tracer
        self.job = None
        self.lock = threading.Lock()

    @property
    def address(self):
        return "127.0.0.1:%d" % self.server_address[1]

    def start(self, url, offline):
        with self.lock:
            if self.job and not self.job.done:
                return None
            self.job = Job(url, offline, self.make_tracer())
            threading.Thread(target=self.job.run, daemon=True).start()
            return self.job


class Handler(BaseHTTPRequestHandler):
    server_version = "LinkTracer"
    sys_version = ""
    timeout = 30

    def log_message(self, *args):
        pass

    def do_GET(self):
        if not self._same_host():
            return self._reply(403, {"error": "forbidden"})
        found = _FILES.get(self.path)
        if not found:
            return self._reply(404, {"error": "not found"})
        body = (_WEB / found[0]).read_bytes()
        if self.path == "/":
            body = body.replace(b"{{token}}", self.server.token.encode())
        return self._send(200, body, found[1])

    def do_POST(self):
        # Another website can make a browser send requests here, but it cannot
        # read the token, set this header or fake the Origin and Host.
        token = self.headers.get("X-Link-Tracer-Token", "")
        origin = self.headers.get("Origin", "")
        if (
            not self._same_host()
            or origin not in ("", "http://" + self.server.address)
            or not hmac.compare_digest(token.encode(), self.server.token.encode())
        ):
            return self._reply(403, {"error": "forbidden"})
        try:
            size = int(self.headers.get("Content-Length", "0"))
            if not 0 <= size <= _MAX_REQUEST:
                return self._reply(413, {"error": "too large"})
            data = json.loads(self.rfile.read(size) or b"{}")
            if not isinstance(data, dict):
                raise ValueError
        except ValueError:
            return self._reply(400, {"error": "bad request"})
        action = {"/api/start": self._start, "/api/state": self._state, "/api/stop": self._stop}.get(self.path)
        return action(data) if action else self._reply(404, {"error": "not found"})

    def _start(self, data):
        try:
            url = clean_input(str(data.get("url", "")))
        except BadUrl as exc:
            return self._reply(400, {"error": str(exc)})
        job = self.server.start(url, bool(data.get("offline")))
        if job is None:
            return self._reply(409, {"error": "上一條還在分析，先等它跑完或按停止。"})
        return self._reply(200, {"id": job.id})

    def _state(self, data):
        job = self.server.job
        if job is None or job.id != data.get("id"):
            return self._reply(404, {"error": "這次分析已經被新的分析取代了。"})
        return self._reply(200, job.state())

    def _stop(self, data):
        job = self.server.job
        if job and job.id == data.get("id"):
            job.tracer.stop()
        return self._reply(200, {})

    def _same_host(self):
        """Refuse DNS rebinding: the page is only ever opened by this name."""
        return self.headers.get("Host", "") == self.server.address

    def _reply(self, status, data):
        self._send(status, json.dumps(data, ensure_ascii=False).encode(), "application/json; charset=utf-8")

    def _send(self, status, body, kind):
        self.send_response(status)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Content-Security-Policy", _POLICY)
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("Referrer-Policy", "no-referrer")
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(body)
