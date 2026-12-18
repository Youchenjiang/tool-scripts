#!/usr/bin/env python3
from Crypto.Util.number import long_to_bytes, bytes_to_long, inverse, GCD, isPrime
from math import isqrt
import gmpy2
# from z3 import *
# from pwn import remote, xor

n = 0
e = 65537
c = 0

# 常見套路：小 e 開根、共模、Wiener、Fermat 分解（p,q 接近）、共因數 GCD
def fermat(n):
    a = isqrt(n) + 1
    while True:
        b2 = a * a - n
        b = isqrt(b2)
        if b * b == b2:
            return a - b, a + b
        a += 1

# p, q = fermat(n)
# d = inverse(e, (p - 1) * (q - 1))
# print(long_to_bytes(pow(c, d, n)))
