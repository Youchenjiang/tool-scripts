"""Fetch exactly one hop of a hostile link.

Rules this module keeps:
- never follow a redirect by itself, never run page code;
- connect only to public addresses, and to the very address that was checked
  (a second DNS answer cannot swap in a private one);
- bound the time and the number of bytes for every request.
"""

import http.client
import ipaddress
import re
import socket
import ssl
import threading
import time
import urllib.request
import zlib
from dataclasses import dataclass, field
from http.cookiejar import CookieJar
from urllib.parse import urlsplit

USER_AGENT = (
    "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 "
    "(KHTML, like Gecko) Chrome/143.0.0.0 Safari/537.36"
)
REQUEST_HEADERS = {
    "User-Agent": USER_AGENT,
    "Accept": "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8",
    "Accept-Language": "zh-TW,zh;q=0.9,en;q=0.8",
    "Accept-Encoding": "gzip, deflate",
    "Connection": "close",
}
MAX_BODY = 1024 * 1024
HOP_TIMEOUT = 20.0
_TEXT_TYPES = ("text/", "application/xhtml", "application/xml", "application/json", "application/javascript")
_NAT64 = ipaddress.ip_network("64:ff9b::/96")


class FetchError(Exception):
    """A hop could not be fetched. The message is shown to the person."""


class BlockedAddress(FetchError):
    """The hop points inside the person's own network."""


@dataclass
class Response:
    url: str
    status: int
    reason: str
    headers: list
    body: str = ""
    ip: str = ""
    truncated: bool = False
    body_skipped: bool = False
    certificate_problem: str = ""
    requested_at: float = 0.0
    cookies: list = field(default_factory=list)

    def header(self, name):
        name = name.lower()
        for key, value in self.headers:
            if key.lower() == name:
                return value
        return ""

    @property
    def content_type(self):
        return self.header("content-type").split(";")[0].strip().lower()


def is_public(address):
    """True only for addresses that are reachable on the public internet."""
    ip = ipaddress.ip_address(address.split("%")[0])
    if ip.version == 6:
        inner = ip.ipv4_mapped or ip.sixtofour
        if inner is None and ip in _NAT64:
            inner = ipaddress.ip_address(int(ip) & 0xFFFFFFFF)
        if inner is None and ip.teredo:
            inner = ip.teredo[1]
        if inner is not None:
            return is_public(str(inner))
    return ip.is_global and not (ip.is_multicast or ip.is_reserved or ip.is_unspecified)


def resolve(host, port):
    """Return the addresses of a host, refusing it when any is not public."""
    try:
        found = socket.getaddrinfo(host, port, type=socket.SOCK_STREAM)
    except (socket.gaierror, UnicodeError) as exc:
        raise FetchError("查不到這個網域（DNS 沒有結果），可能已經下架。") from exc
    addresses = list(dict.fromkeys(item[4][0] for item in found))
    for address in addresses:
        if not is_public(address):
            raise BlockedAddress(
                "這一站指向非公開位址 %s，已擋下，沒有連線。"
                "如果你開著會改寫 DNS 的 VPN 或代理程式，先關掉再試。" % address
            )
    # IPv4 first: many home networks announce IPv6 without a working route.
    return sorted(addresses, key=lambda item: ":" in item)


def connect(address, port, timeout):
    return socket.create_connection((address, port), timeout=timeout)


class Fetcher:
    """One tracing session: keeps cookies in memory between hops."""

    def __init__(self, resolver=resolve, connector=connect, tls_context=None, timeout=HOP_TIMEOUT):
        self._resolve = resolver
        self._connect = connector
        self._tls_context = tls_context or ssl.create_default_context()
        self._timeout = timeout
        self._jar = CookieJar()
        self._live = None
        self._closed = threading.Event()

    def abort(self):
        """Stop the request in progress, from another thread."""
        self._closed.set()
        _kill(self._live)

    def fetch(self, url):
        parts = urlsplit(url)
        secure = parts.scheme == "https"
        port = parts.port or (443 if secure else 80)
        if port < 1024 and port not in (80, 443):
            raise FetchError("這一站用了不屬於網頁的連接埠 %d，已擋下。" % port)
        addresses = self._resolve(parts.hostname, port)
        deadline = time.monotonic() + self._timeout
        try:
            return self._request(url, parts, addresses, port, secure, deadline, verify=True)
        except ssl.SSLCertVerificationError as exc:
            # The request has not been sent yet at this point. Scam hosts often
            # have a broken certificate; go on, but say so in the report.
            problem = exc.verify_message or "憑證驗證失敗"
            try:
                response = self._request(url, parts, addresses, port, secure, deadline, verify=False)
            except (OSError, http.client.HTTPException) as again:
                raise self._explain(again, deadline) from again
            response.certificate_problem = problem
            return response
        except (OSError, http.client.HTTPException) as exc:
            raise self._explain(exc, deadline) from exc

    def _explain(self, exc, deadline):
        if self._closed.is_set():
            return FetchError("已手動停止。")
        if isinstance(exc, (socket.timeout, TimeoutError)) or time.monotonic() >= deadline:
            return FetchError("等太久沒有回應（超過 %d 秒）。" % self._timeout)
        if isinstance(exc, ConnectionRefusedError):
            return FetchError("對方主機拒絕連線，可能已經下架。")
        if isinstance(exc, ssl.SSLError):
            return FetchError("加密連線建立失敗（%s）。" % (exc.reason or "TLS 錯誤"))
        return FetchError("連線中斷（%s）。" % type(exc).__name__)

    def _request(self, url, parts, addresses, port, secure, deadline, verify):
        sock = self._open(addresses, port, deadline)
        self._live = sock
        # Socket timeouts restart with every byte, so a slow drip could hold the
        # tool for hours. This timer ends the hop at the deadline regardless.
        watchdog = threading.Timer(max(0.1, deadline - time.monotonic()), lambda: _kill(self._live))
        watchdog.daemon = True
        watchdog.start()
        try:
            if self._closed.is_set():
                raise OSError("stopped")
            if secure:
                context = self._tls_context if verify else _unverified_context()
                sock = context.wrap_socket(sock, server_hostname=parts.hostname, do_handshake_on_connect=False)
                self._live = sock
                sock.do_handshake()
            return self._exchange(sock, url, parts, port, deadline)
        finally:
            watchdog.cancel()
            self._live = None
            sock.close()

    def _open(self, addresses, port, deadline):
        error = None
        for address in addresses[:4]:
            left = deadline - time.monotonic()
            if left <= 0:
                break
            try:
                sock = self._connect(address, port, min(left, 8.0))
                sock.settimeout(max(0.1, deadline - time.monotonic()))
                self._address = address
                return sock
            except OSError as exc:
                error = exc
        raise error or TimeoutError()

    def _exchange(self, sock, url, parts, port, deadline):
        connection = http.client.HTTPConnection(parts.hostname, port)
        connection.sock = sock
        target = parts.path or "/"
        if parts.query:
            target += "?" + parts.query
        carrier = urllib.request.Request(url)
        self._jar.add_cookie_header(carrier)
        connection.putrequest("GET", target, skip_host=True, skip_accept_encoding=True)
        connection.putheader("Host", parts.netloc.rsplit("@", 1)[-1])
        for name, value in REQUEST_HEADERS.items():
            connection.putheader(name, value)
        cookie = carrier.get_header("Cookie") or carrier.unredirected_hdrs.get("Cookie")
        if cookie:
            connection.putheader("Cookie", cookie)
        requested_at = time.time()
        connection.endheaders()
        raw = connection.getresponse()
        self._jar.extract_cookies(raw, carrier)

        result = Response(
            url=url, status=raw.status, reason=raw.reason or "", headers=raw.getheaders(),
            ip=self._address, requested_at=requested_at,
        )
        result.cookies = [value for key, value in result.headers if key.lower() == "set-cookie"]
        kind = result.content_type
        attachment = result.header("content-disposition").lower().startswith("attachment")
        if attachment or (kind and not kind.startswith(_TEXT_TYPES)):
            result.body_skipped = True  # never pull a possible malware file down
            return result
        result.body, result.truncated = _read_text(raw, result, deadline)
        return result


def _read_text(raw, response, deadline):
    encoding = response.header("content-encoding").strip().lower()
    inflate = None
    if encoding in ("gzip", "x-gzip"):
        inflate = zlib.decompressobj(16 + zlib.MAX_WBITS)
    elif encoding == "deflate":
        inflate = zlib.decompressobj()
    body = bytearray()
    received = 0
    truncated = False
    while True:
        if time.monotonic() >= deadline:
            truncated = True
            break
        try:
            chunk = raw.read1(16384)
        except (OSError, http.client.HTTPException):
            truncated = True  # keep what arrived; the clue is usually at the top
            break
        if not chunk:
            break
        received += len(chunk)
        if inflate:
            try:
                chunk = inflate.decompress(chunk, MAX_BODY + 1 - len(body))
            except zlib.error:
                truncated = True
                break
        body += chunk
        if len(body) > MAX_BODY or received > MAX_BODY:
            del body[MAX_BODY:]
            truncated = True
            break
    return _decode(bytes(body), response.header("content-type")), truncated


def _decode(body, content_type):
    match = re.search(r"charset=[\"']?([\w-]+)", content_type, flags=re.I)
    if not match:
        head = body[:2048].decode("ascii", "ignore")
        match = re.search(r"<meta[^>]+charset=[\"']?([\w-]+)", head, flags=re.I)
    try:
        return body.decode(match.group(1) if match else "utf-8", "replace")
    except (LookupError, UnicodeError):
        return body.decode("utf-8", "replace")


def _unverified_context():
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
    context.check_hostname = False
    context.verify_mode = ssl.CERT_NONE
    return context


def _kill(sock):
    if sock is None:
        return
    try:
        sock.shutdown(socket.SHUT_RDWR)
    except (OSError, ValueError):
        pass
