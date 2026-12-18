#!/usr/bin/env python3
import re
import requests

BASE = 'http://127.0.0.1:8000'
s = requests.Session()
# s.proxies = {'http': 'http://127.0.0.1:8080', 'https': 'http://127.0.0.1:8080'}  # Burp
# s.verify = False

r = s.get(BASE + '/')
print(r.status_code, len(r.text))
m = re.search(r'[A-Za-z0-9_]+\{[^}]+\}', r.text)
if m:
    print('FLAG?', m.group(0))
