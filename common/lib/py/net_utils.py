"""Shared HTTP session, retry, and resilient file download helpers."""

import os
import time
import urllib.request
from typing import Any, Dict, Optional

DEFAULT_USER_AGENT = (
    "Mozilla/5.0 (Windows NT 10.0; Win64; x64) "
    "AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"
)


def urllib_fetch_text(
    url: str,
    timeout: float = 15.0,
    retries: int = 3,
    user_agent: str = DEFAULT_USER_AGENT,
    encoding: str = "utf-8",
) -> str:
    """Zero-dependency urllib GET helper with exponential backoff retry."""
    last_err: Optional[Exception] = None
    for attempt in range(retries + 1):
        try:
            req = urllib.request.Request(url, headers={"User-Agent": user_agent})
            with urllib.request.urlopen(req, timeout=timeout) as resp:
                return resp.read().decode(encoding, errors="replace")
        except Exception as exc:
            last_err = exc
            if attempt < retries:
                time.sleep(0.5 * (attempt + 1))
    raise last_err  # type: ignore[misc]


def create_retry_session(
    retries: int = 3,
    backoff_factor: float = 0.5,
    user_agent: str = DEFAULT_USER_AGENT,
    extra_headers: Optional[Dict[str, str]] = None,
) -> Any:
    """Create a requests.Session configured with HTTPAdapter retry strategy."""
    import requests
    from requests.adapters import HTTPAdapter
    from urllib3.util.retry import Retry

    session = requests.Session()
    retry = Retry(
        total=retries,
        read=retries,
        connect=retries,
        backoff_factor=backoff_factor,
        status_forcelist=(429, 500, 502, 503, 504),
        allowed_methods=frozenset(["HEAD", "GET", "OPTIONS"]),
    )
    adapter = HTTPAdapter(max_retries=retry)
    session.mount("http://", adapter)
    session.mount("https://", adapter)
    session.headers.update({"User-Agent": user_agent})
    if extra_headers:
        session.headers.update(extra_headers)
    return session


def fetch_with_retry(
    url: str,
    timeout: float = 10.0,
    retries: int = 3,
    session: Optional[Any] = None,
    **kwargs: Any,
) -> Any:
    """Perform a GET request with exponential backoff retry."""
    import requests

    client = session or requests
    last_err: Optional[Exception] = None
    for attempt in range(retries + 1):
        try:
            resp = client.get(url, timeout=timeout, **kwargs)
            resp.raise_for_status()
            return resp
        except Exception as exc:
            last_err = exc
            if attempt < retries:
                time.sleep(0.5 * (attempt + 1))
    raise last_err  # type: ignore[misc]


def download_file(
    url: str,
    dest_path: str,
    timeout: float = 30.0,
    retries: int = 3,
    chunk_size: int = 65536,
) -> str:
    """Stream-download a URL to dest_path with retry and parent directory creation."""
    parent = os.path.dirname(os.path.abspath(dest_path))
    if parent:
        os.makedirs(parent, exist_ok=True)
    session = create_retry_session(retries=retries)
    resp = session.get(url, timeout=timeout, stream=True)
    resp.raise_for_status()
    with open(dest_path, "wb") as f:
        for chunk in resp.iter_content(chunk_size=chunk_size):
            if chunk:
                f.write(chunk)
    return dest_path
