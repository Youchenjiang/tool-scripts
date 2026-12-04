"""Zero-dependency terminal UI helpers aligned with common/lib/ps/Tui.ps1."""

import os
import sys
from typing import Callable, Dict, List, Optional


def _supports_ansi() -> bool:
    if os.environ.get("NO_COLOR"):
        return False
    if not hasattr(sys.stdout, "isatty") or not sys.stdout.isatty():
        return False
    if os.name == "nt":
        try:
            import ctypes
            kernel32 = ctypes.windll.kernel32
            handle = kernel32.GetStdHandle(-11)
            mode = ctypes.c_uint32()
            if kernel32.GetConsoleMode(handle, ctypes.byref(mode)):
                kernel32.SetConsoleMode(handle, mode.value | 0x0004)
                return True
        except Exception:
            return False
    return True


_ANSI = _supports_ansi()
_C = {
    "cyan": "\033[36m" if _ANSI else "",
    "green": "\033[32m" if _ANSI else "",
    "yellow": "\033[33m" if _ANSI else "",
    "red": "\033[31m" if _ANSI else "",
    "gray": "\033[90m" if _ANSI else "",
    "white": "\033[97m" if _ANSI else "",
    "reset": "\033[0m" if _ANSI else "",
}


def _cprint(text: str, color: str = "white") -> None:
    prefix = _C.get(color, "")
    suffix = _C["reset"] if prefix else ""
    print(f"{prefix}{text}{suffix}")


def tui_banner(title: str, width: int = 64) -> None:
    """Render a centered Cyan header banner."""
    bar = "=" * width
    pad_left = max(0, (width - len(title)) // 2)
    centered = (" " * pad_left) + title
    _cprint(bar, "cyan")
    _cprint(centered, "cyan")
    _cprint(bar, "cyan")


def tui_step(message: str) -> None:
    _cprint(f"  -> {message}", "cyan")


def tui_info(message: str) -> None:
    _cprint(f"  [+] {message}", "green")


def tui_warn(message: str) -> None:
    _cprint(f"  [!] {message}", "yellow")


def tui_err(message: str) -> None:
    _cprint(f"  [X] {message}", "red")


def tui_dashboard(section_title: str, items: List[Dict[str, str]]) -> None:
    """Render a structured key-value status dashboard."""
    _cprint(f"【 {section_title} 】", "white")
    for item in items:
        label = str(item.get("label", "")).ljust(12)
        value = item.get("value", "")
        color = item.get("color", "gray")
        _cprint(f"  - {label}: {value}", color)
    _cprint("-" * 64, "gray")


def tui_confirm(prompt: str, default: bool = True) -> bool:
    """Prompt the user for Yes/No confirmation."""
    hint = "Y/n" if default else "y/N"
    try:
        ans = input(f"{prompt} [{hint}]: ").strip().lower()
    except (EOFError, KeyboardInterrupt):
        print()
        return False
    if not ans:
        return default
    return ans.startswith("y")


def tui_prompt(prompt: str, default: str = "", trim_quotes: bool = False) -> str:
    """Prompt the user for text input with optional default value."""
    label = f"{prompt} [預設: {default}]: " if default else f"{prompt}: "
    try:
        ans = input(label).strip()
    except (EOFError, KeyboardInterrupt):
        print()
        return default
    if not ans:
        return default
    if trim_quotes:
        ans = ans.strip('"').strip("'")
    return ans


def tui_menu(
    title: str,
    options: List[Dict[str, object]],
    get_status_items: Optional[Callable[[], List[Dict[str, str]]]] = None,
) -> None:
    """Run an interactive TUI menu loop."""
    while True:
        tui_banner(title)
        if get_status_items:
            items = get_status_items()
            if items:
                tui_dashboard("當前設定與環境狀態", items)

        keys = []
        for opt in options:
            key = str(opt.get("key", ""))
            label = str(opt.get("label", ""))
            color = str(opt.get("color", "white"))
            _cprint(f"  [{key}] {label}", color)
            keys.append(key)
        _cprint("  [0] 離開", "gray")
        _cprint("=" * 64, "cyan")

        hint = f"{keys[0]}-{keys[-1]}, 0" if keys else "0"
        choice = tui_prompt(f"請輸入選項號碼 [{hint}]")
        if choice == "0":
            return
        matched = next((o for o in options if str(o.get("key")) == choice), None)
        if matched and callable(matched.get("action")):
            matched["action"]()
            print()
        else:
            tui_err("無效選項，請重新輸入。")
