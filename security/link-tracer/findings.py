"""Turn a trace into a verdict: what the link is, and what to do about it.

The verdict is positive ("an online gambling advert"), or says "判定不了" with
the reason in the same sentence. Below it, three lists are kept apart:
- confirmed: read directly from a response or from page source;
- inferred: our reading of those facts, each with its basis;
- unchecked: what was not opened or not tested. Limits belong here, once.
A keyword alone never decides the verdict.
"""

import re
from dataclasses import dataclass, field

import tracer
from urls import base_domain, host_of, is_ip, shared_host

_TOPICS = (
    ("線上賭博", "線上賭博廣告", r"casinos?|\bslots?\b|\bbet(?:ting|s)?\b|jackpot|roulette|poker|sportsbook|"
     r"spin the wheel|娛樂城|百家樂|老虎機|博弈|博彩|下注|真人視訊"),
    ("抽獎", "抽獎或領獎廣告", r"you(?:'ve| have) won|claim your (?:prize|reward|gift)|congratulations|gift ?card|"
     r"giveaway|恭喜您?中獎|領取獎品|免費領|抽獎"),
    ("交友", "成人或交友廣告", r"\bdating\b|hookup|\bmilf\b|nude|\bsingles\b|約砲|交友配對|成人影片"),
    ("投資", "投資或加密貨幣廣告", r"crypto|bitcoin|\busdt\b|trading platform|passive income|"
     r"飆股|穩賺|投顧|虛擬貨幣|獲利保證"),
    ("包裹或補繳費用", "要你處理包裹或補繳費用的頁面", r"redelivery|unpaid (?:toll|fee)|customs fee|"
     r"包裹.{0,12}(?:失敗|無法|異常)|補繳|運費不足"),
    ("減肥或藥品", "減肥或藥品廣告", r"weight ?loss|\bketo\b|viagra|cialis|減肥|壯陽"),
)
_CARD = re.compile(r"cc-number|card.?number|cardno|\bcvv\b|\bcvc\b|卡號|安全碼")
_CODE = re.compile(r"one-time-code|\botp\b|sms.?code|驗證碼|簡訊碼")
_FILES = (
    (r"android\.package", "Android 安裝檔", True), (r"msdownload|x-msi|dosexec", "Windows 程式", True),
    (r"apple-aspen|mobileconfig", "iPhone 設定檔", True), (r"diskimage", "Mac 安裝檔", True),
    (r"zip|x-rar|7z|gzip", "壓縮檔", True), (r"pdf", "PDF 檔", False), (r"^image/", "圖片", False),
    (r"^(?:audio|video)/", "影音檔", False),
)
# Why nothing could be decided, as the second half of a sentence.
_REASONS = {
    tracer.CAPTCHA: "內容被驗證擋住",
    tracer.NEEDS_SCRIPT: "最後的頁面要執行程式才會透露去向",
    tracer.CHOICE: "頁面會依條件把人送去不同地方",
    tracer.HTTP_ERROR: "最後一站回覆 {detail}，看不到內容",
    tracer.BLOCKED: "有一站指向非公開位址，工具沒有連過去",
    tracer.FAILED: "最後一站連不上",
    tracer.LOOP: "網址一直在原地重複",
    tracer.LIMIT: "轉址太多次，還沒追到終點",
    tracer.STOPPED: "分析被停止了",
}
_AVOID = "不要點。別人傳來的就直接回報或封鎖。"
_CAUTION = "不認識寄件人，或對方在催你，就不要點。"


@dataclass
class Point:
    text: str
    basis: str = ""


@dataclass
class Findings:
    verdict: str = ""
    action: str = ""
    level: str = "unknown"  # danger, warning or unknown; sets the colour and the block list
    destination: str = ""  # address behind a captcha, read from the source and not opened
    confirmed: list = field(default_factory=list)
    inferred: list = field(default_factory=list)
    unchecked: list = field(default_factory=list)
    advice: list = field(default_factory=list)
    block: list = field(default_factory=list)  # [(domain, [hosts])]
    report: list = field(default_factory=list)  # [(service, address)]
    offer: dict = None


def conclude(trace):
    result = Findings()
    if trace.ending == tracer.OFFLINE:
        return _offline(trace, result)
    last = trace.hops[-1]
    if trace.ending == tracer.CAPTCHA:
        result.destination = trace.next_url
    hosts = list(dict.fromkeys(hop.host for hop in trace.hops))
    odd = _odd_behaviour(trace, hosts, result)
    asked = _asked_for(last.page)
    if asked:
        _asks_for_data(trace, result, asked, odd)
    elif trace.ending == tracer.NOT_A_PAGE:
        _gives_file(trace, result, odd)
    elif trace.ending == tracer.OTHER_APP:
        _opens_app(trace, result, odd)
    elif not _advertises(trace, result, odd):
        _not_identified(trace, result, odd)
    _add_unchecked(trace, result, last)
    _add_domains(trace, result, hosts)
    _add_advice(result, asked)
    return result


# --- one function per kind of verdict -------------------------------------------


def _asked_for(page):
    fields = " ".join(page.inputs)
    if _CARD.search(fields):
        return "信用卡資料"
    if _CODE.search(fields):
        return "驗證碼"
    return "密碼" if "password" in fields else ""


def _asks_for_data(trace, result, asked, odd):
    hop = trace.hops[-1]
    moved = base_domain(hop.host) != base_domain(trace.hops[0].host)
    result.confirmed.insert(0, Point(
        "最後的頁面有填%s的欄位，網域是 %s。" % (asked, hop.host), "第 %d 站的原始碼" % len(trace.hops),
    ))
    if odd or moved:
        result.level = "danger"
        result.verdict = "藏在轉址後面、要你填%s的頁面" % asked
        result.action = "不要填任何資料，當成釣魚處理。"
        result.inferred.insert(0, Point("這是釣魚頁。", "它先轉過別的網域，才要你填%s。" % asked))
    else:
        result.level = "warning"
        result.verdict = "要你填%s的頁面" % asked
        result.action = "不要從這條連結填。真的需要，就自己打開官方網站或 App 再填。"


def _gives_file(trace, result, odd):
    kind, risky = next(
        ((name, risk) for pattern, name, risk in _FILES if re.search(pattern, trace.detail)), ("檔案", True),
    )
    result.verdict = "會下載%s的連結" % (" " + kind if kind[0].isascii() else kind) + _manner(trace, result, odd)
    result.confirmed.insert(0, Point(
        "最後一站回覆的是檔案，類型是 %s。" % trace.detail, "第 %d 站的回應標頭" % len(trace.hops),
    ))
    if risky or odd:
        result.level = "danger" if odd else "warning"
        result.action = "不要下載。已經下載的話，不要打開，直接刪掉。"
    else:
        result.action = "不是你要的檔案就不要打開。"


def _opens_app(trace, result, odd):
    result.level = "warning"
    result.verdict = "會打開其他程式（%s）的連結" % trace.detail + _manner(trace, result, odd)
    result.action = "不要點。瀏覽器問要不要打開程式時，選取消。"
    result.confirmed.insert(0, Point(
        "最後一站要打開「%s」開頭的網址，那不是網頁。" % trace.detail, "第 %d 站的回應" % len(trace.hops),
    ))


def _advertises(trace, result, odd):
    """An advert named in the source decides the verdict. A word in the text does not."""
    for number, hop in enumerate(trace.hops, 1):
        if hop.page.offers:
            offer = result.offer = hop.page.offers[0]
            break
    else:
        return False
    topic, noun, _ = _topic(offer["name"] + " " + offer["description"])
    result.level = "danger" if topic and odd else "warning"
    result.verdict = (noun or "「%s」的廣告" % offer["name"]) + _manner(trace, result, odd)
    result.action = _AVOID
    result.confirmed.insert(0, Point("廣告名稱是「%s」。" % offer["name"], "第 %d 站（%s）的原始碼" % (number, hop.host)))
    return True


def _not_identified(trace, result, odd):
    page = trace.hops[-1].page
    # Body text counts only beside odd behaviour: a news story may say "casino".
    topic, _, word = _topic(page.title + (" " + page.text if odd else ""))
    if topic:
        result.inferred.insert(0, Point("內容和%s有關。" % topic, "頁面文字出現「%s」，只有關鍵字。" % word))
    reason = _REASONS.get(trace.ending, "").format(detail=trace.detail)
    if odd:
        result.level = "warning"
        result.action = _AVOID
        result.verdict = _odd_kind(trace, result)
        if topic:
            result.verdict += "，頁面提到%s" % topic
        elif reason and trace.ending != tracer.CAPTCHA:
            result.verdict += "，" + reason
        elif trace.ending == tracer.CAPTCHA and not trace.next_url:
            result.verdict += "，最後用驗證擋住內容"
        return
    result.action = _CAUTION
    if trace.ending != tracer.PAGE:
        result.verdict = "判定不了，因為%s" % reason
    elif topic:
        result.verdict = "判定不了，因為只看到「%s」這個字，不夠認定它是%s" % (word, topic)
    elif base_domain(trace.hops[0].host) != base_domain(trace.hops[-1].host):
        result.verdict = "轉到 %s 的一般連結，沒有查到異常" % trace.hops[-1].host
    else:
        result.verdict = "一般網頁，沒有查到異常"


def _offline(trace, result):
    decoded = [item for _, item in trace.hops[0].decoded]
    if any(item.kind == "email" for item in decoded):
        result.level = "warning"
        result.verdict = "帶著信箱的連結，點了對方就能對出是誰"
        result.action = _AVOID
        result.confirmed.append(Point("網址裡有一個信箱。", "直接從網址解出來，列在下面"))
        result.inferred.append(Point("對方用它認出是誰點的。", "信箱會跟著網址送到對方的伺服器。"))
    elif any(item.kind == "url" for item in decoded):
        result.verdict = "夾帶另一個網址的連結"
        result.action = _CAUTION
        result.confirmed.append(Point("網址裡夾帶了另一個網址。", "直接從網址解出來，列在下面"))
        result.inferred.append(Point("它是中繼站，會再轉到夾帶的那個網址。", "它把另一個網址當成參數。"))
    else:
        result.verdict = "判定不了，因為沒有連線，光看網址看不出去向"
        result.action = _CAUTION
        if decoded:
            result.confirmed.append(Point("網址裡有編碼過的內容。", "已經解開，列在下面"))
    result.unchecked.append("沒有連線，所以沒有查它實際轉去哪裡。")
    return result


def _topic(text):
    for topic, noun, pattern in _TOPICS:
        match = re.search(pattern, text, flags=re.I)
        if match:
            return topic, noun, match.group(0)[:40]
    return "", "", ""


def _hides_by_hops(trace):
    return len(trace.hops) >= 3 and len({base_domain(hop.host) for hop in trace.hops}) >= 3


def _manner(trace, result, odd):
    """How the link hides what it is, added after the verdict's noun."""
    if odd and _hides_by_hops(trace):
        _note_hiding(trace, result)
        return "，用多次轉址隱藏去向"
    return ""


def _note_hiding(trace, result):
    count = len({base_domain(hop.host) for hop in trace.hops})
    result.inferred.insert(0, Point(
        "多次轉址是為了隱藏去向。", "看連結只看得到 %s，後面還換了 %d 個主網域。" % (trace.hops[0].host, count - 1),
    ))


def _odd_kind(trace, result):
    """Name a link whose content is unknown by the odd thing it does."""
    first = shared_host(trace.hops[0].host)
    if _hides_by_hops(trace):
        _note_hiding(trace, result)
        return "用多次轉址隱藏去向的連結"
    if trace.ending == tracer.CAPTCHA and trace.next_url:
        return "用驗證擋住去向的連結"
    if any(is_ip(hop.host) for hop in trace.hops):
        return "用 IP 位址代替網域的連結"
    if any(item.kind == "email" for hop in trace.hops for _, item in hop.decoded):
        return "帶著信箱的追蹤連結"
    if first:
        return "借用 %s 轉址的連結" % first
    if any(label.startswith("xn--") for hop in trace.hops for label in hop.host.split(".")):
        return "網域用了特殊字元的連結"
    return "只換主網域、反覆轉址的連結"


# --- shared parts ---------------------------------------------------------------


def _odd_behaviour(trace, hosts, result):
    """Record what ordinary links rarely do: the fact, then our reading of it.

    Returns True when anything was found. Readings that the chain section
    already gives (borrowed platform, captcha as a shield) are not repeated.
    """
    hops = trace.hops
    before = len(result.confirmed)
    sites = list(dict.fromkeys(base_domain(host) for host in hosts))
    if len(sites) >= 4:
        result.confirmed.append(Point("點一次會依序經過 %d 站，換 %d 個主網域。" % (len(hops), len(sites)), "每一站的實際回應"))
    first = shared_host(hops[0].host)
    if first and len(hops) > 1 and hops[1].how == "JavaScript" and hops[1].code and len(hops[0].page.text) < 40:
        result.confirmed.append(Point("第一站放在 %s，內容只有一段轉址程式。" % first, "第 1 站的原始碼"))
    if any(item.kind == "email" for hop in hops for _, item in hop.decoded):
        result.confirmed.append(Point("網址裡帶著信箱。", "直接從網址解出來"))
        result.inferred.append(Point("對方用信箱認出是誰點的。", "信箱跟著網址送到了對方的伺服器。"))
    for number, hop in enumerate(hops, 1):
        if any(label == tracer.SAME_SUBDOMAIN for label, _ in hop.traits):
            name = hop.host.split(".")[0]
            result.confirmed.append(Point(
                "第 %d、%d 站的子網域都是 %s，主網域不同。" % (number - 1, number, name), "兩站的網址",
            ))
            result.inferred.append(Point(
                "第 %d、%d 站是同一批人的，換主網域是為了躲封鎖。" % (number - 1, number),
                "不同主網域剛好用同一個罕見的子網域名稱。",
            ))
            break
    last = hops[-1].page
    if last.gate and (last.offers or trace.next_url):
        known = "目的地" if trace.next_url else "廣告內容"
        result.confirmed.append(Point(
            "%s已經寫在原始碼裡，不用通過「我不是機器人」驗證就知道。" % known, "第 %d 站的原始碼" % len(hops),
        ))
    if any(is_ip(hop.host) for hop in hops):
        result.confirmed.append(Point("有一站直接用 IP 位址，沒有網域名稱。", "那一站的網址"))
    if any(label.startswith("xn--") for hop in hops for label in hop.host.split(".")):
        result.confirmed.append(Point("有一站的網域用了特殊字元。", "那一站的網址"))
        result.inferred.append(Point("它在模仿別的網站。", "特殊字元可以做出和英文字母很像的網域。正常的外語網域也會用。"))
    return len(result.confirmed) > before


def _add_unchecked(trace, result, last):
    name = result.offer["name"] if result.offer else ""
    if trace.ending == tracer.CAPTCHA and name:
        result.unchecked.append("目的地的頁面沒有打開，所以沒有查那是真的「%s」還是冒用名字，也沒有查它會不會騙錢。" % name)
    elif trace.ending == tracer.CAPTCHA and trace.next_url:
        result.unchecked.append("目的地的頁面沒有打開，沒有查裡面有什麼。")
    elif trace.ending == tracer.CAPTCHA:
        result.unchecked.append("驗證後面的頁面沒有看到。不用為了看內容去通過驗證。")
    elif trace.ending == tracer.NOT_A_PAGE:
        result.unchecked.append("檔案沒有下載，沒有查內容，也沒有掃毒。")
    elif trace.ending in (tracer.BLOCKED, tracer.FAILED):
        result.unchecked.append("沒有看到最終頁面。%s" % trace.detail)
    elif trace.ending != tracer.PAGE:
        result.unchecked.append("沒有看到最終頁面。")
    if any(hop.page.script_count for hop in trace.hops):
        result.unchecked.append("頁面裡的程式沒有執行，也沒有檢查它會不會攻擊瀏覽器的漏洞。")
    result.unchecked.append("只連了這一次。換地區、裝置或時間，對方可能給不同內容。")


def _add_domains(trace, result, hosts):
    groups = {}
    for host in hosts:
        service = shared_host(host)
        if service:
            address = next(hop.url for hop in trace.hops if hop.host == host)
            result.report.append((service, address.split("#")[0].split("?")[0]))
        else:
            groups.setdefault(base_domain(host), []).append(host)
    if trace.next_url:
        host = host_of(trace.next_url)
        if host and not shared_host(host) and trace.ending == tracer.CAPTCHA:
            names = groups.setdefault(base_domain(host), [])
            if host not in names:
                names.append(host)
    result.block = list(groups.items())


def _add_advice(result, asked):
    """Extra steps only: what to do about the link itself stands beside the verdict."""
    if result.level == "unknown":
        return
    result.advice.append("從信件來的，用信箱的「回報垃圾郵件」。不要按信裡的「取消訂閱」，那會讓對方知道有人在看。")
    if asked:
        result.advice.append("已經填過資料的話，立刻改密碼或聯絡發卡銀行，也可以打 165 反詐騙專線。")
