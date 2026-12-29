"""Follow a link one hop at a time and record what each hop did."""

import re
import threading
import time
from dataclasses import dataclass, field

from decoders import decode_url, split_values
from fetcher import BlockedAddress, Fetcher, FetchError
from pages import Page, read_page
from urls import BadUrl, base_domain, host_of, normalise

MAX_HOPS = 15
MAX_SECONDS = 120

# Why a trace ended.
CAPTCHA = "captcha"
PAGE = "page"
NEEDS_SCRIPT = "needs_script"
CHOICE = "choice"
HTTP_ERROR = "http_error"
NOT_A_PAGE = "not_a_page"
OTHER_APP = "other_app"
BLOCKED = "blocked"
FAILED = "failed"
LOOP = "loop"
LIMIT = "limit"
STOPPED = "stopped"
OFFLINE = "offline"

# Notes that other modules look for.
SAME_SUBDOMAIN = "子網域和上一站相同"
MADE_ON_CLICK = "網址是當場產生的"


@dataclass
class Hop:
    url: str
    how: str = ""  # how the hop before sent the visitor here
    code: str = ""  # the redirect statement, when it was a script
    response: object = None
    page: Page = field(default_factory=Page)
    decoded: list = field(default_factory=list)
    traits: list = field(default_factory=list)
    error: str = ""

    @property
    def host(self):
        return host_of(self.url)


@dataclass
class Trace:
    start_url: str
    hops: list = field(default_factory=list)
    ending: str = ""
    detail: str = ""
    next_url: str = ""  # known next address that was not opened
    choices: list = field(default_factory=list)
    carried: list = field(default_factory=list)  # [(value, [hop numbers])]
    started_at: float = 0.0
    finished_at: float = 0.0


class Tracer:
    def __init__(self, fetcher=None, max_hops=MAX_HOPS, max_seconds=MAX_SECONDS):
        self._fetcher = fetcher or Fetcher()
        self._max_hops = max_hops
        self._max_seconds = max_seconds
        self._stop = threading.Event()
        self.trace = None

    def stop(self):
        self._stop.set()
        self._fetcher.abort()

    def run(self, url, offline=False):
        trace = self.trace = Trace(start_url=url, started_at=time.time())
        try:
            if offline:
                trace.hops.append(Hop(url, decoded=decode_url(url)))
                trace.ending = OFFLINE
            else:
                self._follow(trace, url)
        finally:
            trace.carried = _carried_values(trace.hops)
            trace.finished_at = time.time()
        return trace

    def _follow(self, trace, url):
        how = code = ""
        visits = {}
        deadline = time.monotonic() + self._max_seconds
        while True:
            if self._stop.is_set():
                return _end(trace, STOPPED, next_url=url)
            if len(trace.hops) >= self._max_hops or time.monotonic() > deadline:
                return _end(trace, LIMIT, next_url=url)
            # Some sites set a cookie and send the visitor back once.
            visits[url] = visits.get(url, 0) + 1
            if visits[url] > 2:
                return _end(trace, LOOP, next_url=url)
            hop = Hop(url, how, code, decoded=decode_url(url))
            trace.hops.append(hop)
            try:
                hop.response = self._fetcher.fetch(url)
            except BlockedAddress as exc:
                hop.error = str(exc)
                return _end(trace, BLOCKED, str(exc))
            except FetchError as exc:
                hop.error = str(exc)
                return _end(trace, STOPPED if self._stop.is_set() else FAILED, str(exc))
            if not hop.response.body_skipped:
                hop.page = read_page(hop.response.body, url, hop.response.headers)
            hop.traits = _traits(hop, trace.hops)
            step = self._next(trace, hop)
            if step is None:
                return None
            url, how, code = step

    def _next(self, trace, hop):
        """Return (url, how, code) for the next hop, or end the trace."""
        response, page = hop.response, hop.page
        location = response.header("location")
        if 300 <= response.status < 400 and location:
            return _go(trace, location, hop.url, "HTTP %d" % response.status, "")
        if page.gate:
            return _end(trace, CAPTCHA, page.gate, next_url=_behind_gate(hop))
        if response.body_skipped:
            return _end(trace, NOT_A_PAGE, response.content_type or "附件")
        auto = [item for item in page.candidates if item.when == "auto" and item.url != hop.url]
        maybe = [item for item in page.candidates if item.when == "condition" and item.url != hop.url]
        if auto:
            return _go(trace, auto[0].url, hop.url, auto[0].how, auto[0].code)
        if maybe:
            targets = list(dict.fromkeys(item.url for item in maybe))
            if len(targets) == 1:
                return _go(trace, targets[0], hop.url, maybe[0].how + "（有條件）", maybe[0].code)
            trace.choices = targets
            return _end(trace, CHOICE)
        if response.status >= 400:
            return _end(trace, HTTP_ERROR, str(response.status))
        if page.unresolved:
            return _end(trace, NEEDS_SCRIPT, page.unresolved[0])
        if page.script_count and len(page.text) < 40 and not page.title and not page.offers:
            return _end(trace, NEEDS_SCRIPT)
        return _end(trace, PAGE)


def _behind_gate(hop):
    """Where the check would lead, when the page's own source already says so."""
    page = hop.page
    later = [item.url for item in page.candidates if item.when != "auto"]
    now = [item.url for item in page.candidates if item.when == "auto"]
    for url in later + now + [link for _, link in page.links]:
        if url != hop.url:
            return url
    return ""


def _go(trace, target, base, how, code):
    try:
        return normalise(target, base), how, code
    except BadUrl as exc:
        scheme = re.match(r"([a-zA-Z][\w+.-]*):", target.strip())
        if scheme and scheme.group(1).lower() not in ("http", "https"):
            return _end(trace, OTHER_APP, scheme.group(1).lower(), next_url=target.strip()[:2000])
        return _end(trace, FAILED, str(exc))


def _end(trace, ending, detail="", next_url=""):
    trace.ending = ending
    trace.detail = detail
    trace.next_url = next_url


def _traits(hop, hops):
    """Short notes on the server and on how this hop behaves."""
    response = hop.response
    notes = []
    for name, label in (("server", "伺服器"), ("x-powered-by", "執行環境"), ("x-served-by", "轉址軟體／節點")):
        if response.header(name):
            notes.append((label, response.header(name)[:200]))
    names = [cookie.split("=", 1)[0].strip()[:60] for cookie in response.cookies]
    if names:
        notes.append(("設了 Cookie", "、".join(names)))
    values = [cookie.split("=", 1)[-1] for cookie in response.cookies]
    if "XSRF-TOKEN" in names and any(value.startswith("eyJpdiI6") for value in values):
        notes.append(("推測的框架", "Laravel，依據是 Cookie 的格式"))
    if response.certificate_problem:
        notes.append(("憑證有問題", response.certificate_problem))
    if response.truncated:
        notes.append(("內容沒有讀完", "太大或太慢，只分析了前面的部分"))
    for name, item in hop.decoded:
        if item.kind == "time" and item.method.startswith("UUID") and len(hops) > 1:
            before = hops[-2].response
            if before is not None and abs(item.when - before.requested_at) < 120:
                notes.append((MADE_ON_CLICK, "UUID 裡的時間和上一站的連線時間幾乎相同"))
                break
    if len(hops) > 1:
        first, second = hops[-2].host.split("."), hop.host.split(".")
        if (
            hops[-2].host != hop.host and len(first) > 2 and first[0] == second[0]
            and len(first[0]) >= 4 and base_domain(hop.host) != base_domain(hops[-2].host)
        ):
            notes.append((SAME_SUBDOMAIN, "都是 %s，主網域不同" % first[0]))
    return notes


def _carried_values(hops):
    """Find identifiers that reappear from hop to hop."""
    seen = {}
    for number, hop in enumerate(hops, 1):
        values = {value for _, value in split_values(hop.url)}
        values |= {item.value for _, item in hop.decoded if item.kind == "text"}
        for cookie in hop.response.cookies if hop.response else ():
            values |= set(re.split(r"[-|.:]", cookie.split(";")[0].split("=", 1)[-1]))
        for value in values:
            if 6 <= len(value) <= 80 and any(char.isdigit() for char in value) and "/" not in value:
                seen.setdefault(value, []).append(number)
    # A decoded campaign code usually sits inside a longer value further up.
    for value, numbers in seen.items():
        for number, hop in enumerate(hops, 1):
            if number not in numbers and len(value) >= 12 and value in hop.url:
                numbers.append(number)
        numbers.sort()
    repeated = [(value, numbers) for value, numbers in seen.items() if len(numbers) > 1]
    return sorted(repeated, key=lambda item: (item[1][0], -len(item[1])))[:12]
