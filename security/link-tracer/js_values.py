"""Tokens and string values of JavaScript source, for scripts.py.

Nothing is executed. Reader evaluates a small, fixed set of string operations
and returns None for everything else.
"""

import base64
import binascii
import re
import time
from urllib.parse import parse_qs, quote, unquote, urlsplit

MAX_TOKENS = 60000
MAX_STRING = 16384
MAX_SECONDS = 2.0

_TOKEN = re.compile(
    r"""(?P<space>\s+|//[^\n]*|/\*.*?\*/|<!--[^\n]*)
      |(?P<string>"(?:\\.|[^"\\\n])*"|'(?:\\.|[^'\\\n])*'|`(?:\\.|[^`\\])*`)
      |(?P<number>0[xX][0-9a-fA-F]+|\d+(?:\.\d+)?)
      |(?P<name>[A-Za-z_$][\w$]*)
      |(?P<punct>=>|===|!==|==|!=|<=|>=|&&|\|\||\+=|\+\+|--|[{}()\[\];,.:?=+\-*/%<>!&|^~])
    """,
    re.X | re.S,
)
_REGEX = re.compile(r"/(?![/*])(?:\\.|\[(?:\\.|[^\]\\\n])*\]|[^/\\\[\n])+/[a-z]*")
_REGEX_AFTER = ("(", ",", "=", ":", "[", "!", "&&", "||", "?", "{", "}", ";", "return")
_ESCAPE = re.compile(r"\\(u\{[0-9a-fA-F]+\}|u[0-9a-fA-F]{4}|x[0-9a-fA-F]{2}|\n|.)", re.S)
_SIMPLE = {"n": "\n", "t": "\t", "r": "\r", "b": "\b", "f": "\f", "v": "\v", "0": "\0", "\n": ""}
WINDOW_NAMES = ("window", "self", "top", "parent", "document", "globalThis")


def tokenize(source):
    tokens = []
    position = 0
    # Hostile input can make every match scan to the end of the file.
    deadline = time.monotonic() + MAX_SECONDS
    while position < len(source) and len(tokens) < MAX_TOKENS and time.monotonic() < deadline:
        if source[position] == "/" and (not tokens or tokens[-1][1] in _REGEX_AFTER):
            regex = _REGEX.match(source, position)
            if regex:
                tokens.append(("regex", "/regex/", position, regex.end(), source))
                position = regex.end()
                continue
        match = _TOKEN.match(source, position)
        if not match:
            position += 1
            continue
        kind = match.lastgroup
        if kind != "space":
            text = _unquote(match.group()) if kind == "string" else match.group()
            # A string keeps a marker so that '"("' is never taken for a bracket.
            tokens.append((kind, text if kind != "string" else "\0" + text, match.start(), match.end(), source))
        position = match.end()
    return _plain_members(tokens)


def _plain_members(tokens):
    """Rewrite window["location"] as window.location, so one spelling is left."""
    out = []
    index = 0
    while index < len(tokens):
        kind, text = tokens[index][:2]
        if (
            text == "[" and out and (out[-1][0] == "name" or out[-1][1] in (")", "]"))
            and text_at(tokens, index + 2) == "]" and tokens[index + 1][0] == "string"
            and re.fullmatch(r"\0[A-Za-z_$][\w$]*", tokens[index + 1][1])
        ):
            _, name, start, end, source = tokens[index + 1]
            out.append(("punct", ".", tokens[index][2], start, source))
            out.append(("name", name[1:], start, tokens[index + 2][3], source))
            index += 3
            continue
        out.append(tokens[index])
        index += 1
    return out


def _unquote(raw):
    def one(match):
        code = match.group(1)
        if code[0] in "ux" and len(code) > 1:
            try:
                return chr(int(code[1:].strip("{}"), 16))
            except (ValueError, OverflowError):
                return ""
        return _SIMPLE.get(code, code)

    return _ESCAPE.sub(one, raw[1:-1])


def text_at(tokens, index):
    return tokens[index][1] if 0 <= index < len(tokens) else ""


class Reader:
    """Evaluate the small expression language used by redirect one-liners."""

    def __init__(self, tokens, at, names, page_url):
        self.tokens = tokens
        self.at = at
        self.names = names
        self.page = page_url
        self.depth = 0

    def peek(self):
        return text_at(self.tokens, self.at)

    def expression(self):
        self.depth += 1
        if self.depth > 40:
            return None
        value = self.unary()
        while self.peek() == "+":
            self.at += 1
            right = self.unary()
            value = _add(value, right)
        if self.peek() == "||" and value not in (None, ""):
            self.at += 1
            self.expression()  # the left side wins; skip the default
        self.depth -= 1
        return value

    def unary(self):
        if self.peek() == "-" and self.at + 1 < len(self.tokens) and self.tokens[self.at + 1][0] == "number":
            self.at += 1
            value = self.primary()
            return -value if isinstance(value, int) else None
        return self.postfix(self.primary())

    def primary(self):
        if self.at >= len(self.tokens):
            return None
        kind, text = self.tokens[self.at][:2]
        if kind == "string":
            self.at += 1
            text = text[1:]
            raw_template = self.tokens[self.at - 1][4][self.tokens[self.at - 1][2]] == "`"
            return None if raw_template and "${" in text else text[:MAX_STRING]
        if kind == "number":
            self.at += 1
            try:
                return int(text, 0)
            except ValueError:
                return None
        if text == "(":
            self.at += 1
            value = self.expression()
            return value if self.close(")") else None
        if text == "[":
            self.at += 1
            items = self.arguments("]")
            return items
        if kind == "name":
            return self.name()
        return None

    def name(self):
        text = self.peek()
        self.at += 1
        if text == "new":
            text = self.peek()
            self.at += 1
        while text in WINDOW_NAMES and self.peek() == ".":
            self.at += 1
            text = self.peek()
            self.at += 1
        if text == "location":
            return _Location(self.page)
        if text in ("URL", "documentURI", "baseURI") and self.peek() != "(":
            return self.page
        if self.peek() == "(":
            self.at += 1
            values = self.arguments(")")
            return _call(text, values or [])
        return self.names.get(text)

    def arguments(self, closer):
        values = []
        while self.at < len(self.tokens) and self.peek() != closer:
            before = self.at
            values.append(self.expression())
            if self.peek() == ",":
                self.at += 1
            elif self.peek() != closer:
                self.skip_to(closer)
                values.append(None)
                break
            if self.at == before:
                self.at += 1
        self.at += 1
        return values

    def skip_to(self, closer):
        depth = 0
        while self.at < len(self.tokens):
            text = self.peek()
            if depth == 0 and text == closer:
                return
            depth += {"(": 1, "[": 1, "{": 1, ")": -1, "]": -1, "}": -1}.get(text, 0)
            self.at += 1

    def close(self, closer):
        if self.peek() == closer:
            self.at += 1
            return True
        return False

    def postfix(self, value):
        while True:
            text = self.peek()
            if text == ".":
                member = text_at(self.tokens, self.at + 1)
                self.at += 2
                if self.peek() == "(":
                    self.at += 1
                    value = _method(value, member, self.arguments(")"))
                else:
                    value = _member(value, member)
            elif text == "[":
                self.at += 1
                key = self.expression()
                if not self.close("]"):
                    return None
                value = _member(value, key)
            else:
                return str(value) if isinstance(value, _Location) else value


class _Location:
    def __init__(self, url):
        self.url = url

    def __str__(self):
        return self.url

    def get(self, member):
        parts = urlsplit(self.url)
        origin = "%s://%s" % (parts.scheme, parts.netloc)
        return {
            "href": self.url, "protocol": parts.scheme + ":", "host": parts.netloc,
            "hostname": parts.hostname, "pathname": parts.path, "origin": origin,
            "search": "?" + parts.query if parts.query else "",
            "hash": "#" + parts.fragment if parts.fragment else "",
            "searchParams": _Query(parts.query),
        }.get(member)


class _Query:
    """new URLSearchParams(location.search)"""

    def __init__(self, text):
        self.values = parse_qs(text.lstrip("?#"), keep_blank_values=True, max_num_fields=200)


def _add(left, right):
    if isinstance(left, int) and isinstance(right, int):
        return left + right
    if isinstance(left, (str, int)) and isinstance(right, (str, int)):
        return (str(left) + str(right))[:MAX_STRING]
    return None


def _member(value, key):
    if isinstance(value, _Location):
        return value.get(key)
    if key == "length" and isinstance(value, (str, list)):
        return len(value)
    if isinstance(key, int) and isinstance(value, (str, list)) and 0 <= key < len(value):
        return value[key]
    return None


def _call(name, values):
    if not values or None in values:
        return None
    first = values[0]
    if name == "String":
        return str(first)
    if name in ("decodeURIComponent", "decodeURI", "unescape") and isinstance(first, str):
        return unquote(first)
    if name in ("encodeURIComponent", "encodeURI", "escape") and isinstance(first, str):
        return quote(first, safe="" if name == "encodeURIComponent" else ":/?#&=+,;@$!*'()")
    if name == "atob" and isinstance(first, str):
        try:
            return base64.b64decode(first + "=" * (-len(first) % 4)).decode("latin-1")
        except (binascii.Error, ValueError):
            return None
    if name == "URLSearchParams" and isinstance(first, str):
        try:
            return _Query(first)
        except ValueError:
            return None
    if name == "URL" and isinstance(first, str) and len(values) == 1:
        return _Location(first)
    if name in ("parseInt", "Number"):
        try:
            return int(first)
        except (TypeError, ValueError):
            return None
    return None


def _method(value, name, values):
    if isinstance(value, _Location):
        value = str(value) if name in ("toString", "valueOf") else None
        return value
    if values is None or None in values:
        return None
    if isinstance(value, _Query):
        found = value.values.get(values[0]) if values else None
        return found[0] if found and name == "get" else None
    try:
        if isinstance(value, str):
            return _string_method(value, name, values)
        if isinstance(value, list):
            if name == "reverse":
                return value[::-1]
            if name == "join":
                return (values[0] if values else ",").join(value)[:MAX_STRING]
            if name in ("pop", "shift") and value:
                return value[-1 if name == "pop" else 0]
            if name == "slice":
                return value[_slice(values)]
    except (TypeError, ValueError, IndexError):
        return None
    return None


def _slice(values):
    if not values or not all(isinstance(item, int) for item in values):
        raise TypeError
    return slice(values[0], values[1] if len(values) > 1 else None)


def _string_method(value, name, values):
    if name in ("toString", "valueOf"):
        return value
    if name == "trim":
        return value.strip()
    if name == "toLowerCase":
        return value.lower()
    if name == "split":
        return list(value) if values[0] == "" else value.split(values[0])
    if name == "concat":
        return (value + "".join(str(item) for item in values))[:MAX_STRING]
    if name == "replace":
        return value.replace(values[0], values[1], 1)[:MAX_STRING]
    if name == "charAt":
        return value[values[0]]
    if name == "indexOf":
        return value.find(values[0])
    if name == "slice":
        return value[_slice(values)]
    if name == "substring":
        low, high = max(0, values[0]), max(0, values[1]) if len(values) > 1 else len(value)
        return value[min(low, high):max(low, high)]
    if name == "substr":
        start = values[0] if values[0] >= 0 else max(0, len(value) + values[0])
        return value[start:start + values[1]] if len(values) > 1 else value[start:]
    return None
