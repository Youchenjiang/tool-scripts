# -*- coding: utf-8 -*-
"""
# @tool-id: openai-chat-cli
# @use-py: cli_utils, llm_utils, tui
OpenAI Chat CLI - 快速互動腳本
"""

import os
import sys

# region CommonPyLoader
_COMMON_LIB = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", "common", "lib"))
if os.path.isdir(_COMMON_LIB) and _COMMON_LIB not in sys.path:
    sys.path.insert(0, _COMMON_LIB)
from py.cli_utils import ensure_utf8_stdio, require_package
from py.llm_utils import load_env_file, create_openai_client, chat_completion_with_retry
from py.tui import tui_banner, tui_err, tui_info, tui_prompt
# endregion CommonPyLoader

ensure_utf8_stdio()
require_package("openai")
load_env_file()

API_KEY = os.getenv("OPENAI_API_KEY")
if not API_KEY:
    API_KEY = tui_prompt("請輸入 OpenAI API 金鑰")
    if not API_KEY:
        tui_err("未提供 API 金鑰，程式結束。")
        sys.exit(1)

BASE_URL = os.getenv("OPENAI_BASE_URL", "https://api.chatanywhere.tech/v1")
MODEL = os.getenv("OPENAI_MODEL", "gpt-4o-mini")

SYSTEM_PROMPT = (
    "你是 Execute Copilot，使用繁體中文回覆。"
    "流程：重述目標 → 列 1-3 個行動 → 提醒風險。"
)

client = create_openai_client(api_key=API_KEY, base_url=BASE_URL)

tui_banner("OpenAI Chat CLI", width=48)
tui_info("輸入 exit/quit 可離開\n")

while True:
    try:
        question = input("你: ").strip()
    except KeyboardInterrupt:
        print("\n\n已中斷，再見!")
        break

    if not question:
        continue
    if question.lower() in {"exit", "quit", "離開", "退出"}:
        print("再見!")
        break

    try:
        reply = chat_completion_with_retry(
            client,
            model=MODEL,
            messages=[
                {"role": "system", "content": SYSTEM_PROMPT},
                {"role": "user", "content": question + " 以繁體中文回答"},
            ],
            retries=2,
        ).strip()
    except Exception as exc:
        print(f"\n錯誤：{exc}\n")
        continue

    print(f"\nAI: {reply}\n")
