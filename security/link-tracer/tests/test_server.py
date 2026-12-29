"""The local page: normal use, and attempts by other websites to drive it."""

import http.client
import json
import threading
import time
import unittest

from tests import sample_chain as sample
from tests.helpers import local_tracer

from server import LinkTracerServer


class LocalPage(unittest.TestCase):
    def setUp(self):
        self.sites = sample.LocalSites()
        self.addCleanup(self.sites.close)
        self.server = LinkTracerServer(make_tracer=lambda: local_tracer(self.sites))
        self.addCleanup(self.server.server_close)
        self.addCleanup(self.server.shutdown)
        threading.Thread(target=self.server.serve_forever, args=(0.02,), daemon=True).start()

    def send(self, method, path, data=None, **headers):
        connection = http.client.HTTPConnection("127.0.0.1", self.server.server_address[1], timeout=5)
        self.addCleanup(connection.close)
        headers = {name.replace("_", "-"): value for name, value in headers.items()}
        connection.request(method, path, json.dumps(data) if data is not None else None, headers)
        reply = connection.getresponse()
        return reply.status, reply.read().decode(), reply

    def post(self, path, data, **headers):
        status, body, _ = self.send("POST", path, data, **{"X_Link_Tracer_Token": self.server.token, **headers})
        return status, json.loads(body)

    def test_from_pasted_link_to_report(self):
        status, started = self.post("/api/start", {"url": sample.START})
        self.assertEqual(status, 200)
        for _ in range(100):
            _, state = self.post("/api/state", {"id": started["id"]})
            if state["done"]:
                break
            time.sleep(0.05)
        self.assertIn("Example Casino", state["report"])
        self.assertEqual(len(state["hops"]), 5)
        self.assertIn(sample.GATE, state["domains"])

    def test_bad_input_gets_a_readable_message(self):
        status, body = self.post("/api/start", {"url": "hello"})
        self.assertEqual(status, 400)
        self.assertIn("找不到網址", body["error"])

    def test_listens_on_this_computer_only(self):
        self.assertEqual(self.server.server_address[0], "127.0.0.1")

    def test_other_websites_cannot_start_an_analysis(self):
        data = {"url": sample.START}
        self.assertEqual(self.send("POST", "/api/start", data)[0], 403)
        self.assertEqual(self.post("/api/start", data, X_Link_Tracer_Token="wrong")[0], 403)
        self.assertEqual(self.post("/api/start", data, Origin="https://evil.example")[0], 403)
        self.assertEqual(self.post("/api/start", data, Host="evil.example")[0], 403)
        self.assertEqual(self.sites.requests, [])

    def test_a_rebound_name_cannot_read_the_token(self):
        status, body, _ = self.send("GET", "/", Host="evil.example")
        self.assertEqual(status, 403)
        self.assertNotIn(self.server.token, body)

    def test_the_page_cannot_be_framed_and_serves_nothing_else(self):
        status, body, reply = self.send("GET", "/")
        self.assertEqual(status, 200)
        self.assertIn(self.server.token, body)
        self.assertIn("frame-ancestors 'none'", reply.getheader("Content-Security-Policy"))
        for path in ("/../server.py", "/report.css", "/app.js/../../app.py"):
            self.assertEqual(self.send("GET", path)[0], 404)


if __name__ == "__main__":
    unittest.main()
