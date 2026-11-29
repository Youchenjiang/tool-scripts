"""Unified file collection and natural sorting helpers."""

import os
import re
from typing import Iterable, List, Tuple


def _natural_key(text: str):
    return [int(part) if part.isdigit() else part.lower() for part in re.split(r"(\d+)", text)]


def collect_files(
    input_paths: Iterable[str],
    extensions: Tuple[str, ...],
    natural_sort: bool = True,
) -> List[str]:
    """Collect files matching extensions from files or directories."""
    exts = tuple(e.lower() for e in extensions)
    results: List[str] = []

    for path in input_paths:
        if os.path.isfile(path):
            if path.lower().endswith(exts):
                results.append(path)
        elif os.path.isdir(path):
            entries = [
                os.path.join(path, name)
                for name in os.listdir(path)
                if name.lower().endswith(exts) and os.path.isfile(os.path.join(path, name))
            ]
            if natural_sort:
                entries.sort(key=lambda p: _natural_key(os.path.basename(p)))
            else:
                entries.sort()
            results.extend(entries)

    return results
