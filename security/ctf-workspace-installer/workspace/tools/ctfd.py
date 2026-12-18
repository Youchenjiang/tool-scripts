#!/usr/bin/env python3
"""CTFd 平台轉接器 —— AIS3 EOF 2027 初賽：預設停用（規則：不對平台做自動化存取；flag 只由隊長提交）。
僅在 ctf.env 設 ALLOW_PLATFORM_API=1（需隊長同意）時才能 sync / list。本程式不提供 submit。
  tools/ctfd.py sync            下載新題目與附件，印出 JSON 清單
  tools/ctfd.py list            只列清單
設定讀自專案根目錄的 ctf.env（CTF_URL、CTF_TOKEN、ALLOW_PLATFORM_API）。"""
import json, os, re, sys
from pathlib import Path
from urllib.parse import urljoin, urlparse
import requests

ROOT = Path(__file__).resolve().parent.parent
CATS = ["web", "pwn", "reverse", "crypto", "forensics", "misc"]
KEYS = {"web": ["web"], "pwn": ["pwn", "binary", "exploit"], "reverse": ["rev"],
        "crypto": ["crypto", "密碼"], "forensics": ["foren", "stego", "鑑識", "隱寫", "network", "pcap"]}

def cfg():
    c = {}
    for line in (ROOT / "ctf.env").read_text(encoding="utf-8").splitlines():
        line = line.strip()
        if line and not line.startswith("#") and "=" in line:
            k, v = line.split("=", 1); c[k.strip()] = v.strip()
    if c.get("ALLOW_PLATFORM_API") != "1":
        sys.exit("平台 API 已停用（本場規則：不對平台做自動化存取）。請由選手自己貼題目給 Agent，或放進 inbox/。")
    if not c.get("CTF_URL") or not c.get("CTF_TOKEN"):
        sys.exit("ctf.env 未設定 CTF_URL / CTF_TOKEN — 請改用 inbox/ 收件匣模式")
    return c

def session(c):
    s = requests.Session()
    s.headers.update({"Authorization": f"Token {c['CTF_TOKEN']}", "Content-Type": "application/json"})
    return s

def api(s, c, path, **kw):
    r = s.request(kw.pop("method", "GET"), urljoin(c["CTF_URL"].rstrip("/") + "/", "api/v1/" + path), timeout=20, **kw)
    try:
        j = r.json()
    except ValueError:
        sys.exit(f"平台回應不是 JSON（HTTP {r.status_code}）— 可能不是 CTFd 或 token 無效")
    if not j.get("success"):
        sys.exit(f"API 失敗（HTTP {r.status_code}）：{json.dumps(j, ensure_ascii=False)[:300]}")
    return j["data"]

def slug(name):
    return re.sub(r"[^\w\-]+", "_", name, flags=re.UNICODE).strip("_")[:60] or "chal"

def folder(category):
    cl = (category or "").lower()
    for cat, keys in KEYS.items():
        if any(k in cl for k in keys):
            return cat
    return "misc"

def listing(s, c):
    out = []
    for ch in api(s, c, "challenges"):
        out.append({"id": ch["id"], "name": ch["name"], "category": ch.get("category"),
                    "points": ch.get("value"), "solves": ch.get("solves"),
                    "solved_by_me": ch.get("solved_by_me"), "dir": f"{folder(ch.get('category'))}/{slug(ch['name'])}"})
    return out

def sync(s, c):
    items = listing(s, c)
    for it in items:
        d = ROOT / it["dir"]
        it["new"] = not (d / "challenge.md").exists()
        if not it["new"]:
            continue
        d.mkdir(parents=True, exist_ok=True)
        det = api(s, c, f"challenges/{it['id']}")
        files = []
        for f in det.get("files") or []:
            name = os.path.basename(urlparse(f).path) or "file"
            r = s.get(urljoin(c["CTF_URL"].rstrip("/") + "/", f.lstrip("/")), timeout=120)
            if r.ok:
                (d / name).write_bytes(r.content); files.append(name)
        (d / "challenge.md").write_text(
            f"# {det['name']}\n\n- 平台 ID：{det['id']}\n- 類別：{det.get('category')}\n- 分數：{det.get('value')}\n"
            f"- 連線：{det.get('connection_info') or ''}\n- 附件：{', '.join(files)}\n\n## 敘述\n\n{det.get('description') or ''}\n",
            encoding="utf-8")
        it["files"] = files
    print(json.dumps(items, ensure_ascii=False, indent=1))

if __name__ == "__main__":
    a = sys.argv[1:]
    if not a or a[0] not in ("sync", "list"):
        sys.exit(__doc__)
    c = cfg(); s = session(c)
    if a[0] == "sync": sync(s, c)
    else: print(json.dumps(listing(s, c), ensure_ascii=False, indent=1))
