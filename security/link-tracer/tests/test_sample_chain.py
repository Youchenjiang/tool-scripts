"""The whole path, from the pasted link to the finished report."""

import unittest
from datetime import timedelta, timezone

from tests import sample_chain as sample
from tests.helpers import local_tracer

import tracer
from chain import explain
from findings import conclude
from report import render


class SampleChain(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.sites = sample.LocalSites()
        cls.trace = local_tracer(cls.sites).run(sample.START)
        cls.findings = conclude(cls.trace)
        cls.report = render(cls.trace, cls.findings, timezone(timedelta(hours=8)))

    @classmethod
    def tearDownClass(cls):
        cls.sites.close()

    def test_visits_every_hop_once_and_in_order(self):
        expected = [
            "storage.googleapis.com", sample.GATE, "www." + sample.CLICK, sample.ROUTER_A, sample.ROUTER_B,
        ]
        self.assertEqual([hop.host for hop in self.trace.hops], expected)
        self.assertEqual([host for host, _, _ in self.sites.requests], expected)

    def test_keeps_the_double_slash_of_the_original_script(self):
        self.assertTrue(self.sites.requests[1][1].startswith("//redirect.html?od="))

    def test_names_how_each_hop_was_reached(self):
        self.assertEqual([hop.how for hop in self.trace.hops], ["", "JavaScript", "HTTP 302", "JavaScript", "HTTP 302"])

    def test_stops_at_the_captcha_and_does_not_open_the_offer(self):
        self.assertEqual(self.trace.ending, tracer.CAPTCHA)
        self.assertEqual(self.trace.detail, "hCaptcha")
        self.assertEqual(self.trace.next_url, "https://%s/fo/0SAMPLE0/sample/1000" % sample.ROUTER_B)
        self.assertFalse(any("/fo/" in path for _, path, _ in self.sites.requests))

    def test_decodes_the_hidden_values(self):
        values = [item.value for hop in self.trace.hops for _, item in hop.decoded]
        for text in ("gmail", "mailcamp", "syl0a111b22cddd3_vl_samplevl_2ab4"):
            self.assertIn(text, values)
        self.assertEqual(sum(item.kind == "time" for _, item in self.trace.hops[4].decoded), 2)

    def test_follows_the_visit_number_across_sites(self):
        carried = dict(self.trace.carried)
        self.assertEqual(carried[sample.VISIT], [3, 4])
        self.assertEqual(carried[sample.CLICK_CODE], [3, 4])

    def test_verdict_says_what_the_link_is_and_what_to_do(self):
        self.assertEqual(self.findings.verdict, "線上賭博廣告，用多次轉址隱藏去向")
        self.assertTrue(self.findings.action.startswith("不要點。"))
        self.assertIn("Example Casino", self.findings.confirmed[0].text)

    def test_limits_appear_once_and_only_under_not_checked(self):
        before, after = self.report.split("<h2>沒查</h2>")
        for word in ("騙錢", "冒用"):
            self.assertNotIn(word, before)
            self.assertEqual(after.count(word), 1)

    def test_guesses_never_stand_among_confirmed_facts(self):
        confirmed = self.report.split("<h2>已確認</h2>")[1].split("</section>")[0]
        for word in ("可能", "像是", "推測", "常見"):
            self.assertNotIn(word, confirmed)
        inferred = self.report.split("<h2>推測</h2>")[1].split("</section>")[0]
        self.assertIn("同一批人", inferred)
        self.assertIn("利用鏈", inferred)
        self.assertEqual(inferred.count("依據："), len(self.findings.inferred) + 6)

    def test_the_opening_does_not_hedge(self):
        header = self.report.split("</header>")[0]
        self.assertLess(header.index("判定"), header.index("怎麼辦"))
        self.assertIn("<title>連結分析報告</title>", self.report)
        for word in ("高風險", "可疑", "嫌疑", "可能", "確認", "不代表", "建議"):
            self.assertNotIn(word, header)

    def test_destination_stands_beside_the_conclusion(self):
        self.assertTrue(any("不用通過「我不是機器人」驗證" in point.text for point in self.findings.confirmed))
        header = self.report.split("</header>")[0]
        self.assertIn("qwxyz[.]second-router[.]example/fo/0SAMPLE0/", header)
        self.assertIn("工具沒有打開", header)

    def test_chain_explains_the_part_each_hop_plays(self):
        links = explain(self.trace)
        self.assertEqual([link.role for link in links], [
            "借用大平台當入口", "接手追蹤碼再轉走", "登記這次點擊", "產生這次點擊專屬的網址", "用驗證擋住掃描工具", "推銷的目的地",
        ])
        self.assertEqual([link.opened for link in links], [True] * 5 + [False])
        self.assertIn(sample.VISIT, links[2].basis)

    def test_block_list_leaves_shared_services_out(self):
        domains = [domain for domain, _ in self.findings.block]
        self.assertEqual(domains, [sample.GATE, sample.CLICK, "first-router.example", "second-router.example"])
        self.assertEqual(self.findings.report[0][0], "storage.googleapis.com")

    def test_report_has_no_live_links_or_scripts(self):
        self.assertNotIn("<script", self.report)
        self.assertNotIn("<a ", self.report)
        self.assertNotRegex(self.report, "https?://")


class Cloaking(unittest.TestCase):
    def test_without_the_tracking_code_the_gate_answers_404(self):
        sites = sample.LocalSites()
        self.addCleanup(sites.close)
        trace = local_tracer(sites).run("http://%s/" % sample.GATE)
        self.assertEqual((trace.ending, trace.detail), (tracer.HTTP_ERROR, "404"))
        self.assertEqual(conclude(trace).verdict, "判定不了，因為最後一站回覆 404，看不到內容")


if __name__ == "__main__":
    unittest.main()
