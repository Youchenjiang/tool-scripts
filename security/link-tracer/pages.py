"""Pull facts out of a page's source: forwarding, captcha, offer, forms.

The page is only ever text here. The scanner is hand-written because the page is
hostile: it stops at a time limit instead of trusting the input to be sane.
"""

import html
import json
import re
import time
from dataclasses import dataclass, field

from scripts import read_script
from urls import BadUrl, normalise

MAX_SECONDS = 3.0
MAX_META_DELAY = 60

_TAG = re.compile(r"<(/?)([a-zA-Z][\w:-]*)((?:\"[^\"]*\"|'[^']*'|[^'\">])*)>")
_ATTRIBUTE = re.compile(r"([^\s=/\"'<>]+)(?:\s*=\s*(\"[^\"]*\"|'[^']*'|[^\s\"'>]+))?")
_VOID_TEXT = ("script", "style", "template", "svg")

# Strings that only a captcha widget or a browser check puts on a page.
_GATES = (
    ("hCaptcha", r"hcaptcha\.com/1/|[\"'\s]h-captcha[\"'\s]"),
    ("reCAPTCHA", r"google\.com/recaptcha/|recaptcha\.net/recaptcha/|[\"'\s]g-recaptcha[\"'\s]"),
    ("Cloudflare Turnstile", r"challenges\.cloudflare\.com/turnstile|[\"'\s]cf-turnstile[\"'\s]"),
    ("Cloudflare 瀏覽器檢查", r"/cdn-cgi/challenge-platform/.{0,80}orchestrate|window\._cf_chl_opt"),
    ("GeeTest", r"geetest\.com|initGeetest"),
    ("Arkose", r"arkoselabs\.com|funcaptcha\.com"),
    ("DataDome", r"captcha-delivery\.com"),
    ("AWS WAF", r"awswaf\.com/.{0,120}challenge"),
)

_LINK_NAME = re.compile(r"offer|redirect|target|dest|landing|next|goto", re.I)
_ADVERT = re.compile(r"offer|campaign|promo|advert", re.I)
_LINK_VALUE = re.compile(r"^(https?://|/(?!/))[^\s<>\"']+$")
_ASSET = re.compile(r"\.(?:js|css|png|jpe?g|gif|svg|webp|ico|woff2?|mp4)(?:[?#]|$)", re.I)


@dataclass
class Candidate:
    """A place the page could send the visitor to."""

    url: str
    how: str
    when: str = "auto"  # auto, condition or event
    trigger: str = ""
    code: str = ""


@dataclass
class Page:
    title: str = ""
    text: str = ""
    candidates: list = field(default_factory=list)
    unresolved: list = field(default_factory=list)  # code that jumps to an unknown place
    gate: str = ""
    offers: list = field(default_factory=list)  # [{"name":, "description":, "campaign":}]
    links: list = field(default_factory=list)  # links stored in script variables
    frames: list = field(default_factory=list)
    form_hosts: list = field(default_factory=list)
    inputs: list = field(default_factory=list)
    script_count: int = 0


def read_page(source, url, headers=()):
    page = Page()
    inline = []
    base = url
    deadline = time.monotonic() + MAX_SECONDS
    words = []
    in_noscript = False
    position = 0
    while time.monotonic() < deadline:
        start = source.find("<", position)
        chunk = source[position:start if start >= 0 else len(source)]
        if chunk.strip():
            words.append(chunk)
        if start < 0:
            break
        if source.startswith("<!--", start):
            end = source.find("-->", start + 4)
            position = end + 3 if end >= 0 else len(source)
            continue
        match = _TAG.match(source, start)
        if not match:
            position = start + 1
            continue
        position = match.end()
        closing, name = match.group(1), match.group(2).lower()
        if name == "title":
            if not closing:
                end = source.find("</", position)
                end = end if end >= 0 else min(len(source), position + 500)
                page.title = _plain(source[position:end])[:300]
                position = end
            continue
        if name == "noscript":
            in_noscript = not closing
            continue
        if closing:
            continue
        attributes = _attributes(match.group(3))
        if name in _VOID_TEXT and not match.group(3).rstrip().endswith("/"):
            closer = re.compile("</" + name + r"\s*>", re.I).search(source, position)
            end = closer.start() if closer else len(source)
            if name == "script":
                page.script_count += 1
                kind = attributes.get("type", "").lower()
                if "src" not in attributes and (not kind or "javascript" in kind or kind == "module"):
                    inline.append(source[position:end])
            position = closer.end() if closer else len(source)
        elif name == "base" and attributes.get("href"):
            base = _resolve(attributes["href"], url) or base
        elif name == "meta" and attributes.get("http-equiv", "").lower() == "refresh":
            _refresh(page, attributes.get("content", ""), base, "meta refresh", in_noscript)
        elif name in ("iframe", "frame") and attributes.get("src"):
            target = _resolve(attributes["src"], base)
            if target:
                page.frames.append(target)
        elif name == "form":
            target = _resolve(attributes.get("action") or url, base)
            if target:
                page.form_hosts.append(target)
        elif name == "input":
            page.inputs.append(" ".join(
                attributes.get(key, "") for key in ("type", "name", "autocomplete", "placeholder")
            ).lower())
    page.text = _plain(" ".join(words))[:20000]
    for name, value in headers:
        if name.lower() == "refresh":
            _refresh(page, value, base, "Refresh 標頭", False)
    page.gate = _gate(source, headers)
    known = {}
    for script in inline:
        known.update(read_script(script, url, known).strings)
    for script in inline:
        _read_inline(page, script, url, base, known)
    _drop_repeats(page)
    return page


def _plain(text):
    return re.sub(r"\s+", " ", html.unescape(text)).strip()


def _attributes(text):
    found = {}
    for match in _ATTRIBUTE.finditer(text[:20000]):
        value = match.group(2) or ""
        if value[:1] in "\"'" and value:
            value = value[1:-1]
        found.setdefault(match.group(1).lower(), html.unescape(value))
    return found


def _resolve(target, base):
    try:
        return normalise(target, base)
    except (BadUrl, ValueError):
        return ""


def _refresh(page, content, base, how, in_noscript):
    match = re.match(r"\s*([\d.]*)\s*[;,]?\s*(?:url\s*=\s*)?(.*)$", content, flags=re.I | re.S)
    if not match or not match.group(2).strip():
        return
    delay = float(match.group(1)) if re.fullmatch(r"\d+(\.\d+)?", match.group(1)) else 0
    target = match.group(2).strip()
    if target[0] in "\"'":
        target = target[1:].split(target[0])[0]
    target = _resolve(target, base) or target
    when = "event" if in_noscript or delay > MAX_META_DELAY else "auto"
    trigger = "瀏覽器關閉 JavaScript 時" if in_noscript else ("%d 秒後" % delay if when == "event" else "")
    page.candidates.append(Candidate(target, how, when, trigger, content[:300]))


def _gate(source, headers):
    if any(name.lower() == "cf-mitigated" and "challenge" in value.lower() for name, value in headers):
        return "Cloudflare 瀏覽器檢查"
    for name, pattern in _GATES:
        if re.search(pattern, source, flags=re.I):
            return name
    return ""


def _read_inline(page, script, url, base, known):
    facts = read_script(script, url, known)
    for jump in facts.jumps:
        if jump.target is None:
            page.unresolved.append(jump.code)
            continue
        # Keep schemes such as line:// as they are: the tracer stops there.
        target = _resolve(jump.target, base) or jump.target
        page.candidates.append(Candidate(target, "JavaScript", jump.when, jump.trigger, jump.code))
    for name, value in facts.strings.items():
        if _LINK_NAME.search(name) and _LINK_VALUE.match(value) and not _ASSET.search(value):
            target = _resolve(value, base)
            if target:
                page.links.append((name, target))
    for name, data in _objects(script):
        # Ordinary sites also keep names and descriptions in script data, so the
        # source itself has to call it an offer or a campaign.
        if _ADVERT.search(name) or isinstance(data, dict) and any(_ADVERT.search(key) for key in data):
            _collect_offers(page, data)


def _objects(script):
    """Yield (variable name, value) for JSON literals assigned to variables."""
    decoder = json.JSONDecoder()
    for match in list(re.finditer(r"([\w$]{1,80})\s*=\s*(?=[{\[])", script))[:200]:
        try:
            yield match.group(1), decoder.raw_decode(script, match.end())[0]
        except (ValueError, RecursionError):
            continue


def _collect_offers(page, data, campaign="", depth=0):
    if depth > 8 or len(page.offers) >= 10:
        return
    if isinstance(data, list):
        for item in data[:50]:
            _collect_offers(page, item, campaign, depth + 1)
        return
    if not isinstance(data, dict):
        return
    campaign = str(data.get("campaign_id") or data.get("campaign") or campaign)
    name = data.get("name") or data.get("title") or data.get("offer_name")
    about = data.get("description") or data.get("headline")
    if isinstance(name, str) and isinstance(about, str) and name.strip():
        page.offers.append({"name": name[:200], "description": about[:500], "campaign": campaign[:60]})
    for value in data.values():
        _collect_offers(page, value, campaign, depth + 1)


def _drop_repeats(page):
    seen = set()
    kept = []
    for item in page.candidates:
        key = (item.url, item.when)
        if key not in seen:
            seen.add(key)
            kept.append(item)
    page.candidates = kept[:30]
    page.links = list(dict.fromkeys(page.links))[:20]
    page.frames = list(dict.fromkeys(page.frames))[:20]
    page.unresolved = page.unresolved[:10]
