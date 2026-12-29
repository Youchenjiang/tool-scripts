"""Reading addresses, scripts, pages and encoded values, without any network."""

import base64
import time
import unittest

from tests import helpers  # noqa: F401  (puts the tool on the import path)

from decoders import decode_url, decode_value
from pages import read_page
from scripts import read_script
from urls import BadUrl, base_domain, clean_input, normalise, shared_host

PAGE = "https://pages.example/a.html?u=https%3A%2F%2Fnext.example%2Fx#/go.html?id=7"


def jumps(source):
    return [(jump.target, jump.when) for jump in read_script(source, PAGE).jumps]


class Addresses(unittest.TestCase):
    def test_accepts_the_ways_people_paste_links(self):
        for text in (
            "https://a.example/x", "  <https://a.example/x>  ", "hxxps://a[.]example/x", "看這個 https://a.example/x 是真的嗎",
            "h**ps://a.example/x",
        ):
            self.assertEqual(clean_input(text), "https://a.example/x")
        self.assertEqual(clean_input("a.example/x"), "http://a.example/x")

    def test_refuses_what_is_not_a_web_address(self):
        for text in ("", "hello", "javascript:alert(1)", "file:///etc/passwd", "https://"):
            with self.assertRaises(BadUrl):
                clean_input(text)

    def test_drops_a_fake_user_name_and_keeps_the_real_host(self):
        self.assertEqual(normalise("https://google.com@evil.example/"), "https://evil.example/")

    def test_reads_backslashes_and_line_breaks_like_a_browser(self):
        self.assertEqual(normalise("https:\\\\a.exam\nple\\x"), "https://a.example/x")

    def test_encodes_characters_that_could_split_a_request(self):
        self.assertEqual(normalise("http://a.example/x y\u4e2d"), "http://a.example/x%20y%E4%B8%AD")

    def test_groups_hosts(self):
        self.assertEqual(base_domain("www.shop.com.tw"), "shop.com.tw")
        self.assertEqual(base_domain("a.b.example"), "b.example")
        self.assertEqual(shared_host("x.github.io"), "github.io")
        self.assertIsNone(shared_host("notgithub.io"))


class Scripts(unittest.TestCase):
    def test_joins_strings_with_parts_of_the_address(self):
        self.assertEqual(
            jumps("document.location.href = 'http://a.example/'+window.location.href.split('#')[1];"),
            [("http://a.example//go.html?id=7", "auto")],
        )
        self.assertEqual(
            jumps("location.replace(new URLSearchParams(location.search).get('u'))"), [("https://next.example/x", "auto")],
        )

    def test_undoes_simple_hiding(self):
        for source in (
            "window['location']['href'] = atob('%s')" % base64.b64encode(b"https://b.example/").decode(),
            "var p='/elpmaxe.b//:sptth'; location = p.split('').reverse().join('')",
            r"top.location = '\x68ttps://b.\u0065xample/'",
            "setTimeout(\"location.href='https://b.example/'\", 5)",
        ):
            self.assertEqual(jumps(source), [("https://b.example/", "auto")], source)

    def test_tells_automatic_jumps_from_clicks(self):
        go = "function go(){ location.href='https://b.example/' }"
        self.assertEqual(jumps(go + " window.onload = go;"), [("https://b.example/", "auto")])
        self.assertEqual(jumps(go + " button.onclick = go;"), [("https://b.example/", "event")])
        self.assertEqual(jumps("(function(){ location='https://b.example/' })()"), [("https://b.example/", "auto")])
        self.assertEqual(jumps("if (bot) { location='https://b.example/' }"), [("https://b.example/", "condition")])

    def test_does_not_guess(self):
        self.assertEqual(jumps("location.href = decrypt(secret)"), [(None, "auto")])
        self.assertEqual(jumps("// location.href='https://b.example/'"), [])
        self.assertEqual(jumps("log(\"location.href='https://b.example/'\")"), [])

    def test_hostile_input_ends_in_bounded_time(self):
        started = time.monotonic()
        for source in ("/*" * 400000, "'\\'" * 300000, "{" * 500000, "(" * 500000, "a+" * 400000, "[" * 300000):
            read_script(source, PAGE)
            read_page("<script>" + source, PAGE)
            read_page("<" + source, PAGE)
        self.assertLess(time.monotonic() - started, 30)


class Pages(unittest.TestCase):
    def test_meta_refresh(self):
        page = read_page("<meta http-equiv=refresh content=\"0; URL='/next?a=1&amp;b=2'\">", PAGE)
        self.assertEqual([(item.url, item.when) for item in page.candidates], [("https://pages.example/next?a=1&b=2", "auto")])

    def test_noscript_refresh_is_not_what_a_browser_does(self):
        page = read_page("<noscript><meta http-equiv='refresh' content='0;url=https://b.example/'></noscript>", PAGE)
        self.assertEqual(page.candidates[0].when, "event")

    def test_ignores_commented_out_markup(self):
        self.assertEqual(read_page("<!-- <meta http-equiv='refresh' content='0;url=https://b.example/'> -->", PAGE).candidates, [])

    def test_recognises_checks_without_flagging_ordinary_pages(self):
        for source, name in (
            ("<div class='g-recaptcha'></div>", "reCAPTCHA"),
            ("<script src='https://challenges.cloudflare.com/turnstile/v0/api.js'></script>", "Cloudflare Turnstile"),
        ):
            self.assertEqual(read_page(source, PAGE).gate, name)
        self.assertEqual(read_page("<p>An article about hCaptcha and reCAPTCHA</p>", PAGE).gate, "")


class Decoding(unittest.TestCase):
    def test_common_encodings(self):
        for raw, value in (
            ("M21unJj=", "gmail"), ("Z21haWw=", "gmail"), ("68747470733a2f2f622e6578616d706c652f", "https://b.example/"),
            ("5rWL6Kmm6LOH5paZ", "测試資料"),
        ):
            self.assertEqual([item.value for item in decode_value(raw)], [value])

    def test_finds_addresses_and_mailboxes(self):
        kinds = {item.kind for _, item in decode_url("https://a.example/?to=https%3A%2F%2Fb.example&m=me%40mail.example&t=1767225600")}
        self.assertEqual(kinds, {"url", "email", "time"})

    def test_leaves_ordinary_words_alone(self):
        url = "https://a.example/products/wireless-keyboard/Backpack2024/index.html?utm_source=newsletter&campaign=SpringSale2026"
        self.assertEqual(decode_url(url), [])


if __name__ == "__main__":
    unittest.main()
