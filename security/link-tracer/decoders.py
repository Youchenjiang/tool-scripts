"""Decode the values that trackers hide in addresses. Pure text work."""

import base64
import binascii
import codecs
import re
import uuid
from dataclasses import dataclass
from datetime import datetime, timezone
from urllib.parse import unquote, urlsplit

_UUID = re.compile(r"[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[1-8][0-9a-fA-F]{3}-[89abAB][0-9a-fA-F]{3}-[0-9a-fA-F]{12}")
_EMAIL = re.compile(r"[\w.+-]+@[\w-]+(?:\.[\w-]+)+")
_UUID_EPOCH = 0x01B21DD213814000  # 1582-10-15 to 1970-01-01, in 100 ns steps


@dataclass
class Decoded:
    raw: str
    value: str
    method: str
    kind: str = "text"  # text, url, email or time
    when: float = 0.0


def split_values(url):
    """Break an address into named pieces: path parts, query values, fragment."""
    parts = urlsplit(url)
    pieces = []
    for text in re.split(r"[/|;]", parts.path):
        if text:
            pieces.append(("路徑", unquote(text)))
    for label, query in (("", parts.query), ("#", parts.fragment)):
        if label and "=" not in query:
            pieces += [("#", unquote(text)) for text in re.split(r"[/|;]", query) if text]
            continue
        if label:
            query = query.split("?", 1)[-1]
        for item in re.split(r"[&;]", query):
            name, mark, value = item.partition("=")
            if value or (name and not mark):
                pieces.append((label + (name if mark else "參數"), unquote(value if mark else name)))
    return [(name, value) for name, value in pieces if value][:200]


def decode_url(url):
    """Return [(piece name, Decoded)] for everything that could be read."""
    found = []
    for name, value in split_values(url):
        found += [(name, item) for item in decode_value(value)]
    return found


def decode_value(value):
    value = value.strip()[:4096]
    found = []
    for match in _UUID.finditer(value):
        moment = uuid_time(match.group())
        if moment:
            found.append(Decoded(match.group(), "", "UUID v1 內含產生時間", "time", moment))
    if found:
        return found
    if re.match(r"https?://[^\s]+$", value, flags=re.I):
        return [Decoded(value, value, "參數裡夾帶的網址", "url")]
    if _EMAIL.fullmatch(value):
        return [Decoded(value, value, "沒有編碼的信箱", "email")]
    moment = _timestamp(value)
    if moment:
        return [Decoded(value, "", moment[1], "time", moment[0])]
    text, method = _best_text(value)
    if text:
        kind = "url" if re.match(r"https?://", text, flags=re.I) else "email" if _EMAIL.fullmatch(text) else "text"
        return [Decoded(value, text, method, kind)]
    return []


def uuid_time(text):
    """Creation time stored in a version 1 UUID, as a Unix timestamp."""
    try:
        value = uuid.UUID(text)
    except ValueError:
        return 0.0
    if value.version != 1:
        return 0.0
    moment = (value.time - _UUID_EPOCH) / 1e7
    return moment if _plausible(moment) else 0.0


def _timestamp(value):
    if re.fullmatch(r"\d{10}", value) and _plausible(int(value)):
        return int(value), "Unix 時間（秒）"
    if re.fullmatch(r"\d{13}", value) and _plausible(int(value) / 1000):
        return int(value) / 1000, "Unix 時間（毫秒）"
    return None


def _plausible(moment):
    return 1420070400 <= moment <= 2208988800  # 2015 to 2040


def _best_text(value):
    """Try the usual cheap encodings and keep the most text-like result."""
    options = []
    for method, text in (
        ("Base64", _base64(value)),
        ("ROT13 再 Base64", _base64(codecs.encode(value, "rot13"))),
        ("Base64（反轉字串）", _base64(value[::-1])),
        ("十六進位", _hex(value)),
    ):
        if text:
            options.append((_score(text), method, text))
    if not options:
        return "", ""
    score, method, text = max(options, key=lambda item: item[0])
    # A second layer is common enough to be worth one more look.
    again = _base64(text) if len(text) >= 12 else ""
    if again and _score(again) >= score:
        return again, method + "，再 Base64"
    return text, method


def _base64(value):
    body = value.rstrip("=").replace("-", "+").replace("_", "/")
    if len(body) < 6 or len(body) % 4 == 1 or not re.fullmatch(r"[A-Za-z0-9+/]+", body):
        return ""
    if "=" not in value and (len(body) < 8 or body.isdigit() or body.isalpha() and body.islower()):
        return ""
    try:
        raw = base64.b64decode(body + "=" * (-len(body) % 4))
    except (binascii.Error, ValueError):
        return ""
    # The unused low bits are zero in real Base64; ordinary words fail this.
    if base64.b64encode(raw).decode().rstrip("=") != body:
        return ""
    return _readable(raw)


def _hex(value):
    if len(value) < 12 or len(value) % 2 or not re.fullmatch(r"[0-9a-fA-F]+", value) or value.isdigit():
        return ""
    return _readable(bytes.fromhex(value))


def _readable(raw):
    try:
        text = raw.decode("utf-8")
    except UnicodeDecodeError:
        return ""
    if not text.isprintable() or len(text) < 3:
        return ""
    if any(ord(char) > 127 and not _cjk(char) for char in text):
        return ""
    return text if _score(text) >= (0.9 if len(text) < 12 else 0.8) else ""


def _cjk(char):
    return "\u3000" <= char <= "\u9fff" or "\uff00" <= char <= "\uffef"


def _score(text):
    """Share of characters that ordinary identifiers and addresses use."""
    good = sum(char.isalnum() or char in "-_.:/?&=%@ " for char in text)
    return good / len(text)


def format_time(moment, zone):
    return datetime.fromtimestamp(moment, timezone.utc).astimezone(zone).strftime("%Y-%m-%d %H:%M:%S")
