# 速查

## 起手
- `file x; strings -n 6 x | head; xxd x | head; binwalk x; exiftool x`
- `checksec --file=./chall`（或 `pwn checksec ./chall`）

## Pwn
- 換 libc：`patchelf --set-interpreter ./ld.so --set-rpath . ./chall`
- `one_gadget libc.so.6`、`ROPgadget --binary chall | grep 'pop rdi'`
- `seccomp-tools dump ./chall`
- `pwn cyclic 200` / `pwn cyclic -l 0x6161616c`
- 異架構：`qemu-aarch64 -L /usr/aarch64-linux-gnu ./chall`，除錯用 `gdb-multiarch`

## Web
- `ffuf -u http://T/FUZZ -w /usr/share/seclists/Discovery/Web-Content/raft-small-words.txt`
- `sqlmap -u 'http://T/?id=1' --batch --dbs`
- 反彈 shell 接收：`rlwrap nc -lvnp 4444`

## Forensics / Stego
- pcap：`tshark -r x.pcap -q -z io,phs`、`tshark -r x.pcap --export-objects http,out/`
- 記憶體：`~/hexstrike-ai/hexstrike-env/bin/vol -f mem.raw windows.info`
- `zsteg x.png`、`stegseek x.jpg /usr/share/wordlists/rockyou.txt`、`steghide extract -sf x.jpg`
- `foremost -i x -o out/`

## Reverse
- Ghidra：`/opt/ghidra_11.1.2_PUBLIC/ghidraRun`
- `r2 -A ./chall` → `afl`, `pdf @main`
- APK：`jadx-gui x.apk`、`apktool d x.apk`
- `upx -d packed`

## 破密
- `john --wordlist=/usr/share/wordlists/rockyou.txt hash.txt`
- `hashcat -m 0 hash.txt rockyou.txt`
