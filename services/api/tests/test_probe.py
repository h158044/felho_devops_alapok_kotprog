import httpx

from watchdog import worker


def test_probe_connection_error(monkeypatch):
    def boom(*a, **k):
        raise httpx.ConnectError("nope")

    monkeypatch.setattr(worker.httpx, "get", boom)
    ok, code, ms = worker.probe("http://invalid.example")
    assert ok is False and code is None and ms >= 0


def test_probe_http_500(monkeypatch):
    monkeypatch.setattr(worker.httpx, "get", lambda *a, **k: httpx.Response(500))
    ok, code, _ = worker.probe("http://x")
    assert ok is False and code == 500


def test_probe_blocks_private_resolution(monkeypatch):
    monkeypatch.setattr("watchdog.logic.socket.getaddrinfo", lambda *a, **k: [(2, 1, 6, "", ("10.0.0.7", 0))])
    called = []
    monkeypatch.setattr(worker.httpx, "get", lambda *a, **k: called.append(1))
    ok, code, _ = worker.probe("http://rebind.example/")
    assert ok is False and code is None and not called  # nem is probalkozott kapcsolodni


def test_probe_does_not_follow_redirects(monkeypatch):
    seen = {}

    def fake_get(url, **kw):
        seen.update(kw)
        return httpx.Response(302)

    monkeypatch.setattr(worker.httpx, "get", fake_get)
    ok, code, _ = worker.probe("http://x")
    assert seen["follow_redirects"] is False
    assert ok is True and code == 302  # a 3xx "elerheto" (<400)


def test_notify_without_webhook_is_noop(monkeypatch):
    monkeypatch.setattr(worker, "WEBHOOK_URL", "")
    monkeypatch.setattr(
        worker.httpx, "post", lambda *a, **k: (_ for _ in ()).throw(AssertionError("no call"))
    )
    worker.notify("https://example.com", "down")  # nem dobhat kivetelt, nem hiv


def test_notify_unreachable_webhook_does_not_raise(monkeypatch):
    monkeypatch.setattr(worker, "WEBHOOK_URL", "http://hook.example/x")

    def boom(*a, **k):
        raise httpx.ConnectError("down")

    monkeypatch.setattr(worker.httpx, "post", boom)
    worker.notify("https://example.com", "down")  # elnyeli, naplozza (warning)
