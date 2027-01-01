# URL Health & HTTP Status Checker

A fast, concurrent URL availability and HTTP status code verification utility in Python.

[繁體中文版](README.zh-TW.md)

---

## Features

- **Multi-threaded Checks**: Inspect hundreds of URLs concurrently in seconds.
- **Robust Error Handling**: Accurately classifies DNS failures, SSL/TLS handshake issues, timeouts, and redirect chains.
- **Flexible Inputs**: Pass URLs via text file or directly on the CLI.
- **Export Options**: Formatted terminal tables, CSV (`utf-8-sig` with Excel compatibility), and JSON.
- **Default list**: with no arguments it reads `urls.txt` in the current folder.

---

## Usage

### Python Version

```bash
# Check from file
python url_health_checker.py -f urls.txt

# Check multiple URLs directly
python url_health_checker.py -u https://google.com https://github.com

# Export report to CSV / JSON with custom workers & timeout
python url_health_checker.py -f urls.txt -w 20 -t 10 --csv report.csv --json report.json

# Ignore SSL certificate errors
python url_health_checker.py -f urls.txt --insecure
```

---

## License

MIT License
