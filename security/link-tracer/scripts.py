"""Read where a page's JavaScript would go, without running it.

It reads string expressions (see js_values.py) such as
  'http://a.example/' + window.location.href.split('#')[1]
Anything it does not understand evaluates to None, and the caller reports the
page as "needs a script" instead of guessing.
"""

from dataclasses import dataclass

from js_values import WINDOW_NAMES, Reader, text_at, tokenize

_BLOCK_WORDS = ("if", "for", "while", "switch", "with", "catch")
_LOAD_EVENTS = ("load", "DOMContentLoaded", "pageshow", "readystatechange")


@dataclass
class Jump:
    """One statement that would move the browser somewhere else."""

    target: str  # address, or None when it could not be worked out
    when: str  # "auto", "condition" or "event"
    code: str
    trigger: str = ""


@dataclass
class ScriptFacts:
    jumps: list
    strings: dict  # variable name -> text value


def read_script(source, page_url, known=None):
    """Return the jumps and the named strings found in one script.

    `known` holds strings that other scripts on the same page defined.
    """
    tokens = tokenize(source)
    scopes = _scopes(tokens)
    names = _assignments(tokens, page_url, known)
    lookup = {**(known or {}), **names}
    jumps = []
    index = 0
    while index < len(tokens):
        start, value_at, closing = _jump_at(tokens, index)
        if value_at is None:
            index += 1
            continue
        reader = Reader(tokens, value_at, lookup, page_url)
        value = reader.expression()
        follower = tokens[reader.at][1] if reader.at < len(tokens) else ";"
        complete = follower == ")" if closing else follower in (";", "}", ")", ",") or _new_line(tokens, reader.at)
        target = value if isinstance(value, str) and value and complete else None
        when, trigger = _timing(tokens, scopes, start)
        end = min(max(reader.at, value_at + 1) + (1 if closing else 0), len(tokens))
        code = source[tokens[start][2]:tokens[end - 1][3]][:300]
        jumps.append(Jump(target, when, code, trigger))
        index = max(reader.at, value_at + 1)
    for text in _timer_strings(tokens):
        if text != source:
            jumps += read_script(text, page_url, lookup).jumps
    return ScriptFacts(jumps, {key: val for key, val in names.items() if isinstance(val, str)})


def _new_line(tokens, at):
    if at >= len(tokens):
        return True
    return at > 0 and "\n" in tokens[at][4][tokens[at - 1][3]:tokens[at][2]]


def _jump_at(tokens, index):
    """Match location=..., x.location.href=..., location.replace(...) at index.

    Returns (first token, first token of the value, is a call).
    """
    miss = (index, None, False)
    kind, text = tokens[index][:2]
    if kind != "name":
        return miss
    before = tokens[index - 1][1] if index else ""
    if before in (".", "var", "let", "const", "function"):
        return miss
    at = index
    while text in WINDOW_NAMES and text_at(tokens, at + 1) == ".":
        at += 2
        text = text_at(tokens, at)
    if text == "open" and at > index and text_at(tokens, at + 1) == "(":
        return index, at + 2, True
    if text != "location":
        return miss
    following = text_at(tokens, at + 1)
    if following == "=":
        return index, at + 2, False
    if following != ".":
        return miss
    member, after = text_at(tokens, at + 2), at + 3
    if member == "href" and text_at(tokens, after) == "=":
        return index, after + 1, False
    if member in ("replace", "assign") and text_at(tokens, after) == "(":
        return index, after + 1, True
    return miss


def _assignments(tokens, page_url, known):
    """Collect name = <string expression> pairs, in source order."""
    names = {}
    lookup = dict(known or {})
    for index in range(len(tokens) - 2):
        kind, name = tokens[index][:2]
        if kind != "name" or tokens[index + 1][1] != "=" or name in ("location", "href"):
            continue
        if text_at(tokens, index - 1) == ".":
            continue
        reader = Reader(tokens, index + 2, lookup, page_url)
        value = reader.expression()
        follower = text_at(tokens, reader.at) or ";"
        if value is not None and (follower in (";", ",", "}", ")") or _new_line(tokens, reader.at)):
            # Two different values mean the page decides at run time.
            names[name] = value if names.get(name, value) == value else None
            lookup[name] = names[name]
    return names


def _timer_strings(tokens):
    for index in range(len(tokens) - 2):
        if tokens[index][1] in ("setTimeout", "setInterval", "eval") and tokens[index + 1][1] == "(":
            if tokens[index + 2][0] == "string":
                yield tokens[index + 2][1][1:]


# --- when does a statement run -------------------------------------------------


@dataclass
class _Scope:
    start: int
    end: int
    kind: str  # "function" or "condition"
    name: str
    auto: bool


def _scopes(tokens):
    """Pair up braces and note which ones are functions or conditions."""
    match = {}
    stack = []
    pairs = {")": "(", "]": "[", "}": "{"}
    for index, token in enumerate(tokens):
        if token[1] in ("(", "[", "{"):
            stack.append(index)
        elif token[1] in pairs and stack and tokens[stack[-1]][1] == pairs[token[1]]:
            opener = stack.pop()
            match[opener] = index
            match[index] = opener
    scopes = []
    for index, token in enumerate(tokens):
        if token[1] != "{":
            continue
        scope = _scope_at(tokens, match, index)
        if scope:
            scopes.append(scope)
    _mark_called(tokens, scopes)
    return scopes


def _scope_at(tokens, match, brace):
    end = match.get(brace, len(tokens))
    before = text_at(tokens, brace - 1)
    if before in ("else", "try", "do"):
        return _Scope(brace, end, "condition", "", True) if before == "else" else None
    if before == "=>":
        head = brace - 2
        if text_at(tokens, head) == ")":
            head = match.get(head, head)
    elif before == ")":
        head = match.get(brace - 1)
        if head is None:
            return None
        head -= 1
        if text_at(tokens, head) in _BLOCK_WORDS:
            return _Scope(brace, end, "condition", "", True)
        name = ""
        if text_at(tokens, head) != "function":
            name = text_at(tokens, head)
            head -= 1
        if text_at(tokens, head) != "function":
            return _Scope(brace, end, "function", name, False)  # method shorthand
        if name:
            called = text_at(tokens, end + 1) == "(" and text_at(tokens, head - 1) in ("(", "!", "+", "void")
            return _Scope(brace, end, "function", name, called or _auto_argument(tokens, head))
    else:
        return None
    if text_at(tokens, head - 1) == "async":
        head -= 1
    return _Scope(brace, end, "function", *_anonymous(tokens, head, end))


def _anonymous(tokens, head, end):
    """Name and timing of an unnamed function that starts at token `head`."""
    after = text_at(tokens, end + 1)
    if after == "(" or (after == ")" and text_at(tokens, end + 2) == "("):
        return "", True
    if text_at(tokens, head - 1) == "=":
        name = text_at(tokens, head - 2)
        return name, name == "onload"
    return "", _auto_argument(tokens, head)


def _auto_argument(tokens, head):
    """setTimeout(<here>, ...), addEventListener('load', <here>), $(<here>)."""
    before = text_at(tokens, head - 1)
    if before == "(":
        return text_at(tokens, head - 2) in ("setTimeout", "requestAnimationFrame", "$", "jQuery", "ready")
    if before == "," and text_at(tokens, head - 3) == "(":
        event = text_at(tokens, head - 2).lstrip("\0")
        return text_at(tokens, head - 4) == "addEventListener" and event in _LOAD_EVENTS
    return False


def _mark_called(tokens, scopes):
    """A named function counts as automatic once automatic code calls it."""
    named = {scope.name: scope for scope in scopes if scope.kind == "function" and scope.name}
    for _ in range(4):
        changed = False
        for index, token in enumerate(tokens):
            scope = named.get(token[1]) if token[0] == "name" else None
            if scope is None or scope.auto or text_at(tokens, index - 1) in ("function", "."):
                continue
            called = text_at(tokens, index + 1) == "("
            handed = _auto_argument(tokens, index) or (
                text_at(tokens, index - 1) == "=" and text_at(tokens, index - 2) == "onload"
            )
            if (called or handed) and _timing(tokens, scopes, index)[0] != "event":
                scope.auto = changed = True
        if not changed:
            return


def _timing(tokens, scopes, index):
    when, trigger = "auto", ""
    for scope in scopes:
        if scope.start < index < scope.end:
            if scope.kind == "function" and not scope.auto:
                return "event", scope.name
            if scope.kind == "condition":
                when = "condition"
    # Bodies without braces: if (x) location=..., () => location=...
    before = text_at(tokens, index - 1)
    if before == "=>":
        head = index - 2
        if text_at(tokens, head) == ")":
            depth = 0
            while head > 0:
                depth += {")": 1, "(": -1}.get(text_at(tokens, head), 0)
                if depth == 0:
                    break
                head -= 1
        if not _auto_argument(tokens, head):
            name = text_at(tokens, head - 2) if text_at(tokens, head - 1) == "=" else ""
            if name != "onload":
                return "event", name
    elif before in (")", "else", "?", ":", "&&", "||"):
        when = "condition"
    return when, trigger
