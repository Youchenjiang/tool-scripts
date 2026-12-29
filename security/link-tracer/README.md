# Link Tracer

[中文版本 (Traditional Chinese)](README.zh-TW.md)

Paste a suspicious link into a local page and get a readable report: where it really goes, what it hides in its address, and which domains to block. The tool follows the link one hop at a time and never runs the code of the pages it visits.

## How to open it (Windows)

1. Double-click `LinkTracer.bat`.
2. Your browser opens the page. Paste the link and press **分析** (Analyse).
3. Read the report on screen, or press **存成檔案** to keep it as one HTML file.

Close the black window when you are done. The tool needs Python 3.9 or later (python.org or Conda) and no other package.

`ts run link-tracer` or `python app.py` works too. A sample report made from invented data is in [examples/sample-report.html](examples/sample-report.html).

## Before you press Analyse

Following a link contacts the sender's servers. They see your IP address, and a link with a tracking code tells them that it was opened. **只拆網址，不連線** (decode only) reads the address itself and sends nothing.

## What the report contains

- **Verdict and what to do**, such as "online gambling advert, hiding its destination behind repeated redirects" and "do not click". When nothing can be decided, the verdict says so and why.
- **Confirmed**: read directly from a response or page source, with where it was read.
- **Inferred**: what those facts suggest, with the basis. A keyword in page text only ever counts here.
- **Not checked**: what was not opened or tested.
- **Exploitation chain** (part of Inferred): what each hop does in the scheme, such as borrowing a trusted platform, registering the click or hiding behind a captcha, with the behaviour that suggests it.
- **Technical details**: every hop, how it redirected (HTTP header, meta refresh, script), server details and cookies.
- **Decoded values**: Base64, ROT13 + Base64, hex, nested addresses, mailboxes, Unix times and the creation time inside version 1 UUIDs.
- **Identifiers that travel** from one domain to the next.
- **Domains to block**. Pages on shared services such as Google Cloud Storage are listed for reporting instead.

## Safety

- Page code is parsed as text and never executed. Report files hold no scripts and no clickable addresses.
- Only public addresses are contacted, and the connection goes to the address that was checked, so a redirect cannot reach your router or your own computer.
- Each hop is limited to 20 seconds and 1 MB, and each trace to 15 hops and 120 seconds. Files are reported, not downloaded.
- The local page listens on `127.0.0.1` only and refuses requests from other websites.
- You never have to pass a captcha. When a check page already names its destination in the source, the report shows it next to the conclusion, unopened. When it does not, the report says so and judges by the earlier hops. The tool does not solve or bypass the check.

## Limits

- Redirects computed by heavily obfuscated scripts are reported as "needs a script", not guessed.
- It always looks like Chrome on Windows. Links that only show themselves to phones or to certain countries may answer differently.
- It explains redirects and social tricks. It does not check whether page code attacks browser vulnerabilities.
- It does not use a system proxy, and it refuses VPNs that answer DNS with private addresses.
- Domain grouping uses a short list of suffixes instead of the full Public Suffix List.

## Tests

```bash
python -m unittest discover -s tests -t .
```

The tests serve made-up sites from your own computer and contact nothing else.

## License

MIT, as part of [tool-scripts](../../LICENSE).
