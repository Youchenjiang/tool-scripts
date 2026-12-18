#!/bin/bash
# 用法: ./new.sh <web|pwn|reverse|crypto|forensics|misc> <題名>      （也可在任何地方執行 ctf-new）
# 建立：<類別>/<題名>/（original/ 放原始附件、notes.md、解題腳本範本）與 writeups/<類別>_<題名>.md。已存在的檔案不會被覆蓋。
set -e
cd "$(dirname "$(readlink -f "$0")")"
cat="$1"; raw="$2"
[ -z "$raw" ] && { echo "用法: $0 <類別> <題名>   類別: web pwn reverse crypto forensics misc"; exit 1; }
[ -d "$cat" ] || { echo "沒有這個類別: $cat（可用: web pwn reverse crypto forensics misc）"; exit 1; }
name=$(printf '%s' "$raw" | sed 's/[^A-Za-z0-9._-]\+/_/g; s/^_\+//; s/_\+$//')
[ -n "$name" ] || { echo "題名只有特殊字元，請用英文或拼音（例如 baby_rsa）"; exit 1; }
[ "$name" != "$raw" ] && echo "題名已改成: $name"

# 名字：環境變數 CTF_PLAYER > ~/.ctf-player；第一次互動執行時問一次
player="${CTF_PLAYER:-$(cat "$HOME/.ctf-player" 2>/dev/null)}"
if [ -z "$player" ] && [ -t 0 ]; then
  read -r -p "你的名字（英文或拼音，寫在筆記與 write-up 的「解題者」）: " player
  [ -n "$player" ] && echo "$player" > "$HOME/.ctf-player"
fi
player="${player:-unknown}"

d="$cat/$name"; mkdir -p "$d/original"
case "$cat" in
  pwn)    [ -e "$d/exp.py" ]   || cp templates/pwn_exp.py "$d/exp.py" ;;
  web)    [ -e "$d/solve.py" ] || cp templates/web_solve.py "$d/solve.py" ;;
  crypto) [ -e "$d/solve.py" ] || cp templates/crypto_solve.py "$d/solve.py" ;;
esac
now="$(date '+%F %H:%M')"
sub() { sed "s/{{NAME}}/$name/g; s/{{CAT}}/$cat/g; s/{{TIME}}/$now/g; s/{{PLAYER}}/$player/g" "$1"; }
[ -e "$d/notes.md" ] || sub templates/notes.md > "$d/notes.md"
w="writeups/${cat}_${name}.md"
[ -e "$w" ] || sub templates/writeup.md > "$w"
echo "已建立 $d/   （原始附件放 $d/original/，不要改動）"
  echo "  筆記: $d/notes.md    write-up: $w    名字: $player"
