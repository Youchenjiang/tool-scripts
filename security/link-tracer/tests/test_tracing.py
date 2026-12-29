"""Safety limits of the fetcher, and every way a trace can end."""

import gzip
import shutil
import socket
import ssl
import subprocess
import tempfile
import threading
import time
import unittest
from pathlib import Path
from unittest import mock

from tests.helpers import local_fetcher, local_tracer
from tests.sample_chain import LocalSites

import fetcher
import tracer
from chain import explain
from findings import conclude
from report import render

HTML = [("Content-Type", "text/html")]


class SiteTest(unittest.TestCase):
    def sites(self, answer):
        sites = LocalSites(answer)
        self.addCleanup(sites.close)
        return sites

    def trace(self, pages, start="http://a.example/", **options):
        def answer(host, path, _headers):
            return pages.get(host + path) or pages.get(host) or (404, HTML, "")
        return local_tracer(self.sites(answer), **options).run(start)


class PrivateNetwork(unittest.TestCase):
    def test_only_public_addresses_pass(self):
        for address in (
            "127.0.0.1", "10.0.0.5", "192.168.1.1", "172.16.0.1", "169.254.169.254", "100.64.0.1", "0.0.0.0", "224.0.0.1",
            "::1", "fe80::1%eth0", "fd00::1", "::ffff:192.168.1.1", "2002:c0a8:0101::1", "64:ff9b::a00:1",
        ):
            self.assertFalse(fetcher.is_public(address), address)
        for address in ("8.8.8.8", "2606:4700:4700::1111", "::ffff:8.8.8.8"):
            self.assertTrue(fetcher.is_public(address), address)

    def test_refuses_a_name_when_any_answer_is_private(self):
        answers = [(2, 1, 6, "", ("8.8.8.8", 80)), (2, 1, 6, "", ("192.168.1.1", 80))]
        with mock.patch("socket.getaddrinfo", return_value=answers), self.assertRaises(fetcher.BlockedAddress):
            fetcher.resolve("rebind.example", 80)

    def test_refuses_odd_spellings_of_local_addresses(self):
        for host in ("2130706433", "0x7f.1", "localhost"):
            with self.assertRaises(fetcher.FetchError):
                fetcher.resolve(host, 80)

    def test_connects_to_the_address_that_was_checked(self):
        used = []

        def connector(address, port, _wait):
            used.append((address, port))
            raise ConnectionRefusedError

        client = fetcher.Fetcher(resolver=lambda host, port: ["203.0.113.7"], connector=connector)
        with self.assertRaises(fetcher.FetchError):
            client.fetch("http://a.example/")
        self.assertEqual(used, [("203.0.113.7", 80)])

    def test_refuses_ports_of_other_services(self):
        client = fetcher.Fetcher(resolver=lambda host, port: self.fail("must not look the host up"))
        with self.assertRaises(fetcher.FetchError):
            client.fetch("http://a.example:25/")


class Redirects(SiteTest):
    def test_a_redirect_into_the_home_network_is_stopped(self):
        sites = self.sites(lambda *_: (302, [("Location", "http://router.example/admin")], ""))

        def resolver(host, _port):
            if host == "router.example":
                raise fetcher.BlockedAddress("192.168.1.1")
            return ["203.0.113.10"]

        trace = tracer.Tracer(local_fetcher(sites, resolver)).run("http://a.example/")
        self.assertEqual(trace.ending, tracer.BLOCKED)
        self.assertEqual(len(sites.requests), 1)

    def test_cookies_go_back_only_to_their_own_site(self):
        pages = {
            "a.example/": (302, [("Location", "/two"), ("Set-Cookie", "id=1; path=/")], ""),
            "a.example/two": (302, [("Location", "http://b.example/")], ""),
        }
        sites = self.sites(lambda host, path, _headers: pages.get(host + path, (200, HTML, "<p>end</p>")))
        local_tracer(sites).run("http://a.example/")
        self.assertEqual([headers.get("Cookie") for _, _, headers in sites.requests], [None, "id=1", None])

    def test_script_meta_and_header_redirects_are_named(self):
        trace = self.trace({
            "a.example": (200, HTML, "<script>location='http://b.example/'</script>"),
            "b.example": (200, HTML, "<meta http-equiv=refresh content='0;url=http://c.example/'>"),
            "c.example": (200, HTML + [("Refresh", "0; url=http://d.example/")], ""),
            "d.example": (200, HTML, "<title>The end of the road</title><p>Hello</p>"),
        })
        self.assertEqual([hop.how for hop in trace.hops], ["", "JavaScript", "meta refresh", "Refresh 標頭"])
        self.assertEqual(trace.ending, tracer.PAGE)
        self.assertEqual([link.role for link in explain(trace)], ["中繼轉址"] * 3 + ["最後的頁面"])


class Endings(SiteTest):
    def test_loop(self):
        trace = self.trace({"a.example": (302, [("Location", "http://a.example/")], "")})
        self.assertEqual((trace.ending, len(trace.hops)), (tracer.LOOP, 2))

    def test_hop_limit(self):
        sites = self.sites(lambda _host, path, _headers: (302, [("Location", path + "x")], ""))
        trace = local_tracer(sites, max_hops=4).run("http://a.example/")
        self.assertEqual((trace.ending, len(trace.hops)), (tracer.LIMIT, 4))

    def test_two_possible_targets_are_listed_not_guessed(self):
        page = "<script>if(bot){location='http://safe.example/'}else{location='http://bad.example/'}</script>"
        trace = self.trace({"a.example": (200, HTML, page)})
        self.assertEqual(trace.ending, tracer.CHOICE)
        self.assertEqual(trace.choices, ["http://safe.example/", "http://bad.example/"])
        self.assertIn("bad[.]example", render(trace, conclude(trace)))

    def test_unreadable_script(self):
        trace = self.trace({"a.example": (200, HTML, "<script>location.href=decode(key)</script>")})
        self.assertEqual(trace.ending, tracer.NEEDS_SCRIPT)
        self.assertEqual(conclude(trace).verdict, "判定不了，因為最後的頁面要執行程式才會透露去向")

    def test_a_check_wins_over_a_script_redirect(self):
        page = "<div class='h-captcha'></div><script>location='http://b.example/'</script>"
        trace = self.trace({"a.example": (200, HTML, page)})
        self.assertEqual((trace.ending, len(trace.hops)), (tracer.CAPTCHA, 1))

    def test_a_check_that_hides_the_destination(self):
        check = "<title>Wait</title><div class='h-captcha' data-callback='done'></div>"
        found = conclude(self.trace({"a.example": (200, HTML, check)}))
        self.assertEqual((found.level, found.destination), ("unknown", ""))
        self.assertEqual(found.verdict, "判定不了，因為內容被驗證擋住")
        self.assertTrue(any("不用為了看內容去通過驗證" in item for item in found.unchecked))

        hop = "<script>location='http://%s/'</script>"
        chain = {"a.one.example": "x.two.test", "x.two.test": "x.three.invalid", "x.three.invalid": "last.four.localdomain"}
        pages = {host: (200, HTML, hop % target) for host, target in chain.items()}
        pages["last.four.localdomain"] = (200, HTML, check)
        found = conclude(self.trace(pages, "http://a.one.example/"))
        self.assertEqual(found.level, "warning")
        self.assertEqual(found.verdict, "用多次轉址隱藏去向的連結，最後用驗證擋住內容")
        self.assertIn("主網域", found.confirmed[0].text)

    def test_a_destination_kept_in_a_variable_is_enough(self):
        page = "<div class='g-recaptcha'></div><script>var redirectTo = 'https://b.example/in';</script>"
        found = conclude(self.trace({"a.example": (200, HTML, page)}))
        self.assertEqual(found.destination, "https://b.example/in")
        self.assertEqual(found.verdict, "用驗證擋住去向的連結")

    def test_files_are_reported_and_not_downloaded(self):
        headers = [("Content-Type", "application/vnd.android.package-archive")]
        trace = self.trace({"a.example": (200, headers, "PK" * 1000)})
        self.assertEqual(trace.ending, tracer.NOT_A_PAGE)
        self.assertEqual(trace.hops[0].response.body, "")
        found = conclude(trace)
        self.assertEqual(found.verdict, "會下載 Android 安裝檔的連結")
        self.assertIn("不要下載", found.action)
        self.assertIn("android.package", found.confirmed[0].text)
        self.assertTrue(any("沒有下載" in item for item in found.unchecked))

    def test_links_into_other_apps(self):
        trace = self.trace({"a.example": (302, [("Location", "line://ti/p/abc")], "")})
        self.assertEqual((trace.ending, trace.detail), (tracer.OTHER_APP, "line"))

    def test_forms_are_confirmed_and_phishing_is_inferred(self):
        card = "<form><input name=cardnumber autocomplete=cc-number></form>"
        login = "<form><input type=password></form>"
        for page, asked in ((card, "信用卡資料"), (login, "密碼")):
            found = conclude(self.trace({"a.example": (200, HTML, page)}))
            self.assertEqual((found.verdict, found.inferred), ("要你填%s的頁面" % asked, []))
            self.assertIn("欄位", found.confirmed[0].text)
            found = conclude(self.trace({"b.example": (302, [("Location", "http://a.test/")], ""), "a.test": (200, HTML, page)},
                                        "http://b.example/"))
            self.assertEqual(found.verdict, "藏在轉址後面、要你填%s的頁面" % asked)
            self.assertIn("當成釣魚", found.action)
            self.assertEqual(found.inferred[0].text, "這是釣魚頁。")

    def test_a_keyword_is_a_guess_and_an_advert_in_the_source_is_a_fact(self):
        title = conclude(self.trace({"a.example": (200, HTML, "<title>Best Casino Tonight</title><p>x</p>")}))
        self.assertEqual(title.verdict, "判定不了，因為只看到「Casino」這個字，不夠認定它是線上賭博")
        self.assertEqual(title.confirmed, [])
        self.assertIn("Casino", title.inferred[0].basis)
        advert = '<title>Hi</title><script>let offer = {"name":"Shoe Shop","description":"Half price"}</script>'
        found = conclude(self.trace({"a.example": (200, HTML, advert)}))
        self.assertEqual(found.verdict, "「Shoe Shop」的廣告")
        self.assertEqual(found.inferred, [])
        product = advert.replace("let offer", "window.pageData")
        self.assertEqual(conclude(self.trace({"a.example": (200, HTML, product)})).offer, None)

    def test_an_ordinary_page_is_not_accused(self):
        page = "<title>News</title><p>The casino on Main Street closed. You can bet on rain.</p>"
        found = conclude(self.trace({"a.example": (200, HTML, page)}))
        self.assertEqual(found.level, "unknown")
        self.assertEqual(found.verdict, "一般網頁，沒有查到異常")
        self.assertEqual((found.confirmed, found.inferred), ([], []))

    def test_offline_mode_sends_nothing(self):
        sites = self.sites(lambda *_: (200, HTML, ""))
        trace = local_tracer(sites).run("https://a.example/?m=Z21haWw=&to=me%40mail.example", offline=True)
        self.assertEqual(sites.requests, [])
        self.assertIn("帶著信箱", conclude(trace).verdict)
        self.assertIn("gmail", render(trace, conclude(trace)))


class Verdicts(SiteTest):
    def test_every_ending_gets_a_verdict_and_an_action(self):
        reached = {
            "PAGE": (200, HTML, "<title>News</title>"), "HTTP_ERROR": (403, HTML, ""),
            "NEEDS_SCRIPT": (200, HTML, "<script>location=x(1)</script>"), "OTHER_APP": (302, [("Location", "line://x")], ""),
            "CAPTCHA": (200, HTML, "<div class='h-captcha'></div>"), "NOT_A_PAGE": (200, [("Content-Type", "image/png")], "x"),
            "LOOP": (302, [("Location", "http://a.example/")], ""),
            "CHOICE": (200, HTML, "<script>if(a){location='/b'}else{location='/c'}</script>"),
        }
        traces = {name: self.trace({"a.example": reply}) for name, reply in reached.items()}
        for name in ("BLOCKED", "FAILED", "LIMIT", "STOPPED"):
            traces[name] = tracer.Trace("http://a.example/", [tracer.Hop("http://a.example/", error="x")], getattr(tracer, name), "x")
        for name, trace in traces.items():
            with self.subTest(name):
                self.assertEqual(trace.ending, getattr(tracer, name))
                found = conclude(trace)
                self.assertTrue(found.action)
                known = name in ("PAGE", "OTHER_APP", "NOT_A_PAGE")
                self.assertEqual(found.verdict.startswith("判定不了，因為"), not known, found.verdict)
                self.assertGreater(len(found.verdict), 6)
                for word in ("可能", "但沒有", "{", "嫌疑"):
                    self.assertNotIn(word, found.verdict + found.action)
                render(trace, found)


class HostileServers(SiteTest):
    def test_page_text_cannot_become_markup_in_the_report(self):
        bad = "</p><script>alert(1)</script><img src=x onerror=alert(1)>"
        offer = '{"name":"casino <img src=x onerror=alert(1)>","description":"<script>alert(1)</script>"}'
        page = "<title>%s</title><script>var offer = %s; location='http://b.example/\"><script>alert(1)//'</script>" % (
            bad.replace("<", "&lt;"), offer,
        )
        headers = HTML + [("Server", bad), ("Set-Cookie", bad)]
        trace = self.trace({"a.example": (200, headers, page), "b.example": (200, headers, page)})
        report = render(trace, conclude(trace))
        self.assertNotIn("<script", report)
        self.assertNotIn("<img", report)

    def test_large_and_compressed_bodies_are_cut(self):
        bomb = gzip.compress(b"a" * 50_000_000)
        trace = self.trace({"a.example": (200, HTML + [("Content-Encoding", "gzip")], bomb)})
        response = trace.hops[0].response
        self.assertTrue(response.truncated)
        self.assertLessEqual(len(response.body), fetcher.MAX_BODY)

    def test_a_server_that_drips_bytes_is_cut_off(self):
        listener = socket.create_server(("127.0.0.1", 0))
        self.addCleanup(listener.close)

        def drip():
            client, _ = listener.accept()
            with client:
                try:
                    while True:
                        client.sendall(b"H")
                        time.sleep(0.05)
                except OSError:
                    pass

        threading.Thread(target=drip, daemon=True).start()
        slow = mock.Mock(port=listener.getsockname()[1])
        started = time.monotonic()
        with self.assertRaises(fetcher.FetchError):
            local_fetcher(slow, timeout=1.0).fetch("http://a.example/")
        self.assertLess(time.monotonic() - started, 4)

    def test_stop_ends_a_waiting_request(self):
        listener = socket.create_server(("127.0.0.1", 0))
        self.addCleanup(listener.close)
        job = tracer.Tracer(local_fetcher(mock.Mock(port=listener.getsockname()[1]), timeout=20))
        threading.Timer(0.3, job.stop).start()
        started = time.monotonic()
        self.assertEqual(job.run("http://a.example/").ending, tracer.STOPPED)
        self.assertLess(time.monotonic() - started, 5)


@unittest.skipUnless(shutil.which("openssl"), "needs openssl to make a throwaway certificate")
class Certificates(unittest.TestCase):
    def test_a_bad_certificate_is_noted_and_the_page_still_read(self):
        folder = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, folder)
        key, cert = str(folder / "key.pem"), str(folder / "cert.pem")
        subprocess.run(
            ["openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "1", "-subj", "/CN=a.example",
             "-keyout", key, "-out", cert], check=True, capture_output=True,
        )
        sites = LocalSites(lambda *_: (200, HTML, "<title>Secret</title>"))
        self.addCleanup(sites.close)
        context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        context.load_cert_chain(cert, key)
        sites._server.socket = context.wrap_socket(sites._server.socket, server_side=True)
        client = fetcher.Fetcher(
            resolver=lambda host, port: ["203.0.113.10"],
            connector=lambda _address, _port, wait: socket.create_connection(("127.0.0.1", sites.port), wait),
        )
        response = client.fetch("https://a.example/")
        self.assertIn("Secret", response.body)
        self.assertTrue(response.certificate_problem)
        self.assertEqual(len(sites.requests), 1)


if __name__ == "__main__":
    unittest.main()
