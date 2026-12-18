#!/bin/bash
# Windows → Kali 埠轉發開關（WSL2 在 NAT 後面，靶機要回連時才需要）。
#   tools/portfwd.sh on [埠,埠,...]    預設 4444,4445,8000,9001；會跳出 Windows UAC 視窗，需選手按「是」
#   tools/portfwd.sh off [埠,埠,...]   用完就關
#   tools/portfwd.sh status           顯示目前轉發與「靶機該連的 IP」
# 開啟後：在 Kali 用 0.0.0.0 監聽（例如 rlwrap nc -lvnp 4444），payload 裡填 status 顯示的 Windows 有線網卡 IP。
PS=/mnt/c/Windows/System32/WindowsPowerShell/v1.0/powershell.exe
SCRIPT='__WIN_PORTFWD__'
A="${1:-status}"; PORTS="${2:-4444,4445,8000,9001}"
IP=$(hostname -I | awk '{print $1}')
case "$A" in
  on)     "$PS" -NoProfile -File "$SCRIPT" on -WslIp "$IP" -Ports "$PORTS" | tr -d '\r' ;;
  off)    "$PS" -NoProfile -File "$SCRIPT" off -Ports "$PORTS" | tr -d '\r' ;;
  status) "$PS" -NoProfile -File "$SCRIPT" status | tr -d '\r' ;;
  *) echo "用法: $0 on|off|status [埠,埠]"; exit 1 ;;
esac
