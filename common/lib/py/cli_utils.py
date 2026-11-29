"""CLI encoding, dependency guard, and status logging helpers."""

import importlib
import sys
from typing import Optional


def ensure_utf8_stdio() -> None:
    """Ensure stdout/stderr use UTF-8 on Windows consoles."""
    for stream in (sys.stdout, sys.stderr):
        if hasattr(stream, "reconfigure"):
            try:
                stream.reconfigure(encoding="utf-8")
            except Exception:
                pass


def require_package(module_name: str, pip_name: Optional[str] = None):
    """Import a third-party module or exit with a clear install hint."""
    try:
        return importlib.import_module(module_name)
    except ImportError:
        pkg = pip_name or module_name
        print(f"[Error] Missing dependency '{module_name}'. Install via: pip install {pkg}", file=sys.stderr)
        sys.exit(1)
