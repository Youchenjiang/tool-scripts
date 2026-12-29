#!/usr/bin/env python3
"""
# @tool-id: link-tracer

Link Tracer: paste a suspicious link in a local page and get a readable report.
On Windows, double-click LinkTracer.bat. Standard library only, Python 3.9+.
"""

import argparse
import sys
import webbrowser
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

from server import LinkTracerServer  # noqa: E402


def main():
    for stream in (sys.stdout, sys.stderr):
        if hasattr(stream, "reconfigure"):
            stream.reconfigure(encoding="utf-8", errors="replace")
    parser = argparse.ArgumentParser(description="Trace a suspicious link in a local web page.")
    parser.add_argument("--port", type=int, default=0, help="fixed port (default: any free port)")
    parser.add_argument("--no-browser", action="store_true", help="do not open the page automatically")
    options = parser.parse_args()

    server = LinkTracerServer(options.port)
    address = "http://%s/" % server.address
    print("連結拆解工具已經打開。")
    print("畫面在瀏覽器裡：%s" % address)
    print("用完把這個視窗關掉就結束了。")
    if not options.no_browser:
        webbrowser.open(address)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()


if __name__ == "__main__":
    main()
