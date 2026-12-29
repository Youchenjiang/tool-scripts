"""Run the tool against local made-up sites, without DNS, TLS or the internet."""

import socket
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

from fetcher import Fetcher  # noqa: E402
from tracer import Tracer  # noqa: E402


class PlainContext:
    """Stands in for TLS: the local sites speak plain HTTP."""

    def wrap_socket(self, sock, **_options):
        sock.do_handshake = lambda: None
        return sock


class PlainSocket(socket.socket):
    """A socket that accepts the extra attribute PlainContext sets."""


def local_fetcher(sites, resolver=None, timeout=5.0):
    def connector(_address, _port, wait):
        sock = PlainSocket(socket.AF_INET, socket.SOCK_STREAM)
        sock.settimeout(wait)
        sock.connect(("127.0.0.1", sites.port))
        return sock

    return Fetcher(
        resolver=resolver or (lambda host, port: ["203.0.113.10"]),
        connector=connector, tls_context=PlainContext(), timeout=timeout,
    )


def local_tracer(sites, **options):
    return Tracer(local_fetcher(sites), **options)
