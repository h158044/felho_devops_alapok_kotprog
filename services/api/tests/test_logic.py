import pytest

from watchdog.logic import next_status, resolved_block_reason, should_notify, url_block_reason


@pytest.mark.parametrize(
    "prev,new,expected",
    [
        ("up", "down", True),
        ("unknown", "down", True),
        ("down", "down", False),
        ("down", "up", True),
        ("up", "up", False),
        ("unknown", "up", False),
    ],
)
def test_should_notify(prev, new, expected):
    assert should_notify(prev, new) is expected


def test_next_status():
    assert next_status(True) == "up"
    assert next_status(False) == "down"


@pytest.mark.parametrize(
    "url",
    [
        "http://localhost:8000/",
        "http://127.0.0.1/",
        "http://[::1]/",
        "http://10.0.0.5/",
        "http://192.168.1.10/",
        "http://172.16.0.1/",
        "http://169.254.169.254/latest/meta-data/",  # felhos metadata-vegpont
        "http://100.64.0.1/",  # CGNAT
        "http://db:5432/",  # compose szolgaltatasnev
        "http://postgres.default.svc.cluster.local/",
        "http://printer.local/",
        "http://2130706433/",  # 127.0.0.1 decimalis alakban (egycimkes nev)
        "ftp://example.com/",
        "file:///etc/passwd",
    ],
)
def test_url_blocked(url):
    assert url_block_reason(url) is not None


@pytest.mark.parametrize("url", ["https://example.com", "http://example.org/path?q=1", "https://8.8.8.8/"])
def test_url_allowed(url):
    assert url_block_reason(url) is None


def test_resolved_block_private(monkeypatch):
    monkeypatch.setattr("watchdog.logic.socket.getaddrinfo", lambda *a, **k: [(2, 1, 6, "", ("10.1.2.3", 0))])
    assert resolved_block_reason("http://evil.example/") is not None


def test_resolved_allow_public(monkeypatch):
    monkeypatch.setattr(
        "watchdog.logic.socket.getaddrinfo", lambda *a, **k: [(2, 1, 6, "", ("93.184.216.34", 0))]
    )
    assert resolved_block_reason("http://example.com/") is None


def test_resolved_unresolvable_is_left_to_connect(monkeypatch):
    import socket

    def boom(*a, **k):
        raise socket.gaierror("nope")

    monkeypatch.setattr("watchdog.logic.socket.getaddrinfo", boom)
    assert resolved_block_reason("http://nonexistent.example/") is None
