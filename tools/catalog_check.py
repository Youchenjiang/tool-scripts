#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Check tool naming and catch two tools doing the same conversion. Rules: docs/adr/0004."""

import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CATEGORIES = ("ai", "automation", "data", "media", "security", "text")
ENTRY_NAMES = ("main.py", "app.py", "run.py")
# Unfinished work that predates the rules; remove a line once the tool is tidied
EXEMPT = {"automation/ta-course-recorder", "automation/ncu-accounting-portal"}
# Same format under different spellings, so pdf2md, pdf-to-md and pdf-to-markdown all collide
FORMATS = {"md": "markdown", "pptx": "ppt", "htm": "html", "jpg": "image", "jpeg": "image", "png": "image", "img": "image"}
FORMAT = r"(pdf|md|markdown|txt|html?|mhtml|docx|pptx?|img|image|jpe?g|png|epub|csv|json)"
CONVERSION = re.compile(rf"(?<![a-z0-9]){FORMAT}(?:2|[-_]to[-_]){FORMAT}(?![a-z0-9])", re.IGNORECASE)
# Subcommands declared inside a tool: JS `case 'x2y':` and argparse `add_parser("x2y")`
NUMERAL = re.compile(r"[a-z]2[a-z]", re.IGNORECASE)
SUBCOMMAND = re.compile(r"""(?:case\s+|add_parser\(\s*)['"]([a-z0-9_-]+)['"]""")
# A file that calls another tool's code is a thin entry point, not a second implementation
DELEGATES = re.compile(r"""require\(\s*['"]\.\./\.\./""")
SKIP_DIRS = {"node_modules", "__pycache__", ".conda", ".venv", "dist", "output", "test", "tests"}


def labels_in(name, path):
    """A tool's folder name, script names and subcommands."""
    labels = [name]
    for root, dirs, files in os.walk(path):
        dirs[:] = [d for d in dirs if d not in SKIP_DIRS]
        for filename in files:
            stem, ext = os.path.splitext(filename)
            if ext not in (".py", ".js", ".mjs", ".ps1") or stem.startswith("test_"):
                continue
            with open(os.path.join(root, filename), encoding="utf-8", errors="ignore") as handle:
                source = handle.read()
            if DELEGATES.search(source):
                continue
            labels.append(stem)
            labels += SUBCOMMAND.findall(source)
    return labels


def conversions_in(labels):
    found = set()
    for label in labels:
        for source, target in CONVERSION.findall(label):
            found.add(tuple(FORMATS.get(x.lower(), x.lower()) for x in (source, target)))
    return found


def tool_dirs():
    for category in CATEGORIES:
        base = os.path.join(ROOT, category)
        for name in sorted(os.listdir(base)) if os.path.isdir(base) else []:
            if os.path.isdir(os.path.join(base, name)):
                yield f"{category}/{name}", name, os.path.join(base, name)


def check():
    problems, names, conversions = [], {}, {}
    for rel, name, path in tool_dirs():
        if rel in EXEMPT:
            continue
        if not re.fullmatch(r"[a-z0-9]+(-[a-z0-9]+)*", name):
            problems.append(f"{rel}: folder name must be lower-case words joined by '-'")
        if name in names:
            problems.append(f"{rel}: same tool name as {names[name]}")
        names[name] = rel
        labels = labels_in(name, path)
        for label in sorted(set(labels)):
            if any(NUMERAL.search(m.group(0)) for m in CONVERSION.finditer(label)):
                problems.append(f"{rel}: '{label}' must spell the conversion with -to-, not 2")
        for key in sorted(conversions_in(labels)):
            if key in conversions:
                problems.append(f"{rel}: {key[0]} to {key[1]} already exists in {conversions[key]}")
            conversions[key] = rel
        scripts = [f for f in os.listdir(path) if f.endswith(".py")]
        expected = name.replace("-", "_") + ".py"
        installer = os.path.isfile(os.path.join(path, "install.ps1"))
        # Only Python-only tools: mixed Node/PowerShell tools have their own entry points
        mixed = any(f.endswith((".ps1", ".js", ".mjs", ".sh")) for f in os.listdir(path)) or os.path.isdir(os.path.join(path, "src"))
        if scripts and not installer and not mixed and expected not in scripts and not set(scripts) & set(ENTRY_NAMES):
            problems.append(f"{rel}: the main Python script must be {expected}")
    return problems


if __name__ == "__main__":
    found = check()
    print("\n".join(found) if found else "catalog check passed")
    sys.exit(1 if found else 0)
