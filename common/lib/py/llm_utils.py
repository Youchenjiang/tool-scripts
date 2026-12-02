"""Shared .env loading, OpenAI-compatible client initialization, and retry helpers."""

import os
import sys
import time
from typing import Any, Dict, List, Optional


def load_env_file(env_path: Optional[str] = None) -> None:
    """Load .env via python-dotenv if available, or lightweight fallback parser."""
    try:
        from dotenv import load_dotenv  # type: ignore

        load_dotenv(dotenv_path=env_path) if env_path else load_dotenv()
        return
    except ImportError:
        pass

    target = env_path or ".env"
    if not os.path.isfile(target):
        return
    with open(target, "r", encoding="utf-8", errors="ignore") as f:
        for line in f:
            line = line.strip()
            if not line or line.startswith("#") or "=" not in line:
                continue
            k, v = line.split("=", 1)
            os.environ.setdefault(k.strip(), v.strip().strip('"').strip("'"))


def create_openai_client(
    api_key: Optional[str] = None,
    base_url: Optional[str] = None,
    env_var: str = "OPENAI_API_KEY",
) -> Any:
    """Initialize an OpenAI client after ensuring .env is loaded and API key exists."""
    load_env_file()
    key = api_key or os.environ.get(env_var)
    if not key:
        print(f"[Error] Missing {env_var} in environment or .env file.", file=sys.stderr)
        sys.exit(1)

    from openai import OpenAI

    kwargs: Dict[str, Any] = {"api_key": key}
    resolved_base = base_url or os.environ.get("OPENAI_BASE_URL")
    if resolved_base:
        kwargs["base_url"] = resolved_base
    return OpenAI(**kwargs)


def chat_completion_with_retry(
    client: Any,
    model: str,
    messages: List[Dict[str, str]],
    retries: int = 3,
    **kwargs: Any,
) -> str:
    """Call chat.completions.create with simple exponential backoff retry."""
    last_err: Optional[Exception] = None
    for attempt in range(retries + 1):
        try:
            resp = client.chat.completions.create(model=model, messages=messages, **kwargs)
            return resp.choices[0].message.content or ""
        except Exception as exc:
            last_err = exc
            if attempt < retries:
                time.sleep(1.0 * (attempt + 1))
    raise last_err  # type: ignore[misc]
