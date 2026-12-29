"""Write the report as one self-contained HTML file.

Everything that came from the traced pages goes through _e() (HTML escaping),
addresses are never clickable, and the file carries a policy that forbids
scripts and network access, so opening a saved report contacts nobody.
"""

import html
import re
from datetime import datetime
from pathlib import Path

import tracer
from chain import explain
from decoders import format_time

_STYLE = Path(__file__).with_name("web") / "report.css"
_POLICY = "default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'"


def render(trace, findings, zone=None):
    zone = zone or datetime.now().astimezone().tzinfo
    parts = [
        _head(trace, findings, zone),
        _confirmed(trace, findings),
        _inferred(trace, findings),
        _list("沒查", findings.unchecked),
        _list("還可以做的事", findings.advice),
        _route(trace, zone),
        _decoded(trace, zone),
        _carried(trace),
        _domains(findings),
        "<footer>報告裡的網址含有這條連結的追蹤碼，公開分享前先把它遮掉。"
        "網址都寫成 hxxp 並且不能點，避免誤觸。</footer>",
    ]
    return (
        "<!doctype html>\n<html lang=\"zh-Hant\"><head><meta charset=\"utf-8\">"
        "<meta http-equiv=\"Content-Security-Policy\" content=\"%s\">"
        "<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">"
        "<title>連結分析報告</title><style>%s</style></head><body><main>%s</main></body></html>\n"
        % (_POLICY, _STYLE.read_text(encoding="utf-8"), "\n".join(part for part in parts if part))
    )


def _e(value):
    return html.escape(str(value), quote=True)


def defang(url):
    """Make an address impossible to open by accident."""
    head, mark, rest = url.partition("://")
    if not mark:
        return url
    host, slash, tail = rest.partition("/")
    return head.replace("http", "hxxp") + "://" + host.replace(".", "[.]") + slash + tail


def _defang_text(text):
    return re.sub(r"https?://[^\s\"'<>]+", lambda match: defang(match.group()), text, flags=re.I)


def _short(text, size=90):
    return text if len(text) <= size else text[: size - 1] + "…"


def _section(title, body):
    return "<section><h2>%s</h2>%s</section>" % (_e(title), body) if body else ""


def _head(trace, findings, zone):
    return (
        "<header class=\"%s\"><p class=\"label\">判定</p><h1>%s</h1>"
        "<p class=\"label\">怎麼辦</p><p class=\"action\">%s</p>%s"
        "<p class=\"meta\">分析時間 %s</p><p class=\"meta url\">%s</p></header>"
        % (
            findings.level, _e(findings.verdict), _e(findings.action), _destination(findings),
            _e(format_time(trace.started_at, zone)), _e(defang(trace.start_url)),
        )
    )


def _destination(findings):
    if not findings.destination:
        return ""
    return (
        "<p class=\"destination\"><strong>最後會送你去這裡（工具沒有打開）</strong><span class=\"url\">%s</span></p>"
        % _e(defang(findings.destination))
    )


def _points(points):
    items = "".join(
        "<li>%s%s</li>" % (_e(point.text), "<span class=\"basis\">依據：%s</span>" % _e(point.basis) if point.basis else "")
        for point in points
    )
    return "<ul class=\"points\">%s</ul>" % items if items else ""


def _confirmed(trace, findings):
    rows = []
    if findings.offer:
        rows.append(("廣告文字", findings.offer["description"]))
        rows.append(("活動編號", findings.offer["campaign"]))
    table = "".join("<dt>%s</dt><dd>%s</dd>" % (_e(name), _e(value)) for name, value in rows if value)
    body = _points(findings.confirmed) or "<p>沒有查到異常。</p>"
    return _section("已確認", body + ("<dl>%s</dl>" % table if table else ""))


def _inferred(trace, findings):
    body = _points(findings.inferred) + _chain(trace)
    return _section("推測", "<p>從上面的事實推出來的，依據寫在每一條下面。</p>" + body if body else "")


def _chain(trace):
    items = "".join(
        "<li%s><h3>%s</h3><p class=\"host\">%s%s</p><p class=\"basis\">依據：%s</p></li>"
        % (
            "" if link.opened else " class=\"unopened\"", _e(link.role), _e(link.host),
            "" if link.opened else "（沒有打開）", _e(link.basis),
        )
        for link in explain(trace)
    )
    return "<h3 class=\"sub\">利用鏈：每一站負責什麼</h3><ol class=\"route chain\">%s</ol>" % items if items else ""


def _route(trace, zone):
    if trace.ending == tracer.OFFLINE:
        return ""
    items = "".join(_hop(number, hop, zone) for number, hop in enumerate(trace.hops, 1))
    if trace.next_url:
        items += (
            "<li class=\"unopened\"><h3>%s（沒有打開）</h3><p class=\"url\">%s</p></li>"
            % ("目的地" if trace.ending == tracer.CAPTCHA else "下一站", _e(defang(trace.next_url)))
        )
    for choice in trace.choices[:10]:
        items += "<li class=\"unopened\"><h3>可能的去向（沒有打開）</h3><p class=\"url\">%s</p></li>" % _e(defang(choice))
    return _section("每一站的技術細節", "<ol class=\"route\">%s</ol>" % items)


def _hop(number, hop, zone):
    rows = []
    if hop.how:
        rows.append(("怎麼來的", hop.how))
    if hop.error:
        rows.append(("結果", hop.error))
    response = hop.response
    if response:
        rows.append(("回應", ("%d %s" % (response.status, response.reason)).strip() + "，" + _verdict(hop)))
    if hop.page.title and response.status < 300:
        rows.append(("頁面標題", _defang_text(hop.page.title)))
    if hop.page.gate:
        rows.append(("驗證", hop.page.gate + "，工具沒有去通過它"))
    rows += hop.traits
    frames = [url for url in hop.page.frames if url != hop.url][:5]
    if frames:
        rows.append(("嵌入的頁面", "、".join(defang(_short(url)) for url in frames)))
    table = "".join("<dt>%s</dt><dd>%s</dd>" % (_e(name), _e(value)) for name, value in rows)
    code = "<p>送來這一站的程式</p><pre>%s</pre>" % _e(_defang_text(hop.code)) if hop.code else ""
    if response:
        source = "IP %s，連線時間 %s" % (response.ip, format_time(response.requested_at, zone))
        code += "<p class=\"meta\">%s</p>" % _e(source)
    return (
        "<li><h3>%s</h3><dl>%s</dl><details><summary>完整網址和連線資料</summary><p class=\"url\">%s</p>%s</details></li>"
        % (_e(hop.host), table, _e(defang(hop.url)), code)
    )


def _verdict(hop):
    response = hop.response
    if 300 <= response.status < 400:
        return "用標頭轉到下一站"
    if response.body_skipped:
        return "內容是檔案，沒有下載"
    if response.status >= 400:
        return "看不到內容"
    if any(item.when == "auto" for item in hop.page.candidates) and not hop.page.gate:
        return "頁面裡寫了轉址"
    return "顯示頁面"


def _decoded(trace, zone):
    rows = []
    seen = set()
    for number, hop in enumerate(trace.hops, 1):
        for name, item in hop.decoded:
            if item.raw in seen:
                continue
            seen.add(item.raw)
            value = format_time(item.when, zone) if item.kind == "time" else item.value
            if item.kind == "url":
                value = defang(value)
            rows.append(
                "<tr><td>%d</td><td class=\"code\">%s</td><td class=\"code strong\">%s</td><td>%s</td></tr>"
                % (number, _e(_short(item.raw, 60)), _e(value), _e(item.method))
            )
    if not rows:
        return ""
    return _section(
        "解開的內容",
        "<div class=\"scroll\"><table><thead><tr><th>站</th><th>原本的樣子</th><th>解開後</th><th>編碼方式</th></tr></thead>"
        "<tbody>%s</tbody></table></div>" % "".join(rows[:60]),
    )


def _carried(trace):
    rows = "".join(
        "<tr><td class=\"code\">%s</td><td>第 %s 站</td></tr>"
        % (_e(_short(value, 60)), _e("、".join(str(number) for number in numbers)))
        for value, numbers in trace.carried
    )
    if not rows:
        return ""
    return _section(
        "一路跟著你的編號",
        "<p>同一個值在不同網域之間傳遞，表示這幾站互相傳資料，認得出是同一次點擊。</p>"
        "<div class=\"scroll\"><table><thead><tr><th>值</th><th>出現在</th></tr></thead><tbody>%s</tbody></table></div>" % rows,
    )


def _domains(findings):
    parts = []
    if findings.block:
        intro = (
            "<p>這些網域可以加進封鎖清單。</p>" if findings.level != "unknown"
            else "<p>列出來供參考。</p>"
        )
        rows = "".join(
            "<li><code>%s</code>%s</li>" % (_e(domain), _hosts(domain, hosts)) for domain, hosts in findings.block
        )
        parts.append(intro + "<ul class=\"domains\">%s</ul>" % rows)
    if findings.report and findings.level != "unknown":
        rows = "".join(
            "<li><code>%s</code></li>" % _e(defang(address)) for _, address in findings.report
        )
        parts.append("<p>這些頁面放在很多人共用的服務上。向該服務檢舉頁面，不要封鎖整個服務。</p><ul class=\"domains\">%s</ul>" % rows)
    return _section("可封鎖的網域" if findings.level != "unknown" else "經過的網域", "".join(parts))


def _hosts(domain, hosts):
    others = [host for host in hosts if host != domain]
    return "<span>看到的主機：%s</span>" % _e("、".join(others)) if others else ""


def _list(title, items):
    return _section(title, "<ul>%s</ul>" % "".join("<li>%s</li>" % _e(item) for item in items) if items else "")
