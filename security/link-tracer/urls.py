"""URL clean-up and domain helpers. Nothing here touches the network."""

import ipaddress
import re
from urllib.parse import quote, urljoin, urlsplit, urlunsplit

MAX_URL_LENGTH = 8192

# Services that host pages for anyone. The page is bad, not the whole service,
# so these are reported to the operator instead of being put on a block list.
SHARED_HOSTS = (
    "storage.googleapis.com", "storage.cloud.google.com", "firebasestorage.googleapis.com",
    "sites.google.com", "docs.google.com", "drive.google.com", "script.google.com",
    "forms.gle", "goo.gl", "amazonaws.com", "cloudfront.net", "blob.core.windows.net",
    "web.core.windows.net", "azurewebsites.net", "web.app", "firebaseapp.com", "pages.dev",
    "workers.dev", "r2.dev", "github.io", "githubusercontent.com", "gitlab.io", "netlify.app",
    "vercel.app", "herokuapp.com", "onrender.com", "blogspot.com", "wordpress.com",
    "weebly.com", "wixsite.com", "notion.site", "dropbox.com", "dropboxusercontent.com",
    "sharepoint.com", "bit.ly", "tinyurl.com", "t.co", "is.gd", "cutt.ly", "rebrand.ly",
    "reurl.cc", "lihi.cc", "lihi1.com", "ppt.cc", "pse.is", "s.id", "linktr.ee",
    "t.me", "line.me", "youtube.com", "facebook.com", "google.com",
)

# Second-level labels that act as a suffix, such as com.tw. A short list on
# purpose: the full Public Suffix List would be a dependency.
_SUFFIX_LABELS = {"com", "net", "org", "edu", "gov", "idv", "co", "ac", "or", "ne", "go", "game", "club", "ebiz"}


class BadUrl(ValueError):
    """The text is not an http(s) address this tool can follow."""


def clean_input(text):
    """Take what someone pasted and return one http(s) address.

    Accepts surrounding text and the usual "defanged" spellings
    (hxxp, [.], (.)), because suspicious links are often shared that way.
    """
    text = (text or "").strip()
    text = re.sub(r"\[\.\]|\(\.\)|\[dot\]", ".", text, flags=re.I)
    text = text.replace("[:]", ":").replace("[/]", "/")
    text = re.sub(r"\bh(?:xx|\*\*|tt)p(s?)(?=:)", r"http\1", text, flags=re.I)
    match = re.search(r"https?://[^\s<>\"'「」『』（）【】，。]+", text, flags=re.I)
    if match:
        url = match.group(0)
    else:
        first = text.split()[0].strip("<>\"'") if text else ""
        if not re.match(r"^[\w-]+(\.[\w-]+)+(:\d+)?([/?#]|$)", first):
            raise BadUrl("找不到網址。請貼上以 http:// 或 https:// 開頭的完整網址。")
        url = "http://" + first
    return normalise(url)


def normalise(url, base=None):
    """Resolve and tidy an address the way a browser would before requesting it."""
    url = re.sub(r"[\t\r\n]", "", url or "").strip()
    if base:
        url = urljoin(base, url)
    if len(url) > MAX_URL_LENGTH:
        raise BadUrl("網址太長了（超過 %d 字元）。" % MAX_URL_LENGTH)
    scheme = url.split(":", 1)[0].lower() if ":" in url else ""
    if scheme not in ("http", "https"):
        raise BadUrl("不是 http 或 https 網址。")
    head, hash_mark, fragment = url.partition("#")
    head = head.replace("\\", "/")
    try:
        parts = urlsplit(head)
        host = parts.hostname
        port = parts.port
    except ValueError as exc:
        raise BadUrl("網址格式不正確。") from exc
    if not host:
        raise BadUrl("網址裡沒有主機名稱。")
    host = _ascii_host(host)
    netloc = "[%s]" % host if ":" in host else host
    if port and port != (443 if scheme == "https" else 80):
        netloc += ":%d" % port
    path = quote(parts.path or "/", safe="%/:=&?~+!$,;'@()*[]|^`{}")
    query = quote(parts.query, safe="%/:=&?~+!$,;'@()*[]|^`{}")
    return urlunsplit((scheme, netloc, path, query, "")) + hash_mark + quote(fragment, safe="%/:=&?~+!$,;'@()*[]|^`{}#")


def _ascii_host(host):
    host = host.rstrip(".").lower()
    if not host:
        raise BadUrl("網址裡沒有主機名稱。")
    if ":" in host:
        return host
    try:
        host = host.encode("idna").decode("ascii")
    except UnicodeError as exc:
        raise BadUrl("主機名稱格式不正確。") from exc
    if not re.match(r"^[a-z0-9_.-]+$", host):
        raise BadUrl("主機名稱含有不允許的字元。")
    return host


def host_of(url):
    return (urlsplit(url).hostname or "").lower()


def is_ip(host):
    try:
        ipaddress.ip_address(host)
        return True
    except ValueError:
        return False


def shared_host(host):
    """Return the well-known hosting service a host belongs to, or None."""
    for known in SHARED_HOSTS:
        if host == known or host.endswith("." + known):
            return known
    return None


def base_domain(host):
    """Best-effort registrable domain (example.com, example.com.tw)."""
    if is_ip(host):
        return host
    labels = host.split(".")
    keep = 2
    if len(labels) >= 3 and len(labels[-1]) == 2 and labels[-2] in _SUFFIX_LABELS:
        keep = 3
    return ".".join(labels[-keep:])
