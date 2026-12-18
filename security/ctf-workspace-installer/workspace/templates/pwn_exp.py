#!/usr/bin/env python3
# 用法: ./exp.py            本機
#       ./exp.py GDB        本機 + gdb
#       ./exp.py REMOTE     遠端
from pwn import *

BIN  = './chall'
HOST, PORT = '127.0.0.1', 1337
LIBC = None  # './libc.so.6'

context.binary = elf = ELF(BIN, checksec=True)
libc = ELF(LIBC, checksec=False) if LIBC else None
context.terminal = ['tmux', 'splitw', '-h']

GDBSCRIPT = '''
b *main
c
'''

def conn():
    if args.REMOTE:
        return remote(HOST, PORT)
    if args.GDB:
        return gdb.debug(BIN, gdbscript=GDBSCRIPT)
    return process(BIN)

io = conn()
sla = lambda d, x: io.sendlineafter(d, x)
sa  = lambda d, x: io.sendafter(d, x)
ru  = lambda d: io.recvuntil(d)

# --- exploit ---


io.interactive()
