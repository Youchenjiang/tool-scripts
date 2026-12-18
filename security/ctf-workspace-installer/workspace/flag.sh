#!/bin/bash
# 用法: ./flag.sh <題名> '<flag>'    只記錄，不提交。
cd "$(dirname "$(readlink -f "$0")")"
[ -z "$2" ] && { echo "用法: $0 <題名> '<flag>'"; exit 1; }
mkdir -p loot
[ -e loot/flags.md ] || printf '| 時間 | 題目 | flag | 狀態 |\n|---|---|---|---|\n' > loot/flags.md
printf '| %s | %s | `%s` | 個人紀錄 |\n' "$(date '+%m-%d %H:%M:%S')" "$1" "$2" >> loot/flags.md
tail -1 loot/flags.md
echo ">> 記下來了。接下來：自己去平台手動送出這個 flag；也歡迎在隊伍頻道說一聲（第一題大家一起歡呼）；有空補 notes.md，想交 write-up 材料就 ./pack.sh"
