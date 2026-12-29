"""Explain what each hop does in the scheme, judged only by what it did.

The roles are inferences. Each one carries the behaviour it rests on, so the
reader can disagree with it.
"""

import re
from dataclasses import dataclass

import tracer
from urls import host_of, shared_host


@dataclass
class Link:
    host: str
    role: str
    basis: str
    opened: bool = True


def explain(trace):
    """Return one Link per hop, plus the destination that was not opened."""
    if trace.ending == tracer.OFFLINE:
        return []
    links = []
    for index, hop in enumerate(trace.hops):
        following = trace.hops[index + 1] if index + 1 < len(trace.hops) else None
        role, basis = _role(trace, index, hop, following)
        links.append(Link(hop.host, role, basis))
    if trace.next_url and trace.ending == tracer.CAPTCHA:
        offers = trace.hops[-1].page.offers
        basis = "原始碼把它寫成「%s」的連結。" % offers[0]["name"] if offers else "原始碼寫著通過驗證後會去這裡。"
        links.append(Link(host_of(trace.next_url), "推銷的目的地", basis, opened=False))
    return links


def _role(trace, index, hop, following):
    if hop.error:
        return "沒有看到", hop.error
    if following is None:
        return _last_role(trace, hop)
    service = shared_host(hop.host)
    if index == 0 and service:
        return "借用大平台當入口", "第一站放在 %s，收到的人先看到的是這個大家認識的網域。" % service
    given = _given_identifier(hop, following)
    if given:
        return "登記這次點擊", "它在 Cookie 裡發了編號 %s，又把同一個編號帶到下一站。" % given
    if any(label == tracer.MADE_ON_CLICK for label, _ in following.traits):
        return "產生這次點擊專屬的網址", "下一站網址裡的時間，和連線當下幾乎相同。"
    number = index + 1
    if any(number in numbers and numbers[0] < number for _, numbers in trace.carried):
        return "接手追蹤碼再轉走", "網址帶著前面傳來的追蹤碼，它只負責轉址，沒有內容。"
    return "中繼轉址", "它只負責把人送到下一站。"


def _last_role(trace, hop):
    page = hop.page
    asks = " ".join(page.inputs)
    if trace.ending == tracer.CAPTCHA:
        if page.offers or trace.next_url:
            return "用驗證擋住掃描工具", "廣告或下一站已經寫在原始碼裡，畫面上卻只顯示驗證。"
        return "用驗證擋住內容", "頁面只有驗證，原始碼沒有寫出後面是什麼。"
    if trace.ending == tracer.NOT_A_PAGE:
        return "給你檔案", "它回覆的是檔案，不是網頁。"
    if "password" in asks or re.search(r"card|cvv|cvc|卡號", asks):
        return "收集你填的資料", "頁面上有密碼或卡片資料的欄位。"
    if trace.ending == tracer.PAGE:
        return "最後的頁面", "它不再轉址。"
    return "追到這裡為止", "後面的去向沒有查到。"


def _given_identifier(hop, following):
    for cookie in hop.response.cookies:
        value = cookie.split(";")[0].split("=", 1)[-1]
        for part in re.split(r"[-|.:]", value):
            if 6 <= len(part) <= 40 and any(char.isdigit() for char in part) and part in following.url:
                return part
    return ""
